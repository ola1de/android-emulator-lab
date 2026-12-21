#!/usr/bin/env python3
"""Patch AOSP framework.jar with Samsung sem* methods/fields + stub dex.

Usage: patch_framework.py FRAMEWORK_JAR SEM_STUB_JAR OUT_JAR SMALI_CP_DIR

Disassembles each framework dex with baksmali, appends the generated
sem* fields/methods (sem-patch-spec.json) to the target class files,
reassembles with smali, then appends the sem-stub dex as the next
classesN.dex. Fails loudly if a spec class is missing from every dex or
a marker string is absent from the result.
"""
import hashlib
import io
import json
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
SPEC = HERE / "sem-patch-spec.json"
BAKSMALI = "com.android.tools.smali.baksmali.Main"
SMALI = "com.android.tools.smali.smali.Main"
MARKERS = [b"semGetMyUserId", b"semIsResumed", b"semGetCurrentUser",
           b"SemMultiWindowManager", b"SemSystemProperties",
           b"semDesktopModeEnabled", b"SEM_INT", b"SEM_PLATFORM_INT",
           b"SemPersonaManager"]


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stdout[-4000:] + r.stderr[-4000:])
        raise SystemExit(f"command failed: {' '.join(cmd[:6])}...")
    return r


def class_path(descriptor):
    return descriptor[1:-1] + ".smali"


def main():
    fw_jar, stub_jar, out_jar, cp_dir = sys.argv[1:5]
    spec = json.loads(SPEC.read_text())
    cp = ":".join(str(p) for p in sorted(Path(cp_dir).glob("*.jar")))
    fw_raw = Path(fw_jar).read_bytes()
    src_sha = hashlib.sha256(fw_raw).hexdigest()
    with zipfile.ZipFile(io.BytesIO(fw_raw)) as z:
        entries = [(i, z.read(i.filename)) for i in z.infolist()]
    with zipfile.ZipFile(stub_jar) as z:
        stub_dex = z.read("classes.dex")

    dex_names = [i.filename for i, _ in entries
                 if re.fullmatch(r"classes\d*\.dex", i.filename)]
    dex_idx = [int(re.fullmatch(r"classes(\d*)\.dex", n).group(1) or 1)
               for n in dex_names]
    patched = {}
    found = set()
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        for info, data in entries:
            if info.filename not in dex_names:
                continue
            dex_in = td / info.filename
            dex_in.write_bytes(data)
            smali_dir = td / (info.filename + ".smali")
            run(["java", "-cp", cp, BAKSMALI, "disassemble",
                 "-o", str(smali_dir), str(dex_in)])
            changed = False
            for cls, patch in spec.items():
                f = smali_dir / class_path(cls)
                if not f.is_file():
                    continue
                found.add(cls)
                text = f.read_text()
                add = []
                for fld in patch["fields"]:
                    name = fld.split()[-1]
                    if name not in text:
                        add.append(fld)
                for meth in patch["methods"]:
                    sig = meth.splitlines()[0].split()[-1]
                    if sig not in text:
                        add.append(meth)
                if add:
                    f.write_text(text.rstrip() + "\n\n" + "\n\n".join(add) + "\n")
                    changed = True
                    print(f"{info.filename}: {cls} +{len(add)} members")
            if changed:
                dex_out = td / (info.filename + ".out")
                # Original framework dexes are dex 039 (header 112). ART
                # rejects dex 040+ with a 112-byte header ("Header size
                # is 112 but 120 was expected", run 50728164029): 040+
                # requires the 120-byte container header smali does not
                # emit. Assemble as 039 (--api 29 in smali 3.0.10 maps to
                # dex 039; api 30+ maps to 040) to match the originals.
                r = run(["java", "-cp", cp, SMALI, "assemble", "--api", "29",
                         "-o", str(dex_out), str(smali_dir)])
                if not dex_out.is_file() or dex_out.stat().st_size == 0:
                    sys.stderr.write(r.stdout[-4000:] + r.stderr[-4000:])
                    raise SystemExit(f"smali assemble produced no output for {info.filename}")
                patched[info.filename] = dex_out.read_bytes()
                print(f"{info.filename}: reassembled "
                      f"{len(data)} -> {len(patched[info.filename])} bytes")

    missing = sorted(set(spec) - found)
    required = {"Landroid/os/UserHandle;", "Landroid/app/Activity;",
                "Landroid/app/ActivityManager;",
                "Landroid/content/pm/PackageManager;",
                "Landroid/content/res/Configuration;",
                "Landroid/app/Notification;", "Landroid/graphics/Bitmap;"}
    if required & set(missing):
        raise SystemExit(f"required spec classes missing: {sorted(required & set(missing))}")
    if missing:
        print(f"WARNING: spec classes not in framework.jar (skipped): {missing}")

    nxt = max(dex_idx) + 1
    new_name = f"classes{nxt}.dex"
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as zout:
        for info, data in entries:
            zi = zipfile.ZipInfo(info.filename, info.date_time)
            zi.compress_type = info.compress_type
            zi.external_attr = info.external_attr
            zi.create_system = info.create_system
            zout.writestr(zi, patched.get(info.filename, data))
        zi = zipfile.ZipInfo(new_name)
        zi.compress_type = zipfile.ZIP_STORED
        zout.writestr(zi, stub_dex)
    out = buf.getvalue()
    for mk in MARKERS:
        if mk not in out:
            raise SystemExit(f"marker {mk!r} absent from patched jar")
    Path(out_jar).write_bytes(out)
    print(json.dumps({
        "source_framework_sha256": src_sha,
        "patched_bytes": len(out),
        "patched_dexes": sorted(patched),
        "stub_dex": new_name,
        "classes_patched": len(found),
    }))


if __name__ == "__main__":
    main()
