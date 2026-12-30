"""Inspect a saved routed checkpoint without rebuilding or reprogramming."""
from datetime import datetime
from pathlib import Path
import hashlib, json, re, subprocess, zipfile

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build/twelve150"

def main():
    cp = BUILD / 'routed.dcp'
    if not cp.is_file():
        raise SystemExit(f'Missing {cp}. This command requires the routed checkpoint.')
    out = ROOT / 'build/profile' / datetime.now().strftime('%Y%m%d-%H%M%S-%f')
    out.mkdir(parents=True)
    args = ['cmd.exe','/d','/c','call','vivado.bat','-mode','batch','-nojournal','-nolog',
            '-source','board/profile.tcl','-tclargs',cp.relative_to(ROOT).as_posix(),
            out.relative_to(ROOT).as_posix()]
    subprocess.run(args,cwd=ROOT,check=True)
    metadata = {'scope':'Vectorless whole-design estimate, no measured switching activity or board power.',
                'identity':'Adjacent files provide provenance only. No programmed-image readback.'}
    for f in (cp, BUILD/'lutbook.bit', ROOT/'generated/integer.json'):
        if f.is_file():
            metadata[f.name] = hashlib.sha256(f.read_bytes()).hexdigest()
    files=['predictor.txt','predictor_min.rpt','predictor_max.rpt','power_estimate.rpt','design.rpt','route.rpt']
    if any(not (out/f).is_file() or not (out/f).stat().st_size for f in files):
        raise SystemExit(f'Incomplete Vivado reports in {out}')
    with zipfile.ZipFile(out/'results.zip','x',zipfile.ZIP_DEFLATED) as z:
        z.writestr('metadata.json',json.dumps(metadata,indent=2))
        for f in files:
            data=(out/f).read_bytes()
            z.writestr(f,re.sub(rb'(?m)^\| Host +:[^\r\n]+',b'| Host         : [redacted]',data))
    print('Saved',out/'results.zip')
if __name__=='__main__':
    main()
