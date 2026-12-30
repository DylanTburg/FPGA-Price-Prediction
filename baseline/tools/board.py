"""Nexys A7 serial host. Only issue and retire cycles in fabric are timed."""
import argparse,json,struct,zlib
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]

def fixture(name):
    rows=(ROOT/'generated'/(name+'.mem')).read_text().splitlines()
    if len(rows)!=4096 or any(len(x)!=78 for x in rows):raise ValueError('Bad vector count/width')
    payload=b''.join(bytes.fromhex(x[14:])[::-1] for x in rows)
    expected=[bytes.fromhex(x[:14])[::-1] for x in rows]
    return payload,expected

def verify(port,name,cycles):
    payload,expected=fixture(name)
    if port.write(b'LBK1'+payload)!=len(payload)+4: raise ValueError('Short write')
    port.flush()
    raw=port.read(20)
    if len(raw)!=20:raise ValueError('No complete header. Check COM, bitstream, LED2, press CPU RESET and retry.')
    magic,crc,n,first,last=struct.unpack('<4sIIII',raw)
    if magic!=b'LBR1' or n!=4096 or crc!=zlib.crc32(payload):
        raise ValueError(f'Bad header/CRC {raw.hex()}')
    if first!=cycles or last!=first+n-1:
        raise ValueError(f'Unexpected latency {first}..{last}. Confirm mode and programmed bitstream.')
    output=port.read(n*7)
    for i,e in enumerate(expected):
        actual=output[i*7:i*7+7]
        if e!=actual:raise ValueError(f'{name} row {i}: expected {e.hex()} got {actual.hex()}')
    print(f'PASS {name}: {n} events, {3*n} scores, {n} decisions. First {first}, last {last}, II 1. Core {first*10} ns at nominal 100 MHz.')
    stats=dict(set=name,events=n,first=first,last=last,latency_ns_nominal=first*10,crc32=f'{crc:08X}')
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
    p.add_argument('mode',choices=['fast','deep'],default='fast',nargs='?')
    args=p.parse_args()
    folder=ROOT/'build'/args.mode
    folder.mkdir(parents=True,exist_ok=True)
    report=folder/'board.json'
    report.unlink(missing_ok=True)
    with serial.Serial(args.port,1000000,timeout=5,write_timeout=10) as port:
        port.reset_input_buffer()
        metrics=[verify(port,n,5 if args.mode=='fast' else 9) for n in ('replay','stress')]
    import hashlib
    report.write_text(json.dumps(dict(mode=args.mode,tests=metrics,model_sha256=hashlib.sha256((ROOT/'generated/integer.json').read_bytes()).hexdigest()),indent=2))
if __name__=='__main__':
    try:main()
    except Exception as e:raise SystemExit(f'FAIL {e}')
