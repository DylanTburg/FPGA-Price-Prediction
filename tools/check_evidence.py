"""Independently cross-check the frozen evidence with standard Python."""
import csv, hashlib, json, math, re, zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
G = ROOT/'generated'
E = ROOT/'evidence'
B = E/'fpga'

def require(x, why):
    if not x:
        raise ValueError(why)

def main():
    q = json.loads((G/'quality.json').read_text())
    b = json.loads((B/'board.json').read_text())
    digest = hashlib.sha256((G/'integer.json').read_bytes()).hexdigest()
    require(digest == q['model_sha256'] == b['model_sha256'], 'Model mismatch')
    require(b['mode']=='twelve150' and [t['set'] for t in b['tests']]==['replay','stress'], 'Unexpected build or tests')
    for t in b['tests']:
        rows = (G/(t['set']+'.mem')).read_text().splitlines()
        data = b''.join(bytes.fromhex(r[14:])[::-1] for r in rows)
        require(f'{zlib.crc32(data):08X}'==t['crc32'], 'Payload CRC')
        n, lanes, mhz = len(rows), t['lanes'], t['clock_mhz_nominal']
        require((n, lanes, mhz, t['events'], t['first'])==(4096,12,150,4096,5),'Fixture dimensions')
        groups = math.ceil(n/lanes)
        require(t['last']==groups-1+t['first'] and t['padded_slots']==groups*lanes-n,'Cycle stamps')
        burst = n*mhz/t['last']
        for key, val in [('burst_mps_nominal',burst),('stream_mps_nominal',n*mhz/groups),
                         ('latency_ns_nominal',1000*t['first']/mhz),('peak_mps_nominal',mhz*lanes)]:
            require(math.isclose(t[key],val),key)
        if t['set']=='replay':
            trades=[]
            sides={0:[],2:[]}
            lines=(G/'outcomes.txt').read_text().splitlines()
            require(len(lines)==n,'Outcomes')
            for row,line in zip(rows,lines):
                action=int(row[:2],16)>>6
                if action!=1:
                    ticks=int(line.split()[action//2])
                    trades.append(ticks)
                    sides[action].append(ticks)
            require([(len(side),sum(side)) for side in (sides[2],sides[0])]==[(1374,-1356),(1349,-1282)],'Mock long and short results')
            require(sum(t>0 for t in trades)==25,'Positive round trips')
            require((len(trades),sum(trades))==(t['mock_trades'],t['mock_ticks']),'Mock result')
    for key in ['flat','imbalance','float','integer']:
        v=q['test'][key]
        cm=v['confusion']
        require(sum(map(sum,cm))==q['test']['n'],'Test count')
        require(math.isclose(sum(r[i]/sum(r) for i,r in enumerate(cm))/3,v['balanced_acc']),key)
        require(math.isclose(sum(r[i] for i,r in enumerate(cm))/q['test']['n'],v['accuracy']),key)
    model=json.loads((G/'integer.json').read_text())
    splits=model['splits']
    unique=lambda trees:len({tuple(pair) for tree in trees for pair in tree})
    require(unique(splits)==223 and sum(unique(splits[i:i+8]) for i in range(0,64,8))==343,'Comparator counts')
    residuals=[sum(leaf) for table in model['leaves'] for leaf in table]
    require([residuals.count(v) for v in (-1,0,1)]==[419,3226,451],'Residual distribution')
    first=bytes.fromhex((G/'replay.mem').read_text().splitlines()[0][14:])[::-1]
    x=[int.from_bytes(first[i:i+2],'little',signed=True) for i in range(0,32,2)]
    addresses=[sum((x[j]>cut)<<i for i,(j,cut) in enumerate(tree)) for tree in splits]
    chosen=[table[a] for table,a in zip(model['leaves'],addresses)]
    require(addresses[0]==50 and chosen[0]==[-8,288,-280],'Tree illustration')
    require(chosen[1]==[-64,268,-203] and sum(map(sum,chosen))==-1,'Residual example')
    require(list(map(sum,zip(*chosen)))==[-696,2099,-1404],'First prediction')
    require(sum(((leaf[0]>>3)&1)<<i for i,leaf in enumerate(model['leaves'][0]))==0xa2ce890b22218581,'Bit plane example')
    timing=(B/'timing.rpt').read_text()
    require('All user specified timing constraints are met.' in timing,'Timing')
    require(re.search(r'checking unconstrained_internal_endpoints\s+\(0\)',timing),'Missing constraints')
    require(re.search(r'raw_clk\s+6\.667\s+', (B/'clocks.rpt').read_text()),'Clock')
    require(re.search(r'nets with routing errors[. ]+:\s+0\s*:',(B/'route.rpt').read_text()),'Routing')
    with (E/'cpu-stream.csv').open() as f:
        best=max(csv.DictReader(f),key=lambda r:float(r['median_mps']))
    cpu=float(best['median_mps'])
    print(f"Best MSVC median {cpu:.3f} M/s, {best['kernel']} with {best['workers']} workers")
    print(f"FPGA {burst:.3f} M/s including fill, prepared Clang Indexed32 247.940 M/s (16 workers)")
    import audit_paper
    audit_paper.main()
    import check_paths
    check_paths.main()
    from check_gpu import check
    winners = check()
    print(f"GPU prepared 4096 resident median {winners['resident',4096]:.3f} M/s")
    print("PASS saved summaries, model, fixture CRCs, mock replay, quality and report checks")
    print("Offline only. No hardware transactions or raw-trace validation.")
if __name__=='__main__':main()
