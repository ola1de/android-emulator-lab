#!/usr/bin/env python3
"""Build emulator GPT disk: vbmeta (1MiB) + super. Copies GUIDs from stock disk.
Usage: mkgpt.py STOCK_DISK VBMETA_IMG SUPER_IMG OUT_DISK"""
import struct, zlib, sys, os

stock, vbmeta_path, super_path, out = sys.argv[1:5]
SECTOR=512
s=open(stock,'rb'); s.seek(SECTOR); hdr=s.read(SECTOR)
disk_guid=hdr[56:72]
part_lba,=struct.unpack_from('<Q',hdr,72); n,esz=struct.unpack_from('<II',hdr,80)
s.seek(part_lba*SECTOR); entries=s.read(n*esz)
stock_entries=[entries[i*esz:(i+1)*esz] for i in range(n) if entries[i*esz:i*esz+16]!=b'\x00'*16]
vb_size=os.path.getsize(vbmeta_path); super_size=os.path.getsize(super_path)
vb_first=2048; vb_sectors=(max(vb_size,1048576)+SECTOR-1)//SECTOR; vb_last=vb_first+vb_sectors-1
super_first=vb_last+1; super_sectors=(super_size+SECTOR-1)//SECTOR; super_last=super_first+super_sectors-1
last_usable=super_last
total_sectors=super_last+34
new_entries=[]
for e in stock_entries:
    e=bytearray(e); name=e[56:128].decode('utf-16le').strip('\x00')
    if name=='vbmeta': struct.pack_into('<QQ',e,32,vb_first,vb_last)
    elif name=='super': struct.pack_into('<QQ',e,32,super_first,super_last)
    new_entries.append(bytes(e))
entries_blob=b''.join(new_entries).ljust(n*esz,b'\x00')
entries_crc=zlib.crc32(entries_blob)&0xffffffff
def gpt_header(current_lba, backup_lba, entries_lba):
    h=struct.pack('<8sIIIIQQQQ16sQIII',b'EFI PART',0x00010000,92,0,0,current_lba,backup_lba,34,last_usable,disk_guid,entries_lba,n,esz,entries_crc)
    h=h.ljust(92,b'\x00'); crc=zlib.crc32(h)&0xffffffff
    h=h[:16]+struct.pack('<I',crc)+h[20:]
    return h.ljust(SECTOR,b'\x00')
with open(out,'wb') as f:
    f.truncate(total_sectors*SECTOR)
    # protective MBR
    mbr=bytearray(SECTOR); mbr[446]=0; mbr[447]=0; mbr[448]=2; mbr[449]=0; mbr[450]=0xEE; mbr[451]=0xFF; mbr[452]=0xFF; mbr[453]=0xFF
    struct.pack_into('<II',mbr,454,1,min(total_sectors-1,0xFFFFFFFF)); mbr[510]=0x55; mbr[511]=0xAA
    f.seek(0); f.write(mbr)
    f.seek(SECTOR); f.write(gpt_header(1,total_sectors-1,2))
    f.seek(2*SECTOR); f.write(entries_blob)
    f.seek((total_sectors-33)*SECTOR); f.write(entries_blob)
    f.seek((total_sectors-1)*SECTOR); f.write(gpt_header(total_sectors-1,1,total_sectors-33))
    f.seek(vb_first*SECTOR); f.write(open(vbmeta_path,'rb').read())
    f.seek(super_first*SECTOR)
    with open(super_path,'rb') as src:
        while True:
            c=src.read(8*1024*1024)
            if not c: break
            f.write(c)
print(f"gpt disk built: {total_sectors*SECTOR} bytes super@{super_first}..{super_last}")
