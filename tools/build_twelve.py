"""Run a fresh Vivado process per target and select only a checked bitstream."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
SELECT = ROOT/'build'/'twelve.json'


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def record(mhz):
    if mhz not in (150, 125):
        raise ValueError("Unexpected twelve-lane clock")
    mode = f'twelve{mhz}'
    folder = ROOT/'build'/mode
    bit = folder/'lutbook.bit'
    expected = f'LUTBOOK 12 lanes {mode} {mhz} MHz timing checked'
    if (folder/'pass.txt').read_text().strip() != expected or bit.stat().st_size < 10000:
        raise ValueError(f'No checked image in {folder}')
    return dict(mode=mode, mhz=mhz, image=digest(bit),
                model=digest(ROOT/'generated'/'integer.json'))


def selection():
    if not SELECT.is_file():
        raise ValueError('No twelve-lane build selected. Run build.cmd twelve.')
    saved = json.loads(SELECT.read_text())
    if saved != record(saved['mhz']):
        raise ValueError('Build or model changed since timing check. Rebuild before running.')
    print('Selected', saved['mode'], 'from', SELECT)
    return saved['mode']


def attempt(mhz):
    mode = f'twelve{mhz}'
    folder = ROOT/'build'/mode
    folder.mkdir(parents=True, exist_ok=True)
    failure = folder/'timing_failed.txt'
    for item in [failure, folder/'pass.txt', folder/'diagnostics.zip',
                 folder/'vivado.log', folder/'vivado.jou', *folder.glob('*.rpt')]:
        item.unlink(missing_ok=True)
    print(f'Building 12 lanes at {mhz} MHz', flush=True)
    rel = f'build/{mode}/vivado'
    status = subprocess.run(['cmd.exe', '/d', '/c', 'call', 'vivado.bat', '-mode',
                             'batch', '-log', rel+'.log', '-journal', rel+'.jou',
                             '-source', 'board/build.tcl', '-tclargs', mode], cwd=ROOT)
    if status.returncode == 0 and (folder/'pass.txt').is_file() and not failure.exists():
        chosen = record(mhz)
        SELECT.write_text(json.dumps(chosen, indent=2))
        print(f'PASS 12 lanes, {mhz} MHz, timing checked. Program this file in Hardware Manager:')
        print(folder/'lutbook.bit')
        print('Then run  run.cmd COM3 twelve')
        return True
    bundle = folder/'diagnostics.zip'
    with zipfile.ZipFile(bundle, 'w', zipfile.ZIP_DEFLATED) as z:
        for f in [folder/'vivado.log', failure, *sorted(folder.glob('*.rpt'))]:
            if f.is_file():
                z.write(f, f.name)
    print('Saved', bundle, flush=True)
    if mhz == 150 and failure.is_file():
        print('150 MHz timing failed. Retrying at 125 MHz.', flush=True)
        return False
    raise RuntimeError(f'No new checked image. Inspect {bundle}')


def main(mode):
    if mode not in ('twelve', 'twelve125'):
        raise ValueError('Use build.cmd twelve or build.cmd twelve125')
    os.chdir(ROOT)
    SELECT.parent.mkdir(exist_ok=True)
    SELECT.unlink(missing_ok=True)
    subprocess.run([sys.executable, 'tools/compact.py', '--twelve'], check=True)
    if mode == 'twelve125' or not attempt(150):
        attempt(125)


if __name__ == '__main__':
    try:
        main(sys.argv[1].lower())
    except Exception as exc:
        raise SystemExit(f'FAIL {exc}')
