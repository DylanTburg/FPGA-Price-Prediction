"""Optional simulation tests for the 30-bit input limits, ratio boundaries, and stream errors."""
from pathlib import Path
import subprocess
import numpy as np
from prepare import OUT,cuts,fixture,synthetic
EXE=Path('build/sim/Vpath_tb')

def run(name):
    subprocess.run([str(EXE),'+SET='+name],check=True)
def random_quotes(seed):
    r=np.random.default_rng(seed)
    b=r.integers(1,2**30-4,4096)
    a=b+r.integers(1,4,4096)
    u,v=r.integers(1,2**30,(2,4096))
    # Repeated single-tick quotes for ties, sign changes and sizes around the order cutoff.
    b[100:500]=7000
    a[100:500]=7001
    u[100:500]=np.resize(np.array([1,999,1000,1001,2**30-1]),400)
    # Force exact equality and ±1 at each threshold, including the lagged ones.
    for j,(feat,t) in enumerate(cuts):
        if feat not in (3,11,12): continue
        k=t+1
        scale=((1<<30)-2)//(4096+abs(k))
        for offset in (-1,0,1):
            n=600+j*3+offset
            u[n]=(4096+k)*scale+offset
            v[n]=(4096-k)*scale
    ts=np.linspace(0,2**32-1,len(u),dtype=np.int64)
    return b,a,u,v,ts

def fault_tests():
    source=(OUT/'stress.mem').read_text().splitlines()
    for j,(word,bad) in enumerate([(0,0),(1,132),(2,0),(3,0),(4,1),(5,0),(6,0),
                                    (5,1<<30),(4,1<<30),(7,2)]):
        rows=source.copy()
        start=75+j
        for n in range(start,len(rows)):
            request=bytearray(bytes.fromhex(rows[n][-64:])[::-1])
            if n==start:request[4*word:4*word+4]=bad.to_bytes(4,'little')
            result=b'LBO1'+request[4:8]+bytes(8)+bytes([5])+bytes(7)
            rows[n]='0'*56+result[::-1].hex()+request[::-1].hex()
        (OUT/'malformed.mem').write_text('\n'.join(rows)+'\n')
        run('malformed')

if __name__=='__main__':
    for n in (194,559,9900,3070):
        fixture('wide',random_quotes(n))
        run('wide')
    fault_tests()
    print('PASS full-width, equality, rolling windows and ten malformed stream cases')
