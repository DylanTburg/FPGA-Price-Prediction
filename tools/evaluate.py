"""Holdout quality, independent integer golden scores, and replay fixtures."""
from quotes import *
import json,hashlib
from catboost import CatBoostClassifier
def metrics(cm):
    n=cm.sum()
    return dict(accuracy=cm.trace()/n,balanced_acc=np.mean(cm.diagonal()/cm.sum(axis=1)),
                macro_f1=np.mean(2*cm.diagonal()/(cm.sum(axis=0)+cm.sum(axis=1))),confusion=cm.tolist())

def write_vectors(path,x,score):
    with path.open('w') as out:
        for r,s in zip(x,score):
            result=int(s.argmax())<<54
            for k,v in enumerate(s):result|=(int(v)&0x3ffff)<<(18*k)
            out.write(f'{result:014x}'+r.astype('<i2').tobytes()[::-1].hex()+'\n')
def main():
    ref=CatBoostClassifier()
    ref.load_model(str(GEN/'model.cbm'))
    m=json.loads((GEN/'integer.json').read_text())
    trained=json.loads((GEN/'training.json').read_text())
    th=trained['imbalance_cut']
    tables=np.array(m['leaves'],dtype=np.int32)
    def predict(x):
        # Golden indices come from native CatBoost. Also verify hand-translated borders.
        idx=ref.calc_leaf_indexes(x,thread_count=4)
        score=np.zeros((len(x),3),dtype=np.int32)
        for j,tree in enumerate(m['splits']):
            addr=np.zeros(len(x),np.uint8)
            for k,(col,b) in enumerate(tree):
                addr|=(x[:,col]>b).astype(np.uint8)<<k
            if not np.array_equal(addr,idx[:,j]):raise ValueError(f'Tree {j} split conversion')
            score+=tables[j,idx[:,j]]
        return score
    rng=np.random.default_rng(1217)
    stress=rng.integers(-32768,32768,(4096,16),dtype=np.int16)
    stress[0:3]=np.array([-32768,0,32767])[:,None]
    i=3
    for col,b in sorted(set(tuple(pair) for t in m['splits'] for pair in t)):
        for v in (b-1,b,b+1):
            stress[i]=0;stress[i,col]=np.clip(v,-32768,32767);i+=1
    write_vectors(GEN/'stress.mem',stress,predict(stress))
    reports={}
    real=[]; outcomes=[]
    for split,days in [('validation',[7,8]),('test',[9,10])]:
        mats={key:np.zeros((3,3),dtype=np.int64) for key in ['flat','imbalance','float','integer','integer_nonoverlap']}
        count=changed=ties=same=0; maxerr=0.;daystats={}
        for d in days:
            x,y,q=samples(d)
            if not np.array_equal(features(tuple(a[:1500] for a in q)),x[:1500-WARM]):
                raise ValueError('Feature prefix changed')
            # A short overlap-free sample at regular intervals across both test days.
            if split=='test':
                idx=np.linspace(0,len(x)-1,2048,dtype=int)
                real.append(x[idx].copy())
                r=idx+WARM
                outcomes.append(np.stack([q[0][r+1]-q[1][r+H],q[0][r+H]-q[1][r+1]],axis=1))
            before=mats['integer'].copy()
            for lo in range(0,len(x),100000):
                data=x[lo:lo+100000]; target=y[lo:lo+100000]
                raw=ref.predict(data,prediction_type='RawFormulaVal',thread_count=4)
                fixed=predict(data)
                err=np.max(abs(fixed/m['scale']-raw))
                if err>32/m['scale']+1e-7: raise ValueError('Exceeds rounding bound')
                maxerr=max(err,maxerr)
                cls=fixed.argmax(axis=1);fcls=raw.argmax(axis=1)
                im=data[:,3]
                ib=np.where(im>th,2,np.where(im< -th,0,1))
                for key,pred in [('flat',np.ones_like(cls)),('imbalance',ib),('float',fcls),('integer',cls),('integer_nonoverlap',cls)]:
                    z=3*target+pred
                    if key=='integer_nonoverlap':z=z[::H]
                    mats[key]+=np.bincount(z,minlength=9).reshape(3,3)
                changed+=int((cls!=fcls).sum());count+=len(cls)
                ties+=int(((fixed==fixed.max(axis=1)[:,None]).sum(1)>1).sum())
            same+=int((q[4][WARM+H:]==q[4][WARM:-H]).sum())
            daystats[str(d)]=metrics(mats['integer']-before)
            print(split,d,len(x),daystats[str(d)],flush=True)
            if split=='test':
                # One origin per H events. Close on the label event, one row before next possible entry.
                indices=np.arange(WARM,len(q[0])-H,H)
                with (DATA/f'mock{d}.bin').open('wb') as f:
                    rows=np.empty((len(indices),20),dtype='<i2')
                    rows[:,:16]=x[::H]
                    for j,k in enumerate([1,H]):
                        for side in range(2):
                            val=q[side][indices+k]
                            if np.any(val>32767):raise ValueError('Quote does not fit')
                            rows[:,16+2*j+side]=val
                    f.write(rows.tobytes())
            del x,y,q
        reports[split]=dict(n=count,float_label_changes=changed,integer_ties=ties,max_abs_error=maxerr,
            same_timestamp_horizon=same,per_day=daystats,**{k:metrics(v) for k,v in mats.items()})
        print(split,[(k,metrics(v)['balanced_acc']) for k,v in mats.items()],flush=True)
    xx=np.concatenate(real)
    write_vectors(GEN/'replay.mem',xx,predict(xx))
    np.savetxt(GEN/'outcomes.txt',np.concatenate(outcomes),fmt='%d')
    reports['model_sha256']=hashlib.sha256((GEN/'integer.json').read_bytes()).hexdigest()
    (GEN/'quality.json').write_text(json.dumps(reports,indent=2))
if __name__=='__main__':main()
