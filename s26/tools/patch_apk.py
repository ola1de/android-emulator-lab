#!/usr/bin/env python3
"""Strip android:sharedUserId from a binary AndroidManifest.xml, repackage,
zipalign and re-sign with the AOSP testkey. Used for Samsung system apps
(SecSettings etc.) whose stock shared user collides with platform certs.

Usage: patch_apk.py <in.apk> <out.apk>
"""
import struct, zipfile, sys, os, subprocess, shutil

def _find_root():
    d = os.path.dirname(os.path.abspath(__file__))
    for _ in range(4):
        if os.path.exists(os.path.join(d, 'keys', 'testkey.pk8')):
            return d
        d = os.path.dirname(d)
    return os.path.dirname(os.path.abspath(__file__))

LAPTOP = _find_root()
KEY = os.environ.get('PATCH_KEY', os.path.join(LAPTOP, 'keys', 'testkey.pk8'))
CERT = os.environ.get('PATCH_CERT', os.path.join(LAPTOP, 'keys', 'testkey.x509.pem'))
ZIPALIGN = os.environ.get('PATCH_ZIPALIGN', os.path.join(LAPTOP, 'tools', 'android-37.0', 'zipalign'))
APKSIGNER = os.environ.get('PATCH_APKSIGNER', os.path.join(LAPTOP, 'tools', 'android-37.0', 'apksigner'))
JRE = os.path.join(LAPTOP, 'build', 'scratch', 'dexwork', 'jre')

def axml_strings(data):
    out = []
    ctype, hsize, size = struct.unpack_from('<HHI', data, 8)
    assert ctype == 0x0001, 'first chunk not string pool'
    scount, stylecount, flags, sstart, styles = struct.unpack_from('<IIIII', data, 16)
    utf8 = bool(flags & 0x100)
    offs = [struct.unpack_from('<I', data, 36 + i * 4)[0] for i in range(scount)]
    base = 8 + sstart
    for o in offs:
        p = base + o
        if utf8:
            def rd(p):
                b = data[p]
                return (((b & 0x7f) << 8) | data[p + 1], p + 2) if b & 0x80 else (b, p + 1)
            _, p = rd(p); ln, p = rd(p)
            out.append(data[p:p + ln].decode('utf-8', 'replace'))
        else:
            ln = struct.unpack_from('<H', data, p)[0]; p += 2
            if ln & 0x8000:
                ln = ((ln & 0x7fff) << 16) | struct.unpack_from('<H', data, p)[0]; p += 2
            out.append(data[p:p + ln * 2].decode('utf-16-le', 'replace'))
    return out

def strip_shared_user(data):
    strs = axml_strings(data)
    if 'sharedUserId' not in strs:
        return data, False
    su_idx = strs.index('sharedUserId')
    man_idx = strs.index('manifest') if 'manifest' in strs else -1
    off = 8
    while off + 8 <= len(data):
        ctype, hsize, csize = struct.unpack_from('<HHI', data, off)
        if csize <= 0:
            break
        if ctype == 0x0102:  # start element
            name = struct.unpack_from('<I', data, off + 20)[0]
            if name == man_idx:
                attrstart, attrsize, attrcount = struct.unpack_from('<HHH', data, off + 24)
                ididx, classidx, styleidx = struct.unpack_from('<HHH', data, off + 30)
                aoff = off + 16 + attrstart
                for i in range(attrcount):
                    aname = struct.unpack_from('<I', data, aoff + i * attrsize + 4)[0]
                    if aname == su_idx:
                        cut = aoff + i * attrsize
                        data = data[:cut] + data[cut + attrsize:]
                        # patch counts (1-based special indices shift if after cut)
                        pos1 = i + 1
                        if ididx > pos1: ididx -= 1
                        if classidx > pos1: classidx -= 1
                        if styleidx > pos1: styleidx -= 1
                        data = data[:off + 24] + struct.pack('<HHH', attrstart, attrsize, attrcount - 1) + struct.pack('<HHH', ididx, classidx, styleidx) + data[off + 36:]
                        data = data[:off + 4] + struct.pack('<I', csize - attrsize) + data[off + 8:]
                        total = struct.unpack_from('<I', data, 4)[0]
                        data = data[:4] + struct.pack('<I', total - attrsize) + data[8:]
                        return data, True
                return data, False
        off += csize
    return data, False

