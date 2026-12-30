"""Download pinned public quotes and form causal features. Days never share rows."""
from pathlib import Path
import hashlib, shutil, urllib.request, time, zipfile
import numpy as np
import pandas as pd

BASE=Path(__file__).resolve().parents[1]
DATA=BASE/'data'
GEN=BASE/'generated'
URL='https://data.binance.vision/data/futures/um/daily/bookTicker/LTCUSDT/'
FILES=[line.split() for line in (BASE/'tools/sources.sha256').read_text().splitlines()]
FEATURES=['spread','bid_qty','ask_qty','imbalance','delta_bid','delta_ask','gap_ms','mid_delta_1',
          'mid_delta_4','mid_delta_16','mid_delta_32','imbalance_4','imbalance_16','ofi_4','ofi_16','elapsed_32_ms']
H=10
WARM=32

def fetch(day):
    digest,name=FILES[day-1]
    DATA.mkdir(exist_ok=True)
    p=DATA/name
    if not p.is_file():
        for attempt in range(3):
            try:
                print('Downloading',name,flush=True)
                tmp=p.with_suffix('.part')
                with urllib.request.urlopen(URL+name,timeout=120) as src,tmp.open('wb') as out:
                    shutil.copyfileobj(src,out)
                if hashlib.sha256(tmp.read_bytes()).hexdigest()!=digest:
                    raise ValueError('Archive differs from the pinned release')
                tmp.replace(p)
                break
            except (OSError,ValueError):
                if attempt==2: raise
                time.sleep(3)
    if hashlib.sha256(p.read_bytes()).hexdigest()!=digest:
        raise ValueError(f'Wrong SHA256 for {p}. Inspect the archive before replacing it.')
    return p

def quotes(day):
    p=fetch(day)
    with zipfile.ZipFile(p) as z:
        with z.open(p.stem+'.csv') as stream: df=pd.read_csv(stream)
    uid=df.update_id.to_numpy()
    ts=df.transaction_time.to_numpy()
    if not (np.all(np.diff(uid)>0) and np.all(np.diff(ts)>=0)):
        raise ValueError('Out of order or duplicate quote')
    def exact(col,mult):
        values=col.to_numpy()*mult
        rounded=np.rint(values)
        if not np.all(np.abs(values-rounded)<1e-5) or np.any(rounded<=0):
            raise ValueError('Invalid price or quantity precision')
        return rounded.astype(np.int64)
    b,a=exact(df.best_bid_price,100),exact(df.best_ask_price,100)
    if (a<=b).any(): raise ValueError('Crossed book')
    return b,a,exact(df.best_bid_qty,1000),exact(df.best_ask_qty,1000),ts

def features(q):
    b,a,u,v,t=q
    mid=b+a
    imb=((u-v)*4096)//(u+v)
    # The order-flow increment uses only the current and previous BBO.
    def inc(p,size):
        pp,ss=p[:-1],size[:-1]
        return np.r_[0,(p[1:]>=pp)*size[1:]-(p[1:]<=pp)*ss]
    flow=np.cumsum(inc(b,u)-inc(-a,v))
    x=np.empty((len(b)-WARM,16),dtype='<i2')
    def lag(y,k): return y[WARM-k:len(y)-k]
    def put(i,z): x[:,i]=np.clip(z,-32768,32767)
    for i,z in enumerate((a-b,u//100,v//100,imb)): put(i,z[WARM:])
    for i,(z,k,div) in enumerate([(u,1,100),(v,1,100),(t,1,1),(mid,1,1),(mid,4,1),(mid,16,1),(mid,32,1)],4):
        put(i,(z[WARM:]-lag(z,k))//div)
    for i,k in enumerate((4,16),11): put(i,lag(imb,k))
    for i,k in enumerate((4,16),13): put(i,(flow[WARM:]-lag(flow,k))//100)
    put(15,t[WARM:]-lag(t,32))
    return x

def samples(day):
    q=quotes(day)
    mid=q[0]+q[1]
    x=features(q)[:-H]
    y=(1+np.sign(mid[WARM+H:]-mid[WARM:-H])).astype(np.int32)
    return x,y,q
