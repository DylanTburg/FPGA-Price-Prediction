"""Train and lock the float baseline. Test archives are never opened by this script."""
from quotes import *
from catboost import CatBoostClassifier
import catboost,json
def build():
    GEN.mkdir(exist_ok=True)
    train=[];labels=[]
    for d in range(1,7):
        x,y,q=samples(d)
        print('train',d,len(x),np.bincount(y),flush=True)
        # One in ten update origins. No overlapping label intervals on training rows.
        train.append(x[::H].copy());labels.append(y[::H].copy())
        del x,y,q
    X,Y=np.concatenate(train),np.concatenate(labels)
    counts=np.bincount(Y)
    if len(counts)!=3 or min(counts)==0: raise ValueError('All 3 classes required')
    model=CatBoostClassifier(iterations=64,depth=6,learning_rate=0.12,
        loss_function='MultiClass',class_weights=(len(Y)/(3*counts)).tolist(),
        grow_policy='SymmetricTree',border_count=48,random_seed=1701,thread_count=4,
        allow_writing_files=False,verbose=8)
    model.fit(X,Y)
    model.save_model(str(GEN/'model.cbm'))
    model.save_model(str(GEN/'model.json'),format='json')
    # Simple training-only comparator. Pick one symmetric imbalance threshold by balanced accuracy.
    hist=np.array([np.bincount(X[Y==i,3].astype(int)+4096,minlength=8193) for i in range(3)])
    cdf=hist.cumsum(axis=1)/counts[:,None]
    thresholds=np.arange(4096)
    scores=(cdf[0,4095-thresholds]+cdf[1,4096+thresholds]-cdf[1,4095-thresholds]+1-cdf[2,4096+thresholds])/3
    m=dict(train_counts=counts.tolist(),imbalance_cut=int(scores.argmax()),catboost=catboost.__version__,
           horizon=H,features=FEATURES,training_stride=H,dates='2024-01-01..06')
    (GEN/'training.json').write_text(json.dumps(m,indent=2))
    print(m)
if __name__=='__main__':build()
