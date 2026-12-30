"""Export the six historical window summaries without overwriting evidence."""
from pathlib import Path
import csv
import re
import sys

E = Path(__file__).resolve().parents[1] / 'evidence'


def rows():
    logs = {m:(E/f'{m}-quote.txt').read_text(encoding='utf-8') for m in ('cpu','clang','gpu')}
    yield ['window','msvc_avx2_mps','msvc_avx2_ns','msvc_avx2_p99_ns','clang_indexed32_mps',
           'clang_indexed32_ns','clang_indexed32_p99_ns','gpu_one_resident_us','gpu_one_host_us',
           'gpu_batch_resident_us','gpu_batch_resident_mps','gpu_batch_host_us']
    for day in (9,10):
        for i in range(3):
            k=f'd{day}_{i}'
            line=[k]
            for compiler,kernel in [('cpu','AVX2'),('clang','Indexed32')]:
                pattern=fr'^PASS {k} {kernel} 4096 packets \| median stream M/s ([.\d]+) \| raw single median/p99 ns ([.\d]+) / ([.\d]+)'
                line.extend(re.search(pattern,logs[compiler],re.M).groups())
            for n in (1,4096):
                pattern=fr'^{k} n={n} resident median ([.\d]+) us ([.\d]+) M/s, pinned roundtrip median ([.\d]+) us'
                us,rate,host=re.search(pattern,logs['gpu'],re.M).groups()
                line.extend([us,host] if n==1 else [us,rate,host])
            yield line


if __name__=='__main__':
    csv.writer(sys.stdout,lineterminator='\n').writerows(rows())
