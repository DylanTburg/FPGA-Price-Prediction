"""Windows CMD entry points and evidence capture for packet replay."""
from pathlib import Path
import hashlib,json,os,platform,struct,subprocess,sys,zipfile,zlib
ROOT=Path(__file__).resolve().parents[1]
os.chdir(ROOT)
sys.path.insert(0,'tools')
D=Path('build/path')
SELECT=D/'board.json'
def sha(p):
    return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def require(ok,msg):
    if not ok: raise RuntimeError(msg)
def sources():
    paths=['generated/integer.json','path/engine.v','path/replay.v','rtl/uart.v','board/nexys.xdc',
           'path/build.tcl','board/timing.tcl','path/specialize.py','tools/compact.py',D/'forest.v',D/'cuts.vh']
    return {str(p):sha(p) for p in paths}
def datasets():
    return (D/'sets.txt').read_text().splitlines()
def fixture_digest():
    files=[D/(name+suffix) for name in datasets() for suffix in ('.in','.out')]
    files += [D/'sets.txt',D/'tables.h','generated/model.hpp','generated/integer.json','tools/quotes.py','path/prepare.py']
    return {str(p):sha(p) for p in files}
def check():
    require((D/'ready.json').is_file(),'Run quote.cmd prepare first')
    # The original ready.json binds software logs to the data preparation run.
    # Its old RTL section is historical. The current image has its own source manifest.
    saved=json.loads((D/'ready.json').read_text())['fixture']
    live=fixture_digest()
    legacy='43b06cf6dd1a417c7586c6d7481b99ca7ad2e543d829c5032fcbc74249469f83'
    current='ebd471501c13cca449a41d9e5600ab1070f6ac70c20f81d37fcacc975704444c'
    if saved.get('path/prepare.py')==legacy and live.get('path/prepare.py')==current:
        # Only the RTL generator was moved out of prepare.py in this release.
        # Keep checking every packet, set list, golden reply and software table.
        saved.pop('path/prepare.py')
        live.pop('path/prepare.py')
    require(saved==live,'Inputs changed. Run quote.cmd prepare again.')
def package(path,items):
    with zipfile.ZipFile(path,'w',zipfile.ZIP_DEFLATED) as z:
        for p in items:
            if p.is_file(): z.write(p,p.name)
    print('Saved',path.resolve())
def software(mode,core):
    from avx_layout import prepare
    from find_clang import clang
    win=os.name=='nt'
    exe=D/(mode+('.exe' if win else ''))
    log=D/(mode+'.txt')
    if mode=='gpu':
        cmd=['nvcc','-std=c++17','-arch=sm_86','-O3','-Ibuild/path','-Xptxas=-v']
        if win:cmd.append('-Xcompiler=/EHsc')
        cmd+=['path/gpu.cu','-o',str(exe)]
    else:
        prepare()
        cc=clang() if mode=='clang' else ('cl' if win else 'g++')
        require(cc,'Clang not found in Visual Studio or on PATH')
        if win:
            cmd=[cc]+(['--target=x86_64-pc-windows-msvc'] if mode=='clang' else [])
            cmd+=['/O2','/std:c++17','/EHsc','/arch:AVX2','/DUSE_AVX2','/Fo'+str(D/(mode+'.obj')),'/Fe'+str(exe),'path/cpu.cpp']
        else: cmd=[cc,'-O3','-std=c++17','-mavx2','-DUSE_AVX2','path/cpu.cpp','-o',str(exe)]
    with log.open('w',encoding='utf8') as f:
        def say(line):
            print(line,flush=True); print(line,file=f,flush=True)
        def run(args):
            say(subprocess.list2cmdline(args))
            with subprocess.Popen(args,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,errors='replace') as proc:
                for line in proc.stdout:say(line.rstrip())
            require(proc.returncode==0,'Command failed. See '+str(log))
        say(platform.platform()+' '+platform.processor())
        say('Fixture '+sha(D/'ready.json'))
        for p in ['path/net/server.h','path/common.h','path/gpu.cu','path/cpu.cpp','cpp/benchmark.cpp','cpp/fast_avx.hpp']:
            say(p+' '+sha(p))
        if cmd[0]!='cl':run([cmd[0],'--version'])
        run(cmd)
        say("Binary "+sha(exe))
        run([str(exe)]+([] if mode=='gpu' else [str(core)]))
    print('Saved',log.resolve())
