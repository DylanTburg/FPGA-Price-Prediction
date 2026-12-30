"""Audit all pre-optimization LUTs and input comparisons, including unvisited leaves."""
import json,re
from pathlib import Path
G=Path(__file__).resolve().parents[1]/'generated'
def audit():
    m=json.loads((G/'integer.json').read_text())
    rtl=(G/'predictor.v').read_text()
    tests={}
    groups={}
    for g in range(8):
        if rtl.count(f'always @(posedge clk) x{g} <= features;')!=1:raise ValueError('E0 bank wiring')
    for line in rtl.splitlines():
        if ' `STAGE c' not in line:continue
        name,group,bit,b=re.search(r"STAGE (c\d+);.*?x(\d+)\[(\d+)\+:16\].*?16'sh([a-f0-9]+)",line).groups()
        if int(bit)%16:raise ValueError('Feature alignment')
        groups[name]=int(group)
        tests[name]=[int(bit)//16,(int(b,16)^32768)-32768]
    seen=set()
    for line in rtl.splitlines():
        if 'LUT6 #(' not in line:continue
        bits,j,k=re.search(r"64'h([a-f0-9]+)\)\) t(\d+)_(\d+) ",line).groups()
        j,k=int(j),int(k)
        if (j,k) in seen or f'.O(w{j}[{k}])' not in line:raise ValueError('Output bit wiring')
        seen.add((j,k))
        ports=re.findall(r'\.I(\d)\((c\d+)\)',line)
        if any(groups[n]!=j//8 for _,n in ports):raise ValueError("Comparator bank mismatch")
        if [int(i) for i,_ in ports]!=list(range(6)) or [tests[n] for _,n in ports]!=m['splits'][j]:
            raise ValueError('Comparator wiring mismatch')
        for index,leaf in enumerate(m['leaves'][j]):
            if ((int(bits,16)>>index) & 1)!=((leaf[k//12]>>(k%12)) & 1):raise ValueError('LUT truth table')
    if len(seen)!=2304:raise ValueError('Missing LUTs')
    print(f'PASS {len(tests)} comparator definitions and all {len(seen)*64:,} LUT truth-table bits')
if __name__=='__main__':audit()
