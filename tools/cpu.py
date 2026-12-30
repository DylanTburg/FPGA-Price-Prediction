"""Build in a clean shell or a VS x64 Native Tools command prompt."""
import os,sys,subprocess,shutil,platform,ctypes
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
def avx2():
    if os.name=='nt':return bool(ctypes.windll.kernel32.IsProcessorFeaturePresent(40))
    return Path('/proc/cpuinfo').exists() and 'avx2' in Path('/proc/cpuinfo').read_text()
def main():
    os.chdir(ROOT)
    if platform.machine().lower() not in ('amd64','x86_64'):raise SystemExit('This timer requires x86-64.')
    Path('build').mkdir(exist_ok=True)
    args=sys.argv[1:]
    use=avx2()
    for flag,v in (('--avx2',True),('--portable',False)):
        if flag in args:use=v;args.remove(flag)
    if use:
        from avx_layout import prepare
        prepare()
    exe='build/bench.exe' if os.name=='nt' else 'build/bench'
    src='cpp/benchmark.cpp'
    if shutil.which('cl'):
        cmd=['cl','/nologo','/std:c++17','/O2','/EHsc','/Fobuild/bench.obj','/Fe'+exe]
        if use:cmd+=['/arch:AVX2','/DUSE_AVX2']
    elif shutil.which('g++') or shutil.which('clang++'):
        cmd=[shutil.which('g++') or shutil.which('clang++'),'-std=c++17','-O3','-o',exe]
        if use:cmd+=['-mavx2','-DUSE_AVX2']
    else:
        raise SystemExit('Need an x64 C++ compiler. See README, Windows CPU setup.')
    print(platform.platform(),platform.processor(),flush=True)
    print(' '.join(cmd+[src]),flush=True)
    subprocess.run(cmd+[src],check=True)
    with Path('build/cpu.txt').open('w') as f:
        f.write(platform.platform()+' '+platform.processor()+'\n'+' '.join(cmd+[src])+'\n')
        with subprocess.Popen([exe]+args,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True) as proc:
            for line in proc.stdout:
                print(line,end='');f.write(line)
        if proc.returncode: raise SystemExit(proc.returncode)
if __name__=='__main__':main()
