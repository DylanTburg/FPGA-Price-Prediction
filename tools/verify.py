"""No external dependencies. Recheck the integer model, both fixtures and host framing."""
from board import ROOT,fixture,verify,MODES
import struct,json,hashlib,zlib
G=ROOT/'generated'
def check(ok,why):
    if not ok:raise ValueError(why)
class Fake:
    def __init__(self,payload,expected,lat,mhz,lanes,corrupt=False):
        self.payload=payload
        self.tag=f'{lanes:X}'.encode('ascii')
        groups=(4096+lanes-1)//lanes
        crc=zlib.crc32(payload)^int(corrupt)
        self.stream=struct.pack('<4sIIIII',b'LBR'+self.tag,crc,4096,lat,lat+groups-1,mhz)+b''.join(expected)
    def write(self,x):
        check(x==b'LBK'+self.tag+self.payload,'bad packet')
        return len(x)
    def flush(self): pass
    def read(self,n):
        part,self.stream=self.stream[:n],self.stream[n:]
        return part
def main():
    import compact
    compact.main()
    compact.main(True)
    compact.main(twelve=True)
    from check_tables import audit
    audit()
    raw=(G/'integer.json').read_bytes()
    m=json.loads(raw)
    check(hashlib.sha256(raw).hexdigest()==json.loads((G/'quality.json').read_text())['model_sha256'],'stale fixtures')
    for name in ('replay','stress'):
        data,expected=fixture(name)
        for i,row in enumerate(struct.iter_unpack('<16h',data)):
            scores=[0,0,0]
            for splits,leaves in zip(m['splits'],m['leaves']):
                ix=0
                for col,b in splits[::-1]:ix=(ix<<1)+int(row[col]>b)
                a=leaves[ix]
                for j in range(3):scores[j]+=a[j]
            winner=scores.index(max(scores))
            packed=(winner<<54)|sum((v&262143)<<(18*k) for k,v in enumerate(scores))
            check(packed.to_bytes(7,'little')==expected[i],f'{name} mismatch at row {i}')
        print('Offline integer and emulated serial checks only')
        for _,lat,mhz,lanes in MODES.values():
            stats=verify(Fake(data,expected,lat,mhz,lanes),name,lat,mhz,lanes)
            check(stats['stream_mps_nominal']==4096*mhz/((4096+lanes-1)//lanes),'Rate calculation')
        for what in ['crc','legacy','clock','latency','length','end','swapped']:
            fake=Fake(data,expected,5,150,12,what=='crc')
            damaged=bytearray(fake.stream)
            if what=='legacy':damaged[:4]=b'LBR1'
            if what=='clock':damaged[20]=100
            if what=='latency':damaged[12]=9
            if what=='length':damaged=damaged[:-1]
            if what=='end':damaged[16]^=1
            if what=='swapped':
                j=next(i for i,x in enumerate(expected) if x!=expected[0])
                k=24+7*j
                damaged[24:31],damaged[k:k+7]=damaged[k:k+7],damaged[24:31]
            fake.stream=bytes(damaged)
            try:verify(fake,name,5,150,12)
            except ValueError:pass
            else:raise ValueError(f'{what} corruption was accepted')
    print('PASS offline reference, all lane modes and rejection tests. No physical board involved.')
if __name__=='__main__':main()
