"""Save current Vivado diagnostics even when timing prevents bitstream creation."""
from pathlib import Path
import sys
import time
import zipfile

out = Path("build/ten125")
marker = out / 'started.txt'
if sys.argv[1] == 'start':
    marker.write_text(str(time.time_ns()))
elif marker.exists():
    start = int(marker.read_text())
    with zipfile.ZipFile(out/'diagnostics.zip', 'w', zipfile.ZIP_DEFLATED) as bundle:
        for f in [Path('vivado.log'), *out.glob('*.rpt')]:
            if f.is_file() and f.stat().st_mtime_ns >= start:
                bundle.write(f, f.name)
    print('Diagnostics saved to', (out/'diagnostics.zip').resolve())