def _attr_str_value(data, strs, aoff, attrsize, i):
    ns, name, raw, tsize, res0, dtype, val = struct.unpack_from('<IIiHBBI', data, aoff + i * attrsize)
    if raw != -1:
        return strs[raw]
    if dtype == 0x03:
        return strs[val]
    return None

def strip_service_permission(data, suffix):
    # Remove android:permission from components whose android:name ends
    # with suffix (e.g. MDEService: Settings binds it and the signature
    # permission denies the testkey-signed Settings — run52).
    changed = False
    while True:
        strs = axml_strings(data)
        if 'permission' not in strs or 'name' not in strs:
            return data, changed
        perm_idx = strs.index('permission')
        name_idx = strs.index('name')
        off = 8
        cut_done = False
        while off + 8 <= len(data):
            ctype, hsize, csize = struct.unpack_from('<HHI', data, off)
            if csize <= 0:
                break
            if ctype == 0x0102:
                attrstart, attrsize, attrcount = struct.unpack_from('<HHH', data, off + 24)
                aoff = off + 16 + attrstart
                comp_name = None
                perm_i = -1
                for i in range(attrcount):
                    aname = struct.unpack_from('<I', data, aoff + i * attrsize + 4)[0]
                    if aname == name_idx:
                        comp_name = _attr_str_value(data, strs, aoff, attrsize, i)
                    if aname == perm_idx:
                        perm_i = i
                if comp_name and comp_name.endswith(suffix) and perm_i >= 0:
                    ididx, classidx, styleidx = struct.unpack_from('<HHH', data, off + 30)
                    cut = aoff + perm_i * attrsize
                    data = data[:cut] + data[cut + attrsize:]
                    pos1 = perm_i + 1
                    if ididx > pos1: ididx -= 1
                    if classidx > pos1: classidx -= 1
                    if styleidx > pos1: styleidx -= 1
                    data = data[:off + 24] + struct.pack('<HHH', attrstart, attrsize, attrcount - 1) + struct.pack('<HHH', ididx, classidx, styleidx) + data[off + 36:]
                    data = data[:off + 4] + struct.pack('<I', csize - attrsize) + data[off + 8:]
                    total = struct.unpack_from('<I', data, 4)[0]
                    data = data[:4] + struct.pack('<I', total - attrsize) + data[8:]
                    changed = True
                    cut_done = True
                    break
            off += csize
        if not cut_done:
            return data, changed

def _enc_len8(n):
    return bytes([n]) if n < 128 else bytes([((n >> 8) & 0x7f) | 0x80, n & 0xff])

def rebuild_pool(strings, utf8):
    offsets = []
    blob = b''
    for s in strings:
        offsets.append(len(blob))
        if utf8:
            b = s.encode('utf-8')
            blob += _enc_len8(len(s)) + _enc_len8(len(b)) + b + b'\x00'
        else:
            b = s.encode('utf-16-le')
            n = len(s)
            blob += (struct.pack('<H', n) if n < 0x8000 else struct.pack('<HH', 0x8000 | (n >> 16), n & 0xffff)) + b + b'\x00\x00'
    header_size = 28
    strings_start = header_size + 4 * len(strings)
    flags = 0x100 if utf8 else 0
    size = strings_start + len(blob)
    size = (size + 3) & ~3
    chunk = struct.pack('<HHI', 0x0001, header_size, size)
    chunk += struct.pack('<IIIII', len(strings), 0, flags, strings_start, 0)
    for o in offsets:
        chunk += struct.pack('<I', o)
    chunk += blob
    chunk += b'\x00' * (size - len(chunk))
    return chunk

