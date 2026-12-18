#!/usr/bin/env python3
"""Minimal LP (dynamic partitions) super image builder, liblp-compatible.
Layout replicated from stock emulator super: geometry@4096, backup geometry@8192,
primary metadata slots@12288 (x2), backup metadata slots after, first extent sector 2048.
Usage: lpmake.py OUT.img name=file.img [name=file.img ...]
"""
import struct, hashlib, sys, os

SECTOR=512; META_MAX=65536; SLOTS=2; LBS=4096; FIRST_SECTOR=2048; ALIGN_SECTORS=2048

def sha(b): return hashlib.sha256(b).digest()

def geometry():
    g=struct.pack('<2I32s3I',0x616C4467,52,b'\x00'*32,META_MAX,SLOTS,LBS)
    g=g[:8]+sha(g)+g[40:]
    return g

def metadata(parts, device_size):
    # parts: list of (name, size_bytes_aligned, first_sector)
    ptab=b''; etab=b''
    for i,(name,size,first) in enumerate(parts):
        ptab+=struct.pack('<36s4I',name.encode().ljust(36,b'\x00')[:36],1,i,1,1)
        etab+=struct.pack('<QIQI',size//SECTOR,0,first,0)
    gtab=struct.pack('<36sIQ',b'default'.ljust(36,b'\x00'),0,0)
    gtab+=struct.pack('<36sIQ',b'emulator_dynamic_partitions'.ljust(36,b'\x00'),0,device_size)
    btab=struct.pack('<QIIQ36sI',FIRST_SECTOR,1048576,0,device_size,b'super'.ljust(36,b'\x00'),0)
    tables=ptab+etab+gtab+btab
    descs=b''
    off=0
    for blob,es in ((ptab,52),(etab,24),(gtab,48),(btab,64)):
        descs+=struct.pack('<3I',off,len(blob)//es,es); off+=len(blob)
    hdr=struct.pack('<I2hI32sI32s',0x414C5030,10,0,128,b'\x00'*32,len(tables),sha(tables))+descs
    assert len(hdr)==128
    hdr=hdr[:12]+sha(hdr)+hdr[44:]
    return hdr+tables

def main():
    out=sys.argv[1]; specs=[]
    for a in sys.argv[2:]:
        name,path=a.split('=',1); specs.append((name,path,os.path.getsize(path)))
    parts=[]; sector=FIRST_SECTOR
    for name,path,size in specs:
        aligned=((size+ALIGN_SECTORS*SECTOR-1)//(ALIGN_SECTORS*SECTOR))*(ALIGN_SECTORS*SECTOR)
        parts.append((name,aligned,sector)); sector+=aligned//SECTOR
    device_size=sector*SECTOR
    device_size=((device_size+1048576-1)//1048576)*1048576
    meta=metadata(parts,device_size)
    assert len(meta)<=META_MAX
    geo=geometry()
    with open(out,'wb') as f:
        f.truncate(device_size)
        f.seek(4096); f.write(geo)
        f.seek(8192); f.write(geo)
        for i in range(SLOTS*2):
            f.seek(12288+i*META_MAX); f.write(meta)
        for (name,aligned,first),(n2,path,size) in zip(parts,specs):
            f.seek(first*SECTOR)
            with open(path,'rb') as src:
                while True:
                    chunk=src.read(8*1024*1024)
                    if not chunk: break
                    f.write(chunk)
    print(f"super built: {device_size} bytes, parts={[(n,s) for n,s,_ in parts]}")

if __name__=='__main__': main()
