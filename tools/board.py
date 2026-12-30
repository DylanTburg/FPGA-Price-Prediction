"""Nexys A7 serial host. Only issue and retire cycles in fabric are timed."""
import argparse,json,struct,zlib,hashlib,zipfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]

def fixture(name):
    rows=(ROOT/'generated'/(name+'.mem')).read_text().splitlines()
    if len(rows)!=4096 or any(len(x)!=78 for x in rows):raise ValueError('Bad vector count/width')
    payload=b''.join(bytes.fromhex(x[14:])[::-1] for x in rows)
    expected=[bytes.fromhex(x[:14])[::-1] for x in rows]
    return payload,expected

MODES={'fast':('quad',5,100,4),'deep':('quad_deep',9,100,4),'125':('quad125',5,125,4),
       'six':('six125',5,125,6),'eight':('eight125',5,125,8),
       'ten':('ten125',5,125,10),
       'twelve150':('twelve150',5,150,12),'twelve125':('twelve125',5,125,12)}

def verify(port,name,cycles,mhz=100,lanes=4):
    payload,expected=fixture(name)
    tag=f'{lanes:X}'.encode('ascii')
    if port.write(b'LBK'+tag+payload)!=len(payload)+4: raise ValueError('Short write')
    port.flush()
    raw=port.read(24)
    if len(raw)!=24:raise ValueError(f'No {lanes}-lane reply. Check COM and LED2. Program the matching bitstream in Hardware Manager and retry.')
    magic,crc,n,first,last,clock=struct.unpack('<4sIIIII',raw)
    if magic!=b'LBR'+tag or n!=4096 or crc!=zlib.crc32(payload):
        raise ValueError(f'Bad header/CRC {raw.hex()}')
    if clock!=mhz:raise ValueError(f'Bitstream declares {clock} MHz, requested {mhz} MHz. Check the loaded image and run mode.')
    groups=(n+lanes-1)//lanes
    if first!=cycles or last!=first+groups-1:
        raise ValueError(f'Unexpected latency {first}..{last}. Confirm mode and programmed bitstream.')
    output=port.read(n*7)
    for i,e in enumerate(expected):
        actual=output[i*7:i*7+7]
        if e!=actual:raise ValueError(f'{name} row {i}: expected {e.hex()} got {actual.hex()}')
    ns=1000*first/mhz
    rate=n*mhz/(last-first+1)
    burst=n*mhz/last
    print(f'PASS {name}: {n} events, {3*n} scores, {n} decisions. First {first}, last {last}, {lanes} lanes, II 1.')
    print(f'Nominal {mhz} MHz | {ns:g} ns | {lanes*mhz} M/s full lanes | {rate:.3f} M/s useful during issue | {burst:.3f} M/s including fill')
    stats=dict(set=name,events=n,first=first,last=last,lanes=lanes,clock_mhz_nominal=clock,
               latency_ns_nominal=ns,peak_mps_nominal=lanes*mhz,padded_slots=groups*lanes-n,
               stream_mps_nominal=rate,burst_mps_nominal=burst,crc32=f'{crc:08X}')
    if name=='replay':
        outcomes=(ROOT/'generated/outcomes.txt').read_text().splitlines()
        if len(outcomes)!=n:raise ValueError("Bad trade fixture length")
        moves=[]
        for i,row in enumerate(outcomes):
            label=output[7*i+6]>>6
            if label!=1:moves.append(int(row.split()[label//2]))
        stats.update(mock_trades=len(moves),mock_ticks=sum(moves))
        print('Mock only, entry +1 exit +10, round trips',len(moves),'gross ticks',sum(moves))
    return stats
def main():
    import serial
    p=argparse.ArgumentParser()
    p.add_argument('port')
    p.add_argument('mode',type=str.lower,choices=[*MODES,"twelve"],default='fast',nargs='?')
    args=p.parse_args()
    if args.mode == 'twelve':
        from build_twelve import selection
        args.mode=selection()
    dirname,cycles,mhz,lanes=MODES[args.mode]
    folder=ROOT/'build'/dirname
    folder.mkdir(parents=True,exist_ok=True)
    report=folder/'board.json'

    with serial.Serial(args.port,1000000,timeout=5,write_timeout=10) as port:
        port.reset_input_buffer()
        metrics=[verify(port,n,cycles,mhz,lanes) for n in ('replay','stress')]
    record=dict(mode=args.mode,tests=metrics,model_sha256=hashlib.sha256((ROOT/'generated/integer.json').read_bytes()).hexdigest())
    bit=folder/'lutbook.bit'
    if bit.exists():record['local_bitfile_sha256']=hashlib.sha256(bit.read_bytes()).hexdigest()
    report.write_text(json.dumps(record,indent=2))
    bundle=folder/'results.zip'
    with zipfile.ZipFile(bundle,'w',zipfile.ZIP_DEFLATED) as z:
        for f in [report,*sorted(folder.glob('*.rpt'))]:
            z.write(f,f.name)
    print('Saved',bundle)

if __name__=='__main__':
    try:main()
    except Exception as e:raise SystemExit(f'FAIL {e}')