def build(net=False):
    import specialize
    specialize.generate()
    print('Quote path: 9 clocks, 1 packet/cycle, local tree registers',flush=True)
    if not net:
        SELECT.unlink(missing_ok=True)
    # Remove stale completion markers so a failed attempt cannot be mistaken for success.
    for clk in (('ethernet',) if net else (150,125,100)):
        d=D/('ethernet' if net else 'fpga'+str(clk))
        d.mkdir(exist_ok=True)
        failure=d/'timing_failed.txt'
        for p in (failure,d/'pass.txt',d/'diagnostics.zip',d/'reports.zip',d/'vivado.log',*d.glob('*.rpt')):p.unlink(missing_ok=True)
        status=subprocess.run(['cmd.exe','/d','/c','call','vivado.bat','-mode','batch','-nojournal',
            '-log',str(d/'vivado.log'),'-source','path/build.tcl','-tclargs',str(clk)])
        bit=d/'packet.bit'
        if not status.returncode and (d/'pass.txt').is_file() and not failure.exists():
            if net:
                require((d/'pass.txt').read_text().strip()=='LUTBOOK quote path 50 MHz timing checked' and bit.stat().st_size>10000,'Invalid network image')
                (d/'image.json').write_text(json.dumps(dict(bit=sha(bit),rtl={str(p):sha(p) for p in [Path('path/engine.v'),D/'forest.v',D/'cuts.vh',*Path('path/net').glob('*.v'),Path('path/net/nexys.xdc')]}),indent=2))
                package(d/'reports.zip',[d/'image.json',*d.glob('*.rpt')])
                print('PASS Ethernet timing. Program in Hardware Manager:',bit.resolve())
                return
            require((d/'pass.txt').read_text().strip()==f'LUTBOOK quote path {clk} MHz timing checked' and bit.stat().st_size>10000,'Invalid build')
            SELECT.write_text(json.dumps(dict(mhz=clk,bit=sha(bit),sources=sources()),indent=2))
            print('PASS timing. Program in Hardware Manager:',bit.resolve())
            return
        package(d/'diagnostics.zip',[d/'vivado.log',failure,*d.glob('*.rpt')])
        require(not net and failure.exists() and clk>100,'Build failed. Inspect diagnostics.zip')
        print('Timing missed, retrying lower frequency.')
def board(port):
    import serial
    require(SELECT.is_file(),'Build first and program the selected packet.bit')
    record=json.loads(SELECT.read_text())
    clk=record['mhz']
    d=D/('fpga'+str(clk))
    require(record['sources']==sources() and record['bit']==sha(d/'packet.bit'),'Changed image/RTL, rebuild first')
    stats={}
    with serial.Serial(port,1000000,timeout=7,write_timeout=10) as s:
        s.reset_input_buffer()
        for name in datasets():
            payload=(D/(name+'.in')).read_bytes()
            gold=(D/(name+'.out')).read_bytes()
            require(s.write(b'LBP1'+payload)==4+len(payload),'Short write')
            s.flush()
            header=s.read(24)
            require(len(header)==24,'No header. Check COM, CPU RESET and programmed packet.bit')
            got=struct.unpack('<4s5I',header)
            require(got==(b'LPS1',zlib.crc32(payload),4096,9,4104,clk),'Bad header '+repr(got))
            data=s.read(len(gold))
            if data!=gold:
                row=next(i for i in range(4096) if data[24*i:24*i+24]!=gold[24*i:24*i+24])
                raise ValueError(f'{name} first mismatching reply {row}, received {len(data)} bytes')
            stats[name]=dict(header=header.hex(),reply_sha256=hashlib.sha256(data).hexdigest())
            print(f'PASS {name} 4096 replies | {clk} MHz nominal | 9 cycles {9000/clk:.3f} ns | {4096*clk/4104:.3f} M packets/s incl fill')
    (D/'fpga.json').write_text(json.dumps(dict(inputs=sha(D/'ready.json'),results=stats),indent=2))
    package(D/'fpga.zip',[D/'fpga.json',SELECT,D/'ready.json',*d.glob('*.rpt')])
