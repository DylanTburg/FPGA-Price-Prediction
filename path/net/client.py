"""Standalone UDP tester for one isolated Ethernet cable. No orders leave the demo."""
import argparse,csv,hashlib,json,socket,time,sys,statistics,struct
from pathlib import Path
p=argparse.ArgumentParser()
p.add_argument('target',choices=['cpu','clang','gpu','fpga'])
p.add_argument('--loop',action='store_true')
p.add_argument('--set',default='stress')
args=p.parse_args()
if args.loop and args.target=='fpga': p.error('Use the physical link for the board')
base=Path(__file__).resolve().parent
if not (base/'sets.txt').exists():base=base.parents[1]/'build/path'
if args.set not in (base/'sets.txt').read_text().splitlines():p.error('Unknown set')
inp=(base/(args.set+'.in')).read_bytes()
out=(base/(args.set+'.out')).read_bytes()
if len(inp)!=4096*32 or len(out)!=4096*24:sys.exit('Wrong fixture size')
host,device=('127.0.0.1','127.0.0.1') if args.loop else ('192.0.2.1','192.0.2.2')
where='loopback' if args.loop else 'ethernet'
file=base/f'{args.target}-{where}-{args.set}-{time.time_ns()}'
times=[]
actions=[0]*6
with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as s:
    s.bind((host,0))
    s.connect((device,49001))
    s.settimeout(2)
    # Immediate reset at the start of a new run. No retries inside a stream.
    s.send(b'LBR0'+bytes(28))
    if s.recv(128)!=b'LBA0'+bytes(20):sys.exit('Bad reset acknowledgement')
    print('Reset acknowledged',device,where,flush=True)
    for i in range(4096):
        q=inp[32*i:32*i+32]
        expected=out[24*i:24*i+24]
        t=time.perf_counter_ns()
        s.send(q)
        try: answer=s.recv(128)
        except TimeoutError:sys.exit(f'No reply at row {i}. Restart from reset.')
        elapsed=time.perf_counter_ns()-t
        if answer!=expected:sys.exit(f'FAIL {i} received {answer.hex()} expected {expected.hex()}')
        times.append(elapsed)
        st=answer[16]
        actions[st]+=1
        if st in [1,2] and actions[st]<=2:
            price,size=struct.unpack_from('<II',answer,8)
            print(i,'BUY' if st==1 else 'SELL',size/1000,'at',price/100,'(mock)')
with file.with_suffix('.csv').open('w',newline='') as f:
    w=csv.writer(f)
    w.writerow(['seq','rtt_ns','status'])
    w.writerows((i,t,out[i*24+16]) for i,t in enumerate(times))
res={'target':args.target,'transport':where,'set':args.set,'input_sha256':hashlib.sha256(inp).hexdigest(),
     'output_sha256':hashlib.sha256(out).hexdigest(),'counts':actions,'warmup':32}
print('PASS 4096 UDP replies, status counts',actions)
if not actions[5]:
    samples=sorted(times[32:])
    res.update(median_us=statistics.median(samples)/1000,p99_us=samples[(len(samples)*99-1)//100]/1000)
    print('Sender-observed round trip median %.3f us, p99 %.3f us'%(res['median_us'],res['p99_us']))
file.with_suffix('.json').write_text(json.dumps(res,indent=2))
print('Saved',file.with_suffix('.csv'),file.with_suffix('.json'))
