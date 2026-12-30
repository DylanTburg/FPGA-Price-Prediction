"""Compile and run the standalone multicore experiment with the existing CPU kernels."""
import argparse
import ctypes,hashlib,os,platform,shutil,subprocess
from pathlib import Path
from datetime import datetime
os.chdir(Path(__file__).resolve().parents[1])
win=os.name=='nt'
parser=argparse.ArgumentParser()
parser.add_argument('--clang',action='store_true',help='Use clang-cl on Windows or clang++ on Linux')
options=parser.parse_args()
from find_clang import clang
compiler=clang() if options.clang else None
if options.clang and not compiler:
    parser.error('Clang requested but missing in Visual Studio and on PATH. No fallback benchmark was run.')
if platform.machine().lower() not in ('amd64','x86_64') or not (ctypes.windll.kernel32.IsProcessorFeaturePresent(40) if win else 'avx2' in Path('/proc/cpuinfo').read_text()):
    raise SystemExit('Requires x86-64 and AVX2')
out=Path('build/scale')
out.mkdir(parents=True,exist_ok=True)
from avx_layout import prepare
prepare()
exe=out/('scale.exe' if win else 'scale')
if win:
    cmd=[compiler or 'cl']+(['--target=x86_64-pc-windows-msvc'] if compiler else [])+['/std:c++17','/O2','/EHsc','/arch:AVX2','/DUSE_AVX2','/Fobuild/scale/scale.obj','/Fe'+str(exe),'cpp/scale.cpp']
else:
    cmd=[compiler or shutil.which('g++') or 'clang++','-std=c++17','-O3','-mavx2','-DUSE_AVX2','-pthread','cpp/scale.cpp','-o',str(exe)]
log=out/(datetime.now().strftime('run-%Y%m%d-%H%M%S-%f')+'.txt')
with log.open('x',encoding='utf-8') as f:
    def emit(s):
        print(s,flush=True)
        print(s,file=f,flush=True)
    emit(platform.platform()+' '+platform.processor())
    for name in ['cpp/benchmark.cpp','cpp/scale.cpp','cpp/fast_avx.hpp','tools/avx_layout.py','build/avx_layout.hpp','generated/integer.json','generated/model.hpp','generated/replay.mem','generated/stress.mem']:
        emit(name+' SHA256 '+hashlib.sha256(Path(name).read_bytes()).hexdigest())
    for args in ([[compiler,'--version']] if compiler else [])+[cmd,[str(exe)]]:
        emit(' '.join(args))
        with subprocess.Popen(args,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,errors='replace') as p:
            for line in p.stdout:emit(line.rstrip())
        if p.returncode:raise SystemExit(p.returncode)
print('Saved',log.resolve())
