"""Validate meaningful visual differences in Chromium screenshots without external dependencies."""
import struct
import sys
import zlib
from pathlib import Path

def pixels(path):
    raw = path.read_bytes()
    assert raw[:8] == b"\x89PNG\r\n\x1a\n", path
    i, chunks = 8, []
    while i < len(raw):
        n, kind = struct.unpack(">I4s", raw[i:i+8])
        data = raw[i+8:i+8+n]
        i += 12+n
        if kind == b"IHDR":
            w,h,depth,color,compression,filter_method,interlace=struct.unpack(">IIBBBBB",data)
            assert depth==8 and color in (2,6) and interlace==0, (path,depth,color,interlace)
            channels=3 if color==2 else 4
        elif kind==b"IDAT":
            chunks.append(data)
        elif kind==b"IEND":
            break
    stream=zlib.decompress(b"".join(chunks))
    stride=w*channels
    assert len(stream)==h*(stride+1)
    prev=bytearray(stride)
    out=bytearray()
    for y in range(h):
        off=y*(stride+1)
        mode=stream[off]
        row=bytearray(stream[off+1:off+stride+1])
        for j in range(stride):
            a=row[j-channels] if j>=channels else 0
            b=prev[j]
            c=prev[j-channels] if j>=channels else 0
            if mode==0: add=0
            elif mode==1: add=a
            elif mode==2: add=b
            elif mode==3: add=(a+b)//2
            elif mode==4:
                p=a+b-c
                pa,pb,pc=abs(p-a),abs(p-b),abs(p-c)
                add=a if pa<=pb and pa<=pc else b if pb<=pc else c
            else: raise ValueError(mode)
            row[j]=(row[j]+add)&255
        if channels==3: out.extend(row)
        else:
            for j in range(0,stride,4): out.extend(row[j:j+3])
        prev=row
    return w,h,out

root=Path(sys.argv[1])
for name in ("home-desktop","home-mobile","gus-macker-desktop"):
    w,h,before=pixels(root/f"before-{name}.png")
    w2,h2,after=pixels(root/f"after-{name}.png")
    assert (w,h)==(w2,h2),name
    difference=sum(abs(a-b) for a,b in zip(before,after))/len(before)
    print(f"{name}: mean absolute RGB difference {difference:.2f}",flush=True)
    assert difference>=8, f"Before and after too similar: {name}"
print("PASS: verified meaningful visual differences",flush=True)
