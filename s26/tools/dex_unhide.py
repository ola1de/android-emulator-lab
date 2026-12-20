#!/usr/bin/env python3
"""Rewrite a dex/jar's hiddenapi flags to whitelist (0) for every member.

Samsung apps run in the app domain on the emulator, so stock/Samsung
framework members marked blacklist/greylist-max-* fail linking with
NoSuchMethodError (run49: DeviceStateManager.<init>()V killed One UI
Home). On real Samsung devices Samsung apps are platform-domain and
exempt. Setting every hiddenapi flag to whitelist mirrors that.

Usage: dex_unhide.py <in.jar|dex> <out.jar|dex>
"""
import hashlib, struct, sys, zipfile, zlib

def uleb(d, o):
    r = 0; s = 0
    while True:
        b = d[o]; o += 1; r |= (b & 0x7f) << s
        if not b & 0x80: return r, o
        s += 7

def unhide_dex(d):
    def u32(o): return struct.unpack_from('<I', d, o)[0]
    def u16(o): return struct.unpack_from('<H', d, o)[0]
    if d[:4] != b'dex\n':
        return d, 0
    map_off = u32(52)
    n = u32(map_off)
    sec_off = None
    for i in range(n):
        t = u16(map_off + 4 + i * 12)
        if t == 0xF000:  # hiddenapi_class_data
            sec_off = u32(map_off + 4 + i * 12 + 8)
    if sec_off is None:
        return d, 0
    csz, coff = u32(96), u32(100)
    total = 0
    for i in range(csz):
        cdata = u32(coff + i * 32 + 24)
        if not cdata: continue
        o = cdata
        counts = []
        for _ in range(4):
            v, o = uleb(d, o); counts.append(v)
        total += sum(counts)
    # Rewrite each flag uleb in place to 0 (whitelist), preserving byte
    # length with continuation padding so no section offsets shift.
    new = bytearray(d)
    o = sec_off
    for _ in range(total):
        start = o
        _, o = uleb(d, o)
        for k in range(start, o - 1):
            new[k] = 0x80
        new[o - 1] = 0x00
    sig = hashlib.sha1(bytes(new[32:])).digest()
    new[12:32] = sig
    struct.pack_into('<I', new, 8, zlib.adler32(bytes(new[12:])))
    return bytes(new), total

def main():
    src, dst = sys.argv[1], sys.argv[2]
    if src.endswith('.dex'):
        out, n = unhide_dex(open(src, 'rb').read())
        open(dst, 'wb').write(out)
        print(f'{src}: {n} flags -> whitelist')
        return
    zin = zipfile.ZipFile(src)
    total = 0
    with zipfile.ZipFile(dst, 'w', zipfile.ZIP_DEFLATED) as zo:
        for item in zin.infolist():
            data = zin.read(item.filename)
            if item.filename.endswith('.dex'):
                data, n = unhide_dex(data)
                total += n
            zo.writestr(item, data)
    print(f'{src}: {total} flags -> whitelist')

if __name__ == '__main__':
    main()
