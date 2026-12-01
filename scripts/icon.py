import math, struct, zlib
from pathlib import Path
n=1024
rows=[]
for y in range(n):
    row=bytearray([0])
    for x in range(n):
        dx=(x-512)/512; dy=(y-512)/512
        r=math.hypot(dx,dy); a=math.atan2(dy,dx)
        base=(16+int(16*max(0,1-r)),20+int(17*max(0,1-r)),25+int(22*max(0,1-r)))
        ring=abs(r-0.57)<0.023 or abs(r-0.40)<0.012
        blade=0.17<r<0.40 and abs(math.sin(a*3+r*9))<0.12
        sparkle=abs(dx-0.43)+abs(dy+0.43)<0.10 and (abs(dx-0.43)<0.025 or abs(dy+0.43)<0.025)
        row.extend((223,190,123) if ring or blade or sparkle else base)
    rows.append(row)
def chunk(t,d):
    return struct.pack(">I",len(d))+t+d+struct.pack(">I",zlib.crc32(t+d)&0xffffffff)
p=Path("Assets.xcassets/AppIcon.appiconset/Icon.png")
p.write_bytes(b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">2I5B",n,n,8,2,0,0,0))+chunk(b"IDAT",zlib.compress(b"".join(rows),9))+chunk(b"IEND",b""))