def main():
    mode=sys.argv[1].lower()
    if mode=='prepare':
        D.mkdir(parents=True,exist_ok=True)
        (D/'ready.json').unlink(missing_ok=True)
        subprocess.run([sys.executable,'path/prepare.py',*sys.argv[2:]],check=True)
        (D/'ready.json').write_text(json.dumps(dict(fixture=fixture_digest()),indent=2))
        with zipfile.ZipFile(D/'sender.zip','w',zipfile.ZIP_DEFLATED) as z:
            z.write('path/net/client.py','client.py')
            z.write(D/'sets.txt','sets.txt')
            for name in datasets():
                for ext in ('.in','.out'): z.write(D/(name+ext),name+ext)
        print('Ready',datasets(),'Ethernet tester',D/'sender.zip')
        return
    check()
    if mode=='build':build()
    elif mode=='ethernet':build(True)
    elif mode=='serve':
        target=sys.argv[2]
        require(target in ('cpu','clang','gpu'),'Specify cpu, clang or gpu')
        exe=D/(target+('.exe' if os.name=='nt' else ''))
        require(exe.exists(),'Build and test with quote.cmd '+target+' first')
        runlog=(D/(target+'.txt')).read_text(encoding='utf8')
        require(sha(D/'ready.json') in runlog and 'Binary '+sha(exe) in runlog and
                ('PASS CUDA path' if target=='gpu' else 'PASS CPU path') in runlog,
                'Run quote.cmd '+target+' on these inputs first')
        subprocess.run([str(exe)]+([] if target=='gpu' else ['2' if os.name=='nt' else '-1'])+['loop' if '--loop' in sys.argv else 'net'],check=True)
    elif mode=='board':board(sys.argv[2] if len(sys.argv)>2 else 'COM3')
    elif mode in ['cpu','clang','gpu']:software(mode,int(sys.argv[2]) if len(sys.argv)>2 else 2)
    elif mode=='collect':
        key=sha(D/'ready.json')
        logs=[D/(k+'.txt') for k in ('cpu','clang','gpu')]
        good=[p for p in logs if p.exists() and 'Fixture '+key in p.read_text(encoding='utf8') and 'PASS '+('CUDA' if p.stem=='gpu' else 'CPU')+' path' in p.read_text(encoding='utf8')]
        require(logs[0] in good and logs[2] in good,'Run CPU and GPU on current inputs first')
        require((D/'fpga.json').is_file() and (D/'fpga.zip').is_file() and json.loads((D/'fpga.json').read_text())['inputs']==key,'Run board on same inputs')
        require(SELECT.is_file() and json.loads(SELECT.read_text())['sources']==sources(),
                'Stale FPGA image. Rebuild, program and run board.')
        with zipfile.ZipFile(D/'fpga.zip') as z:
            for item in [D/'fpga.json',SELECT,D/'ready.json']:
                require(z.read(item.name)==item.read_bytes(),'Stale FPGA evidence. Rerun board.')
        package(D/'results.zip',[*good,D/'ready.json',D/'fpga.zip'])
    else:raise ValueError('Use prepare, cpu, clang, gpu, build, board or collect')
if __name__=='__main__':
    try:main()
    except Exception as e:sys.exit('FAIL '+str(e))
