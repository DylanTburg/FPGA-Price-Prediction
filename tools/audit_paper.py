"""Cross-check the article's supporting CPU table, lane area, leaf widths and replay diagnostics."""
from pathlib import Path
import csv, json, re

ROOT=Path(__file__).resolve().parents[1]
G=ROOT/'generated'
E=ROOT/'evidence'

def check(ok,msg):
    if not ok:
        raise ValueError(msg)

def check_medians():
    with (E/'cpu-stream.csv').open() as f:
        data={(int(r['workers']),r['kernel']):r['median_mps'] for r in csv.DictReader(f)}
    headings=['Workers','AVX2','Indexed32','Gather32']
    expected=[headings]+[[str(n)]+[data[n,k.lower()] for k in headings[1:]]
                         for n in [1,2,4,6,8,16]]
    lines=(ROOT/'docs/measurements.md').read_text(encoding='utf-8').splitlines()
    start=lines.index('|Workers|AVX2|Indexed32|Gather32|')
    rows=[lines[i].strip('|').split('|') for i in [start,*range(start+2,start+8)]]
    check(rows==expected,'Markdown Table III differs from CPU medians')

def width(values):
    return next(n for n in range(1,19) if min(values)>=-(1<<(n-1)) and max(values)<(1<<(n-1)))

def main():
    check_medians()
    m=json.loads((G/'integer.json').read_text())
    counts=[sum(width([field(*row) for row in tree]) for tree in m['leaves'])
            for field in (lambda d,f,u:d,lambda d,f,u:f,lambda d,f,u:u,lambda d,f,u:d+f+u)]
    d,f,u,r=counts
    check(counts==[653,633,651,128],'Field widths')
    check((G/'twelve.v').read_text().count('LUT6 #(')==d+f+r,'Generated LUT6 count')
    print(f'Leaf LUT6s: {64*3*12} fixed, {d+f+u} width only, {d+f+r} with residual')
    for name in ['integer.json','replay.mem','stress.mem','outcomes.txt']:
        check((ROOT/'baseline/generated'/name).read_bytes()==(G/name).read_bytes(),f'Baseline {name}')
    def area(folder):
        text=(E/folder/'hierarchy.rpt').read_text()
        return [int(x) for x in re.findall(r'\|\s*dut\s*\|\s*predictor(?:_\d+)?\s*\|\s*(\d+)',text)]
    old,new=area('one'),area('fpga')
    check(old==[6455] and len(new)==12 and round(sum(new)/12,1)==3650.6,'Routed predictor counts')
    first,final=[json.loads((E/folder/'board.json').read_text()) for folder in ('one','fpga')]
    check(first['model_sha256']==final['model_sha256'],'Baseline model')
    check(len(first['tests'])==2,'Baseline tests')
    for a,b in zip(first['tests'],final['tests']):
        check((a['first'],a['last'],a['events'])==(5,4100,4096),'Baseline counters')
        check((a['set'],a['crc32'])==(b['set'],b['crc32']),'Baseline payload')
    ends=re.findall(r'^  (?:Source|Destination):\s*(\S+)',(E/'fpga/paths.rpt').read_text(),re.M)
    check(len(ends)==40 and all('/dut/' not in n for n in ends),'Check top 20 timing paths')
    q=json.loads((G/'quality.json').read_text())
    daily=[]
    for part in ('validation','test'):
        for day in sorted(q[part]['per_day'],key=int):
            cm=q[part]['per_day'][day]['confusion']
            daily.append(round(100*sum(row[i]/sum(row) for i,row in enumerate(cm))/3,2))
    print('Daily balanced accuracy (%)',daily)
    entries=[]
    for i,(line,moves) in enumerate(zip((G/'replay.mem').read_text().splitlines(),(G/'outcomes.txt').read_text().splitlines())):
        word=int(line[:14],16)
        y=word>>54
        if y==1:continue
        down,flat,up=[((word>>pos & 262143)^131072)-131072 for pos in (0,18,36)]
        short,long=map(int,moves.split())
        a,b=(short,long) if y==0 else (long,short)
        entries.append((i,a,b,abs(up-down),int(line[-4:],16)))
    daily_ticks=[sum(a for i,a,_,_,_ in entries if i//2048==day) for day in (0,1)]
    n=len(entries)
    ticks=sum(x[1] for x in entries)
    reverse=sum(x[2] for x in entries)
    top=sorted(entries,key=lambda x:-x[3])[:n//10]
    check((n,ticks,reverse,daily_ticks)==(2723,-2638,-3421,[-1250,-1388]),'Replay results')
    check(sum(x[1] for x in top)==-209 and sum(x[4]==1 for x in entries)==2520,'Direction gap or spread')
    print(f'Ticks by day {daily_ticks}. Mean model {ticks/n:.4f}, reverse {reverse/n:.4f}, fair side {(ticks+reverse)/(2*n):.4f}, difference {(ticks-reverse)/(2*n):.4f}')
    print(f'Top {len(top)} by absolute up-down gap {sum(x[1] for x in top)/len(top):.4f} ticks/trade')
    print('PASS all 18 MSVC medians in the measurement appendix, leaf counts, both board records and replay comparisons')

if __name__=='__main__':
    main()
