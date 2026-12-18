#!/usr/bin/env python3
"""Convert Android sparse image to raw; exits 1 if input is not sparse."""
import struct, sys
src, dst = sys.argv[1], sys.argv[2]
d = open(src, 'rb').read(28)
magic, major, minor, fhsz, chsz, blk, total_blks, total_chunks, crc = struct.unpack('<I4H4I', d)
if magic != 0xED26FF3A:
    sys.exit(1)
with open(src, 'rb') as f, open(dst, 'wb') as out:
    f.seek(fhsz)
    for _ in range(total_chunks):
        ctype, _res, cblks, tsz = struct.unpack('<2H2I', f.read(12))
        data_sz = tsz - chsz
        if ctype == 0xCAC1:  # RAW
            out.write(f.read(data_sz))
        elif ctype == 0xCAC2:  # FILL
            fill = f.read(4)
            if fill == b'\x00\x00\x00\x00': out.seek(cblks * blk, 1)
            else: out.write(fill * (cblks * blk // 4))
        elif ctype == 0xCAC3:  # DONT_CARE
            out.seek(cblks * blk, 1)
        elif ctype == 0xCAC4:  # CRC32
            f.read(data_sz)
        else:
            sys.exit(f"unknown chunk {ctype:x}")
    out.truncate(total_blks * blk)
print("sparse converted")
