"""Freeze packets, reference outputs and a divider-free specialization of the predictor."""
import hashlib, json, random, struct, sys
from pathlib import Path
import numpy as np
sys.path.insert(0,'tools')
import compact, quotes
OUT=Path('build/path')
OUT.mkdir(exist_ok=True,parents=True)
raw=Path('generated/integer.json').read_bytes()
sha=hashlib.sha256(raw).hexdigest()
if sha!='e08008548d2badc67b3bb9263b223033fa374cac3d71330453f7a81f0d2d63c3':
    raise ValueError('Unexpected checkpoint')
model=json.loads(raw)
cuts=list(dict.fromkeys(tuple(p) for tree in model['splits'] for p in tree))
assert len(cuts)==223
def specialize():
    # Keep compact.py's LUT INIT words, reduction tree, tie order and registered stages.
    source=compact.render(model,sha,False,True)
    compact.audit(model,source)
    import re
    dest=[]
    for line in source.splitlines():
        if 'DONT_TOUCH' in line or 'always @(posedge clk) x' in line: continue
        m=re.fullmatch(r" assign (c\d+) = x\d+_(\d+) > 16'sh([0-9a-f]+);",line)
        if m:
            name,i,t=m.groups()
            idx=cuts.index((int(i),(int(t,16)^32768)-32768))
            line=f' assign {name} = latched[{idx}];'
        dest.append(line.replace('module predictor(', 'module path_predictor(').replace(
            'input wire [255:0] features','input wire [222:0] predicates'))
        if 'assign out_valid=' in line:
            dest.append(' reg [222:0] latched; always @(posedge clk) latched <= predicates;')
    assert sum('= latched[' in line for line in dest)==343
    (OUT/'forest.v').write_text('\n'.join(dest)+'\n')
    src=['// Generated comparisons. Stage 4 inputs and stage 5 capture.']
    for j,(i,b) in enumerate(cuts):
        assert -32768<=b<32767
        if i in [3,11,12]:
            lag={3:0,11:4,12:16}[i]
            # 30 unsigned quantity bits x 13 unsigned coefficient bits.
            assert -4096 < b < 4095
            src.append(f''' reg [42:0] left{j}, right{j};
 reg [2:0] cmp{j};
 always @(posedge clk) begin
    left{j} <= uq[{lag}] * 13'd{4095-b};
    right{j} <= vq[{lag}] * 13'd{4097+b};
    cmp{j} <= {{cmp{j}[1:0],left{j} >= right{j}}};
 end
 assign keys[{j}] = cmp{j}[2];''')
        else:
            limit=(b+1)*(100 if i in (1,2,4,5,13,14) else 1)
            var={13:'flow4',14:'flow16'}.get(i,f'z4[{i}]')
            src.append(f" assign keys[{j}] = $signed({var}) >= 37'sh{limit & ((1<<37)-1):010x};")
    (OUT/'cuts.vh').write_text('\n'.join(src)+'\n')
    def arr(name,values):
        return 'static const unsigned '+name+'[]={'+','.join(str(x)+'u' for x in values)+'};\n'
    vals=[(d+2048)|((f+2048)<<20)|((u+2048)<<40) for table in model['leaves'] for d,f,u in table]
    (OUT/'tables.h').write_text(arr('splits_h',[(i<<16)|(b&65535) for t in model['splits'] for i,b in t])+
        'static const unsigned long long leaves_h[]={'+','.join(str(x)+'ULL' for x in vals)+'};\n')

def synthetic():
    rng=random.Random(194)
    b,t=6500,0
    data=[]
    for j in range(4096):
        b+=rng.choice([-1,0,0,0,1])
        t+=rng.choice([0,1,2,11,97,40001])
        u,v=[rng.randint(1,250000) for _ in range(2)]
        s=rng.choice([1,1,1,2,4])
        if 40<=j<154:
            c=[t for i,t in cuts if i in (3,11,12)][(j-40)//3]+1
            u,v=(4096+c)*100+(j-40)%3-1,(4096-c)*100
        elif 160<=j<240: u,v=((1<<30)-1,1) if j%2 else (1,(1<<30)-1)
        elif 256<=j<320: u=v=(1<<30)-1; b+=1; s=1
        elif 320<=j<384: u=v=(1<<30)-1; b-=1; s=1
        data.append((b,b+s,u,v,t))
    return tuple(np.array(col,dtype=np.int64) for col in zip(*data))

def fixture(name,q,fault=None):
    b,a,u,v,t=q
    if min(min(b),min(a),min(u),min(v))<1 or max(max(b),max(a),max(u),max(v))>=1<<30:
        raise ValueError('Out of 30-bit field range')
    x=quotes.features(q)
    scores=np.zeros((len(x),3),dtype=np.int64)
    for tree,table in zip(model['splits'],model['leaves']):
        idx=sum((x[:,i]>c).astype(np.int64)<<k for k,(i,c) in enumerate(tree))
        scores+=np.asarray(table)[idx]
    packed=np.packbits(np.stack([x[:,i]>c for i,c in cuts],1),axis=1,bitorder='little')
    payload,answers,lines=bytearray(),bytearray(),[]
    counts=[0]*6
    for j in range(4096):
        stop=int(name in ('stress','fault') and j%19==0)
        row=[0x3151424c,j,int(t[j]-t[0]),int(b[j]),int(a[j]),int(u[j]),int(v[j]),stop]
        if j==fault: row[1]+=1
        packet=struct.pack('<8I',*row)
        px=qty=bits=key=0
        if fault is not None and j>=fault: status=5
        elif j<32: status=4
        else:
            key=int.from_bytes(packed[j-32].tobytes(),'little')
            sc=scores[j-32]
            d=int(sc.argmax())
            bits=(d<<54)|sum((int(s)&0x3ffff)<<(18*k) for k,s in enumerate(sc))
            status=[2,0,1][d]
            if stop or a[j]-b[j]>1 or (d==2 and v[j]<1000) or (d==0 and u[j]<1000):
                status=3
            if status in (1,2):
                px=int(a[j] if status==1 else b[j]); qty=1000
        answer=struct.pack('<4sIIIB',b'LBO1',row[1],px,qty,status)+bits.to_bytes(7,'little')
        counts[status]+=1
        payload.extend(packet); answers.extend(answer)
        lines.append(f'{key:056x}'+answer[::-1].hex()+packet[::-1].hex())
    (OUT/(name+'.in')).write_bytes(payload)
    (OUT/(name+'.out')).write_bytes(answers)
    (OUT/(name+'.mem')).write_text('\n'.join(lines)+'\n')
    print(name,'flat/buy/sell/blocked/warmup/invalid',counts)
def main():
    specialize()
    test=synthetic()
    fixture('stress',test)
    fixture('fault',test,203)
    names=['stress','fault']
    if '--synthetic' not in sys.argv:
        for day in (9,10):
            print(f'Reading pinned LTCUSDT quotes for January {day}, 2024...',flush=True)
            # Use disjoint continuous windows at three intraday locations.
            q=quotes.quotes(day)
            for n,start in enumerate([0,len(q[0])//2,len(q[0])-4096]):
                name=f'd{day}_{n}'
                fixture(name,tuple(col[start:start+4096] for col in q))
                names.append(name)
    (OUT/'sets.txt').write_text('\n'.join(names)+'\n')
    print('PASS generated inputs, 223 predicates and reference packets')
if __name__=='__main__': main()
