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

def main():
    src, dst = sys.argv[1], sys.argv[2]
    zin = zipfile.ZipFile(src)
    manifest = zin.read('AndroidManifest.xml')
    new_manifest, stripped = strip_shared_user(manifest)
    print('sharedUserId stripped:', stripped)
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
