"""Check released implementation reports, trial summaries, and Ethernet captures offline."""
import csv
import hashlib
import json
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
from statistics import median
from pathlib import Path
from xml.etree import ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
E = ROOT / 'evidence'
HIST = [f'd{day}_{i}' for day in [9, 10] for i in range(3)]
SETS = ['stress', 'fault', *HIST]


def require(value, message):
    if not value:
        raise ValueError(message)


def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()


def read(p):
    return p.read_text(encoding='utf-8')


def load(p):
    return json.loads(read(p))


def md_tables(path):
    md = read(ROOT/path)
    groups = re.findall(r'(?m)(?:^\|.*\|\n)+', md)
    tables = [[s.strip('|').split('|') for s in g.splitlines() if not s.startswith('|--')]
              for g in groups]
    return tables


def paper_tables():
    tables = md_tables('docs/measurements.md')
    article = md_tables('docs/report.md')
    require(len(tables) == 8, 'Measurement table count')
    require(article == [tables[i] for i in (4, 5, 0, 7)], 'Article and appendix differ')
    root = [[v.strip() for v in row] for row in md_tables('README.md')[1]]
    require(root[1:] == article[1][1:], 'README quote results differ')
    with zipfile.ZipFile(ROOT/'docs/FPGA-Price-Prediction.docx') as z:
        doc = ET.fromstring(z.read('word/document.xml'))
    w = '{http://schemas.openxmlformats.org/wordprocessingml/2006/main}'
    word = [[[ ''.join(t.text or '' for t in c.iter(w+'t')) for c in r.findall(w+'tc')]
             for r in table.findall(w+'tr')] for table in doc.iter(w+'tbl')]
    require(article == word, 'Word and Markdown tables differ')
    print('PASS four article tables, Word, Markdown, README and measurement appendix')
    return tables


def check_clang():
    log = read(E/'clang-stream.txt')
    for name, digest in re.findall(r'^(\S+) SHA256 (\w+)', log, re.M):
        if not name.startswith('build/'):
            require(sha(ROOT/name) == digest, name)
    require('PASS all worker checksums' in log, 'Clang checksum result')
    for n in (1, 2, 4, 6, 8, 16):
        for kernel in ('avx2','indexed32','gather32'):
            rows = re.findall(fr'^trial (\d+) workers {n} {kernel} M/s ([0-9.]+)',log,re.M)
            require(sorted(int(k) for k, _ in rows)==[1,2,3,4,5], 'Clang trials')
            v = list(float(t) for _, t in rows)
            summary = re.search(fr'^\s*{kernel}\s+{n}\s+([.\d]+)\s+([.\d]+)\s+([.\d]+)',log,re.M)
            require(summary and list(map(float,summary.groups()))==[min(v),median(v),max(v)], 'Clang table')
            if n==16 and kernel=='indexed32':
                require(median(v)==247.940,'Clang figure')
    print('PASS 90 prepared Clang trials and 18 summaries')


def timing(folder):
    text = read(folder/'timing.rpt')
    require('All user specified timing constraints are met.' in text, folder)
    require(re.search(r'checking unconstrained_internal_endpoints\s+\(0\)',text), 'Internal constraints')
    row = text[text.index('WNS(ns)'):].splitlines()[2].split()
    for a in (0,4,8):
        require(float(row[a])>=0 and float(row[a+1])==0 and int(row[a+2])==0 and int(row[a+3])>0,folder)
    require(re.search(r'nets with routing errors[. ]+:\s+0\s*:',read(folder/'route.rpt')), 'Routing')
    return row[0]+' / '+row[4]


def utilization(folder):
    s = read(folder/'utilization.rpt')
    return [int(re.search(r'^\| '+name+r'\s+\|\s+(\d+)\s+\|',s,re.M)[1])
            for name in ('Slice LUTs','Slice Registers','Block RAM Tile','DSPs')]


