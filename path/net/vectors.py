"""Independent byte-level Ethernet, ARP, IPv4 and UDP test vectors."""
import struct,zlib
from pathlib import Path
def check(data):
    s=sum(struct.unpack('!%dH'%(len(data)//2),data))
    while s>65535:s=(s>>16)+(s&65535)
    return 65535-s
def wrap(b):
    b=b.ljust(60,b'\0')
    return b'\x55'*7+b'\xd5'+b+struct.pack('<I',zlib.crc32(b))
mac1=bytes.fromhex('020304050609')
mac2=bytes.fromhex('020000000002')
ip1=bytes([192,0,2,1])
ip2=bytes([192,0,2,2])
def arp(reply):
    dest,src,a,b=(mac1,mac2,ip2,ip1) if reply else (b'\xff'*6,mac1,ip1,ip2)
    return wrap(dest+src+bytes.fromhex('080600010800060400')+bytes([1+reply])+src+a+(dest if reply else b'\0'*6)+b)
def udp(body,reply=False,err=''):
    dst,src,a,b,s,d=(mac1,mac2,ip2,ip1,49001,51234) if reply else (mac2,mac1,ip1,ip2,51234,49001)
    n=len(body)+8
    head=struct.pack('!BBHHHBBH',69,0,n+20,0,0x4000,64,17,0)+a+b
    head=head[:10]+struct.pack('!H',check(head)^(err=='ip'))+head[12:]
    msg=struct.pack('!4H',s,d,n,0)+body
    if not reply:
        cs=check(a+b+struct.pack('!HH',17,n)+msg) or 65535
        msg=msg[:6]+struct.pack('!H',cs^(err=='udp'))+body
    frame=wrap(dst+src+b'\x08\x00'+head+msg)
    return frame[:-1]+bytes([frame[-1]^int(err=='fcs')])
def vectors():
    d=Path('build/path')
    inp=(d/'stress.in').read_bytes()
    out=(d/'stress.out').read_bytes()
    rows=[(arp(0),arp(1))]
    rows.extend((udp(inp[:32],err=error),b'') for error in ('fcs','ip','udp'))
    for _ in range(2):
        rows.append((udp(b'LBR0'+bytes(28)),udp(b'LBA0'+bytes(20),True)))
        for i in range(64):
            rows.append((udp(inp[32*i:32*i+32]),udp(out[24*i:24*i+24],True)))
    def word(b):return f'{len(b):02x}'+b[::-1].hex().zfill(172)
    (d/'network.mem').write_text(''.join(word(y)+word(x)+'\n' for x,y in rows))
if __name__=='__main__': vectors()
