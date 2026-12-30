"""Recompute every CUDA summary and check it against the saved Windows run."""
from collections import defaultdict
from pathlib import Path
from statistics import median
import csv
import hashlib
import math
import re
import tempfile
import gpu

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / 'evidence' / 'gpu'
KERNELS = ('thread64', 'thread32', 'warp64')


def require(ok, message):
    if not ok:
        raise ValueError(message)


def check():
    log = (DATA / 'run.txt').read_text(encoding='utf-8')
    require('PASS CUDA benchmark. Prepared replay inputs, all results checked.' in log, 'No CUDA PASS')
    require('GPU 0 NVIDIA GeForce RTX 3070 capability 8.6' in log, 'Device mismatch')
    for k in KERNELS:
        for name in ('replay', 'stress'):
            require(f'PASS {name} {k} 4096 rows + two tail tests' in log, f'Missing {name} {k}')
    hashes = dict(re.findall(r'^(\S+) SHA256 ([0-9a-f]{64})$', log, re.M))
    for name in ('cuda/benchmark.cu', 'tools/gpu.py', 'generated/integer.json',
                 'generated/replay.mem', 'generated/stress.mem'):
        require(gpu.sha(ROOT / name) == hashes[name], f'{name} differs from measured input')
    # Rebuild outside the user's benchmark directory. Windows wrote CRLF.
    with tempfile.TemporaryDirectory() as tmp:
        old = gpu.OUT
        try:
            gpu.OUT = Path(tmp)
            gpu.generate()
            header = (gpu.OUT / 'model.cuh').read_text().replace('\n', '\r\n').encode()
        finally:
            gpu.OUT = old
    require(hashlib.sha256(header).hexdigest() == hashes['build/gpu/model.cuh'], 'CUDA header')
    groups = defaultdict(list)
    with (DATA / 'samples.csv').open(newline='') as f:
        for row in csv.DictReader(f):
            mode, kernel, n = row['mode'], row['kernel'], int(row['batch'])
            us = float(row['us_per_batch'])
            require(math.isfinite(us) and us > 0, 'Invalid elapsed time')
            require(math.isclose(n/us, float(row['million_per_sec']), rel_tol=2e-10), 'Rate mismatch')
            reps = 1 if mode == 'roundtrip' else min(256, max(2, 2097152//n))
            require(int(row['launches']) == reps, 'Launch count')
            values = groups[mode, n, kernel]
            require(int(row['sample']) == len(values)+1, 'Sample order')
            values.append(us)
    winners = {}
    for mode, batches in [('resident', (1, 32, 256, 4096, 65536, 1048576)),
                          ('roundtrip', (1, 4096, 65536, 1048576))]:
        for n in batches:
            rates = {}
            for kernel in KERNELS:
                v = sorted(groups.pop((mode, n, kernel)))
                count = 5 if mode == 'resident' else (501 if n == 1 else 21)
                require(len(v) == count, 'Trial count')
                us = median(v)
                reps = 1 if mode == 'roundtrip' else min(256, max(2, 2097152//n))
                line = (f'{mode} {kernel} batch {n} trials {count} launches/trial {reps} '
                        f'median_us/batch {us:.4f} median_M/s {n/us:.4f} '
                        f'range_M/s {n/v[-1]:.4f}..{n/v[0]:.4f}')
                if count == 501:
                    line += f' p99_us {v[math.ceil(.99*count)-1]:.4f}'
                require(line in log.splitlines(), 'Summary mismatch for ' + line)
                rates[kernel] = n/us
            k = max(rates, key=rates.get)
            winners[mode, n] = rates[k]
            print(f'{mode:10s} {n:7d} {k:8s} {rates[k]:10.4f} M/s {n/rates[k]:10.4f} us/batch')
    require(not groups, 'Unexpected sample group')
    print('PASS all 1782 GPU samples, 30 summaries, recorded checks and six SHA-256 hashes')
    return winners


if __name__ == '__main__':
    check()
