#!/usr/bin/env python3
"""Flip hiddenapi modifiers to whitelist in a jar via baksmali/smali.

Samsung apps run in the app domain on the emulator, so framework members
marked blacklist/greylist-max-* fail linking (run49: DeviceStateManager
<init> killed One UI Home). dexlib2 rewrites a valid hiddenapi section on
assembly; byte-level flag rewriting corrupted the section header (run50).

Usage: unhide_jar.py <jar> <java> <smali3_dir>
Rewrites the jar in place (via temp file).
"""
import os, re, shutil, subprocess, sys, tempfile, zipfile

JARS = ['smali-baksmali-3.0.9.jar', 'smali-3.0.9.jar', 'smali-dexlib2-3.0.9.jar',
        'smali-util-3.0.9.jar', 'guava.jar', 'jcommander.jar', 'antlr3.jar',
        'antlr4.jar', 'failureaccess.jar', 'jsr305.jar']
TOK = re.compile(r'\b(blacklist|greylist-max-\w+|greylist)\b')

def main():
    jar, java, smali3 = sys.argv[1], sys.argv[2], sys.argv[3]
    cp = ':'.join(os.path.join(smali3, j) for j in JARS)
    bak = [java, '-cp', cp, 'com.android.tools.smali.baksmali.Main']
    sma = [java, '-cp', cp, 'com.android.tools.smali.smali.Main']
    work = tempfile.mkdtemp(prefix='unhide-')
    try:
        zin = zipfile.ZipFile(jar)
        dexes = [n for n in zin.namelist() if n.endswith('.dex')]
        new_dex = {}
        for dn in dexes:
            dpath = os.path.join(work, dn.replace('/', '_'))
            open(dpath, 'wb').write(zin.read(dn))
            tree = os.path.join(work, 'tree')
            shutil.rmtree(tree, ignore_errors=True)
            r = subprocess.run(bak + ['d', dpath, '-o', tree], capture_output=True, text=True)
            if r.returncode != 0:
                print('BAKSMALI FAIL', jar, dn, r.stderr[-500:]); return 1
            flips = 0
            for root, _, files in os.walk(tree):
                for fn in files:
                    if not fn.endswith('.smali'): continue
                    p = os.path.join(root, fn)
                    lines = open(p).read().split('\n')
                    changed = False
                    for i, l in enumerate(lines):
                        if l.startswith(('.field', '.method')):
                            nl = TOK.sub('whitelist', l)
                            if 'whitelist' not in nl:
                                # Explicit whitelist forces dexlib2 to write a
                                # real hiddenapi offset+flags for the class;
                                # offset-0 classes read as blocked in ART
                                # (run49: SemGeofence). Token goes before the
                                # member name (smali grammar position).
                                toks = nl.split(' ')
                                if nl.startswith('.field'):
                                    j = next((k for k, t in enumerate(toks) if ':' in t), len(toks) - 1)
                                else:
                                    j = len(toks) - 1
                                toks.insert(j, 'whitelist')
                                nl = ' '.join(toks)
                            if nl != l: lines[i] = nl; changed = True; flips += 1
                        elif l.startswith('.class'):
                            nl = TOK.sub('whitelist', l)
                            if nl != l: lines[i] = nl; changed = True; flips += 1
                    if changed: open(p, 'w').write('\n'.join(lines))
            out = os.path.join(work, 'out.dex')
            r = subprocess.run(sma + ['a', tree, '-o', out, '--api', '34'], capture_output=True, text=True)
            if r.returncode != 0:
                print('SMALI FAIL', jar, dn, r.stderr[-500:]); return 1
            new_dex[dn] = open(out, 'rb').read()
            print(f'{jar} {dn}: {flips} hiddenapi tokens -> whitelist')
        tmp = jar + '.unhidden'
        with zipfile.ZipFile(tmp, 'w', zipfile.ZIP_DEFLATED) as zo:
            for item in zin.infolist():
                zo.writestr(item, new_dex.get(item.filename, zin.read(item.filename)))
        zin.close()
        os.replace(tmp, jar)
        return 0
    finally:
        shutil.rmtree(work, ignore_errors=True)

if __name__ == '__main__':
    sys.exit(main())
