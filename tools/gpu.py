"""Generate the CUDA specialization, build it, and archive a checked run."""
import argparse, hashlib, json, os, platform, shutil, subprocess, sys, zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT/'build'/'gpu'

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def generate():
    OUT.mkdir(exist_ok=True, parents=True)
    src = ROOT/'generated/integer.json'
    m = json.loads(src.read_text())
    if sha(src) != json.loads((ROOT/'generated/quality.json').read_text())['model_sha256']:
        raise ValueError("Model hash differs from the evaluation record")
    splits, leaves = m['splits'], m['leaves']
    if len(splits)!=64 or len(leaves)!=64:
        raise ValueError("Expected 64 trees")
    full, small, cuts = [], [], []
    bias = [0,0]
    body = ['template<bool compact> HD Word score(const Row& x, const Word *full, const unsigned *small) {',
            'Word total=0; int d=0,f=0,r=0;']
    for t,(tree,table) in enumerate(zip(splits,leaves)):
        if len(tree)!=6 or len(table)!=64 or any(not(0<=i<16 and -32768<=b<32768) for i,b in tree):
            raise ValueError("Invalid tree")
        if t%8==0:
            widths = [0,0,0]
            body.append('{ unsigned part=0;')
        base=[min(v[k] for v in table) for k in (0,1)]
        for k in (0,1):
            bias[k]+=base[k]
            widths[k]+=max(v[k] for v in table)-base[k]
        widths[2]+=2
        if widths[0]>=8192 or widths[1]>=8192 or widths[2]>=64:
            raise ValueError("13/13/6 partial overflow")
        for a,b,c in table:
            if not all(-2048<=v<2048 for v in (a,b,c)) or abs(a+b+c)>1:
                raise ValueError("Invalid fixed-point leaf")
            full.append((a+2048)|((b+2048)<<20)|((c+2048)<<40))
            small.append((a-base[0])|((b-base[1])<<13)|((a+b+c+1)<<26))
        expr=' | '.join(f'((x.v[{i}] > {b}) << {k})' for k,(i,b) in enumerate(tree))
        body.append(f'{{ unsigned index={t*64}u + ({expr}); if constexpr(compact) part+=small[index]; else total+=full[index]; }}')
        if t%8==7:
            body.append('if constexpr(compact){ d+=part&8191; f+=(part>>13)&8191; r+=part>>26; } }')
    body.extend(['if constexpr(compact){',f'd+=({bias[0]}); f+=({bias[1]});',
                 'return pack_scores(d,f,r-64-d-f); } else return decode(total);','}'])
    for start in (0,32):
        for k in range(6):
            for t in range(start,start+32):
                i,b=splits[t][k]
                cuts.append(i<<16 | (b&65535))
    def array(kind,name,seq):
        return f'static const {kind} {name}[]={{\n'+',\n'.join(','.join(str(v)+('ULL' if kind=='Word' else 'u') for v in seq[i:i+8]) for i in range(0,len(seq),8))+'\n};\n'
    (OUT/'model.cuh').write_text(array('Word','table64',full)+array('unsigned','table32',small)+
                                   array('unsigned','split_words',cuts)+'\n'.join(body)+'\n')

def main():
    os.chdir(ROOT)
    ap=argparse.ArgumentParser()
    ap.add_argument('--device',default=0,type=int)
    ap.add_argument('--generate',action='store_true')
    args=ap.parse_args()
    generate()
    if args.generate: return
    exe=OUT/('bench.exe' if os.name=='nt' else 'bench')
    if not shutil.which('nvcc'):raise RuntimeError('CUDA Toolkit nvcc missing')
    (OUT/'results.zip').unlink(missing_ok=True)
    log=OUT/'run.txt'
    with log.open('w',encoding='utf-8') as f:
        def emit(x):
            print(x,flush=True)
            print(x,file=f,flush=True)
        def run(cmd):
            emit(' '.join(map(str,cmd)))
            with subprocess.Popen(cmd,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,errors='replace') as proc:
                for line in proc.stdout:emit(line.rstrip())
            if proc.returncode:raise RuntimeError(f'{cmd[0]} failed. See {log}')
        emit(platform.platform())
        for p in ['cuda/benchmark.cu','tools/gpu.py','generated/integer.json','generated/replay.mem','generated/stress.mem','build/gpu/model.cuh']:
            emit(p+' SHA256 '+sha(Path(p)))
        run(['nvcc','--version'])
        if shutil.which('nvidia-smi'):
            info=subprocess.run(['nvidia-smi','--query-gpu=name,driver_version','--format=csv'],capture_output=True,text=True)
            if info.returncode==0:emit(info.stdout.strip())
        cmd=['nvcc','-std=c++17','-O3','-arch=sm_86','-Ibuild/gpu','-Xptxas=-v']
        if os.name=='nt':cmd+=['-Xcompiler=/EHsc']
        run(cmd+['cuda/benchmark.cu','-o',str(exe)])
        run([str(exe),str(args.device)])
    if 'PASS CUDA benchmark' not in log.read_text(encoding='utf-8'):
        raise RuntimeError('No completion marker')
    with zipfile.ZipFile(OUT/'results.zip','w',zipfile.ZIP_DEFLATED) as z:
        for item in [log,OUT/'samples.csv']:z.write(item,item.name)
    print('Saved',OUT/'results.zip')

if __name__=='__main__':
    try:main()
    except Exception as e:sys.exit(f'FAIL {e}')