def check_boards(tables):
    data = E/'quote150'/'ready.json'
    golden = {k.replace(chr(92),'/'):v for k,v in load(data)['fixture'].items()}
    for k,v in golden.items():
        if not k.startswith('build/'):
            source = ROOT/('baseline/quote100/prepare.py' if k=='path/prepare.py' else k)
            require(sha(source)==v,k)
    crcs = {}
    for i,(mhz,cycles) in enumerate([(100,11),(150,9)],1):
        d = E/f'quote{mhz}'
        b = load(d/'board.json')
        require(b['mhz']==mhz and sha(d/'ready.json')==sha(data),'Fixture or clock')
        if mhz==100:
            require(b['sources']==load(data)['rtl'],'Initial RTL provenance')
        for k,v in b['sources'].items():
            if k.startswith('build'):continue
            src = ROOT/'baseline/quote100'/Path(k).name if i==1 and k.startswith('path/') else ROOT/k
            require(sha(src)==v, str(src))
        rec = load(d/'fpga.json')
        require(rec['inputs']==sha(data) and set(rec['results'])==set(SETS),'Mismatched FPGA datasets')
        for name,r in rec['results'].items():
            tag,crc,n,first,last,clock=struct.unpack('<4s5I',bytes.fromhex(r['header']))
            require((tag,n,first,last,clock)==(b'LPS1',4096,cycles,4095+cycles,mhz),name)
            require(crcs.setdefault(name,crc)==crc,'Payload changed')
            require(r['reply_sha256']==golden[f'build/path/{name}.out'],name+' output')
        power = re.search(r'Total On-Chip Power \(W\)\s+\|\s+([.\d]+)', read(d/'power.rpt'))[1]
        expected = [str(mhz),str(first),str(first*1000//mhz),f'{last/mhz:.3f}',
                    *[f'{x:,}' for x in utilization(d)],timing(d),power]
        require([row[i] for row in tables[4][1:]]==expected, 'Table V')
    # Generate the exact Windows text bytes outside a user's local build directory.
    with tempfile.TemporaryDirectory() as temp:
        tmp=Path(temp)
        for file in ('generated/integer.json','path/specialize.py','tools/compact.py'):
            (tmp/file).parent.mkdir(exist_ok=True)
            shutil.copyfile(ROOT/file,tmp/file)
        (tmp/'build/path').mkdir(parents=True)
        subprocess.run([sys.executable,'path/specialize.py'],cwd=tmp,check=True)
        for name in ('forest.v','cuts.vh'):
            win=read(tmp/'build/path'/name).replace('\n','\r\n').encode()
            require(hashlib.sha256(win).hexdigest()==b['sources']['build\\path\\'+name],name)
    print('PASS two board builds, 16 response digests, cycle stamps, source hashes and Table V')
    return golden,sha(data),{k.replace(chr(92),'/'):v for k,v in b['sources'].items()}


def check_software(tables,key):
    cpu = {}
    for name in ('cpu','clang','gpu'):
        s=read(E/(name+'-quote.txt'))
        require('Fixture '+key in s and ('PASS CUDA path' if name=='gpu' else 'PASS CPU path') in s,name)
        matches=re.findall(r'^((?:path|cpp)/\S+) ([a-f0-9]{64})$',s,re.M)
        require(len(matches)==6 and all(sha(ROOT/k)==v for k,v in matches),'Source mismatch')
        if name=='gpu':
            for k in SETS:
                require('PASS '+k+' 4096 packets + one with resident history' in s,k)
            continue
        for kernel in ('Indexed32','AVX2','Gather32'):
            values=[]
            for k in SETS:
                prefix=f'PASS {k} {kernel} 4096 packets'
                require(prefix in s,prefix)
                if k in HIST:
                    m=re.search(prefix+r' \| median stream M/s ([.\d]+) \| raw single median/p99 ns ([.\d]+) / ([.\d]+)',s)
                    values.append(tuple(map(float,m.groups())))
            cpu[name,kernel]=tuple(map(median,zip(*values)))
    expected=[['FPGA, local RAM','60.0 ns','Fixed',f'{4096*150/4104:.3f}']]
    for name,kernel,label in [('cpu','AVX2','i9 MSVC, AVX2'),('clang','Indexed32','i9 Clang, Indexed32')]:
        rate,ns,p99=cpu[name,kernel]
        require(rate==max(v[0] for (m,_),v in cpu.items() if m==name),label)
        expected.append([label,f'{ns:.1f} ns',f'{p99:.1f} ns',f'{rate:.3f}'])
    gpu={}
    for n in (1,4096):
        rows=[]
        for k in HIST:
            m=re.search(fr'^{k} n={n} resident median ([.\d]+) us ([.\d]+) M/s, pinned roundtrip median ([.\d]+) us',s,re.M)
            rows.append(tuple(map(float,m.groups())))
        gpu[n]=tuple(map(median,zip(*rows)))
    expected.extend([['RTX 3070, resident',f'{gpu[1][0]:.2f} µs','N/A',f'{gpu[4096][1]:.2f}'],
                     ['RTX 3070, transfers',f'{gpu[1][2]:.2f} µs','N/A',f'{4096/gpu[4096][2]:.2f}']])
    require(tables[5][1:]==expected,'Table VI '+str(expected))
    require(round((4096*150/4104)/cpu['clang','Indexed32'][0],2)==9.22,'Ordered stream ratio')
    print('PASS CPU window medians and P99s, GPU windows, ordered rate ratio and Table VI')


def check_ethernet(tables,golden,sources):
    d=E/'ethernet'
    for name,digest in load(d/'image.json')['rtl'].items():
        k=name.replace(chr(92),'/')
        require((sources[k] if k in sources else sha(ROOT/k))==digest,k)
    require(timing(d)=='1.194 / 0.026' and utilization(d)==[9468,7356,0,76], 'Ethernet build')
    for direction,num,pair in [('rx',4,[22,2]),('tx',3,[10,-10])]:
        s=read(d/(direction+'.rpt'))
        edges=list(map(float,re.findall(r'Requirement:\s+([-\d.]+)ns',s)))
        require(sorted(edges)==sorted(pair*num) and s.count('Slack (MET)')==2*num, direction)
    for i,k in enumerate(('stress','d9_0'),1):
        p,=d.glob(f'*-{k}-*.json')
        j=load(p)
        require(j['set']==k and j['transport']=='ethernet' and j['target']=='fpga' and j['warmup']==32,k)
        require(j['input_sha256']==golden[f'build/path/{k}.in'] and j['output_sha256']==golden[f'build/path/{k}.out'],k)
        rows=list(csv.DictReader(read(p.with_suffix('.csv')).splitlines()))
        require([int(r['seq']) for r in rows]==list(range(4096)),k+' sequence')
        stat=[int(r['status']) for r in rows]
        require([stat.count(a) for a in range(6)]==j['counts'] and sum(j['counts'])==4096,'Status')
        t=sorted(int(r['rtt_ns']) for r in rows[32:])
        stats=[t[0]/1000,median(t)/1000,t[(99*len(t)-1)//100]/1000]
        require(stats[1:]==[j['median_us'],j['p99_us']] and tables[6][i][1:]==[f'{a:,.1f}' for a in stats],k)
    print('PASS 8192 UDP records, RMII edges and Table VII')


def check_inference(t):
    q = load(ROOT/'generated/quality.json')['test']
    for row,k in zip(t[0][1:],['flat','imbalance','float','integer']):
        a=q[k]
        require(row[1:]==[f"{100*a['accuracy']:.2f}%",f"{100*a['balanced_acc']:.2f}%",
                          f"{a['macro_f1']:.3f}"],'Table I')
    for col,(folder,n,mhz) in enumerate([('one',1,100),('fpga',12,150)],1):
        d=E/folder
        counts=re.findall(r'\|\s*dut\s*\|\s*predictor(?:_\d+)?\s*\|\s*(\d+)',read(d/'hierarchy.rpt'))
        area=sum(map(int,counts))/n
        last=load(d/'board.json')['tests'][0]['last']
        expected=[f'{n} × {mhz} MHz',f'{area:,.1f}' if n>1 else f'{area:,.0f}',
                  *[f'{x:,}' for x in utilization(d)],timing(d),f'{5000/mhz:.2f}',f'{4096*mhz/last:,.2f}']
        require([r[col] for r in t[1][1:]]==expected,'Table II '+str(expected))
    with (E/'gpu/samples.csv').open(newline='') as f:
        samples=[s for s in csv.DictReader(f) if s['mode']=='resident']
    for r in t[3][1:]:
        n=int(r[0].replace(',',''))
        for k,cell in zip(('thread64','thread32','warp64'),r[1:]):
            rate=median(float(x['million_per_sec']) for x in samples
                        if int(x['batch'])==n and x['kernel']==k)
            expected=f'{rate:,.3f}' if n==1 else f'{rate:,.2f}'
            require(cell==expected, f'Table IV {n} {k} expected {expected}')
    events=read(ROOT/'generated/replay.mem').splitlines()
    outcomes=read(ROOT/'generated/outcomes.txt').splitlines()
    by_side={0:[],2:[]}
    for event,outcome in zip(events,outcomes):
        side=int(event[:2],16)>>6
        if side!=1:
            by_side[side].append(int(outcome.split()[side//2]))
    for row,a in zip(t[7][1:],[by_side[2],by_side[0],by_side[2]+by_side[0]]):
        require(row[1:]==[f'{x:,}'.replace('-','−') for x in
                           [len(a),sum(v>0 for v in a),a.count(0),sum(a)]],'Table VIII')
    print('PASS quality, routed resources, resident CUDA medians and directional outcomes')


def review_constraints():
    # Compare the actual archived reports. Timing warnings are not waived.
    checks = {
        'quote150': {'DPOP-2':76,'DPIP-1':3,'PDCN-1569':6,'REQP-1840':2},
        'ethernet': {'DPOP-2':76,'PDCN-1569':6}
    }
    for folder, want in checks.items():
        text = read(E/folder/'drc.rpt')
        found = re.findall(r'^\| (\S+)\s+\| Warning\s+\|[^|]+\|\s+(\d+)\s+\|',text,re.M)
        require({k:int(v) for k,v in found}==want and
                int(re.search(r'Violations found: (\d+)',text)[1])==sum(want.values()), folder+' DRC')
        require(text.count("O6=0")==6 and text.count('forest/t2_53_1 (pin')==6, 'Constant LUT')
    model=load(ROOT/'generated/integer.json')
    require(set(sum(row) for row in model['leaves'][53])=={0,1}, 'Residual sign')
    require(model['leaves'][0][54]==[890,-484,-406], 'Spread counterexample')
    require(len({(i,b) for t in model['splits'] for i,b in t if i in (3,11,12)})==38,
            'Imbalance count')
    require(re.search(r'forest\s+\| path_predictor\s+\|\s+6853 ',read(E/'quote150/hierarchy.rpt')),
            'Quote forest attribution')
    m=read(E/'ethernet/methodology.rpt')
    require('Violations found: 4' in m and m.count('TIMING-18#')==3 and m.count('XDCH-1#')==1,
            'Ethernet methodology')
    for kind,n,delays,slack in [('rx',4,(15,3),(1.194,1.978)),('tx',3,(4.5,-2),(4.789,7.531))]:
        data=read(E/f'ethernet/{kind}.rpt')
        nums=[float(x) for x in re.findall(r'(?:Input|Output) Delay:\s+([-0-9.]+)ns',data)]
        vals=[float(x) for x in re.findall(r'Slack \(MET\) :\s+([-0-9.]+)ns',data)]
        require(len(nums)==len(vals)==2*n,kind+' I/O paths')
        for delay,minimum in zip(delays,slack):
            matching=[v for x,v in zip(nums,vals) if x==delay]
            require(len(matching)==n and min(matching)==minimum, kind+' delay and slack')
    print('PASS recorded DRC counts and I/O timing checks. Warnings remain documented.')


def main():
    review_constraints()
    tables=paper_tables()
    check_inference(tables)
    check_clang()
    golden,key,sources=check_boards(tables)
    check_software(tables,key)
    from window_summary import rows
    require(list(csv.reader(read(E/"windows.csv").splitlines()))==list(rows()),"Window summary")
    check_ethernet(tables,golden,sources)


if __name__=='__main__':
    main()