def add_permissions(data, perms):
    # Append permission strings to the pool, then clone an existing
    # <uses-permission> element per added permission (or build one).
    ctype, hsize, psize = struct.unpack_from('<HHI', data, 8)
    assert ctype == 0x0001
    scount, stylecount, flags, sstart, styles = struct.unpack_from('<IIIII', data, 16)
    assert stylecount == 0, 'styled string pool unsupported'
    utf8 = bool(flags & 0x100)
    strs = axml_strings(data)
    added = []
    for p in perms:
        if p not in strs:
            strs.append(p); added.append(p)
    for need in ('uses-permission', 'name', 'http://schemas.android.com/apk/res/android'):
        if need not in strs:
            strs.append(need)
    if added or True:
        pool = rebuild_pool(strs, utf8)
        data = data[:8] + pool + data[8 + psize:]
        total = struct.unpack_from('<I', data, 4)[0]
        data = data[:4] + struct.pack('<I', total - psize + len(pool)) + data[8:]
    up_idx = strs.index('uses-permission')
    name_idx = strs.index('name')
    ns_idx = strs.index('http://schemas.android.com/apk/res/android')
    # find template uses-permission element (start..end) or manifest start
    off = 8; template = None; insert_at = None
    while off + 8 <= len(data):
        t, hs, cs = struct.unpack_from('<HHI', data, off)
        if cs <= 0: break
        if t == 0x0102:
            ename = struct.unpack_from('<I', data, off + 20)[0]
            if ename == up_idx and template is None:
                end = off + cs
                t2, hs2, cs2 = struct.unpack_from('<HHI', data, end)
                if t2 == 0x0103:
                    template = data[off:end + cs2]
                    insert_at = end + cs2
            if ename == strs.index('manifest') and insert_at is None:
                insert_at = off + cs
        off += cs
    for p in perms:
        pidx = strs.index(p)
        # skip if already requested
        if template is not None:
            clone = bytearray(template)
            astart, asize, acount = struct.unpack_from('<HHH', clone, 24)
            for i in range(acount):
                aoff = 16 + astart + i * asize
                if struct.unpack_from('<I', clone, aoff + 4)[0] == name_idx:
                    struct.pack_into('<I', clone, aoff + 8, pidx)
                    struct.pack_into('<I', clone, aoff + 16, pidx)
            elem = bytes(clone)
        else:
            attr = struct.pack('<IIIHBBI', ns_idx, name_idx, pidx, 8, 0, 0x03, pidx)
            start = struct.pack('<HHI', 0x0102, 36, 36 + len(attr)) + struct.pack('<II', 0, 0xFFFFFFFF) + struct.pack('<IIHHHHHH', 0xFFFFFFFF, up_idx, 20, 20, 1, 0, 0, 0) + attr
            end = struct.pack('<HHI', 0x0103, 24, 24) + struct.pack('<II', 0, 0xFFFFFFFF) + struct.pack('<II', 0xFFFFFFFF, up_idx)
            elem = start + end
        data = data[:insert_at] + elem + data[insert_at:]
        total = struct.unpack_from('<I', data, 4)[0]
        data = data[:4] + struct.pack('<I', total + len(elem)) + data[8:]
        insert_at += len(elem)
        print('added uses-permission:', p)
    return data

def main():
    src, dst = sys.argv[1], sys.argv[2]
    add_perms = []
    if '--add-perms' in sys.argv:
        add_perms = sys.argv[sys.argv.index('--add-perms') + 1].split(',')
    strip_svc = None
    if '--strip-service-permission' in sys.argv:
        strip_svc = sys.argv[sys.argv.index('--strip-service-permission') + 1]
    zin = zipfile.ZipFile(src)
    manifest = zin.read('AndroidManifest.xml')
    new_manifest, stripped = strip_shared_user(manifest)
    print('sharedUserId stripped:', stripped)
    if strip_svc:
        new_manifest, svc_changed = strip_service_permission(new_manifest, strip_svc)
        print('service permission stripped:', svc_changed)
    if add_perms:
        new_manifest = add_permissions(new_manifest, add_perms)
    tmp_unsigned = dst + '.unsigned'
    with zipfile.ZipFile(tmp_unsigned, 'w') as zout:
        for item in zin.infolist():
            if item.filename.startswith('META-INF/') and (
                item.filename.endswith(('.SF', '.RSA', '.DSA', '.EC')) or item.filename == 'META-INF/MANIFEST.MF'):
                continue
            data = new_manifest if item.filename == 'AndroidManifest.xml' else zin.read(item.filename)
            zi = zipfile.ZipInfo(item.filename, date_time=item.date_time)
            zi.compress_type = item.compress_type
            zi.external_attr = item.external_attr
            zout.writestr(zi, data)
    tmp_aligned = dst + '.aligned'
    subprocess.run([ZIPALIGN, '-f', '-p', '4', tmp_unsigned, tmp_aligned], check=True)
    env = dict(os.environ)
    if os.path.isdir(JRE):
        env['JAVA_HOME'] = JRE
        env['PATH'] = os.path.join(JRE, 'bin') + ':' + env['PATH']
    subprocess.run([APKSIGNER, 'sign', '--key', KEY, '--cert', CERT,
                    '--out', dst, tmp_aligned], check=True, env=env)
    subprocess.run([APKSIGNER, 'verify', dst], check=True, env=env)
    os.remove(tmp_unsigned); os.remove(tmp_aligned)
    print('patched ->', dst)

if __name__ == '__main__':
    main()
