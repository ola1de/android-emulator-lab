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
           b"SemPersonaManager", b"SemClipboardManager",
           b"SemEventDelegationManager", b"semclipboard",
           b"semeventdelegator", b"SEM_ALL", b"SEM_OWNER",
           b"semAddAudioTag", b"desktopmode", b"SemDesktopModeManager",
           b"SemWindowManager", b"SemEnterpriseDeviceManager", b"TYPE_TOUCH",
           b"getRealDisplay"]


def run(cmd):
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        sys.stderr.write(r.stdout[-4000:] + r.stderr[-4000:])
        raise SystemExit(f"command failed: {' '.join(cmd[:6])}...")
    return r


def class_path(descriptor):
    return descriptor[1:-1] + ".smali"


# Samsung system services apps fetch via getSystemService(name) with
# a Kotlin non-null cast (const-string evidence in bundle APKs:
# "semclipboard" HoneyBoard/ClipboardEdge/Calendar/Contacts/Gallery,
# "persona" ClipboardEdge/HoneyBoard/Calendar/ContactsProvider/
# Gallery/MyFiles/SpriteWallpaper/TaskEdge/TouchWizHome,
# "semeventdelegator" TouchWizHome/GameTools/MyFiles). The services
# do not exist in WayDroid-ATV, so getSystemService returns null and
# the cast crashes the app (HoneyBoardService.onCreate, run
# 50770752961). ContextImpl.getSystemService is prepended with
# checks returning the sem-stub singletons for these names/classes;
# every other name falls through to the original body unchanged.
SEM_SERVICES = [
    ("semclipboard",
     "Lcom/samsung/android/content/clipboard/SemClipboardManager;"),
    ("persona",
     "Lcom/samsung/android/knox/SemPersonaManager;"),
    ("semeventdelegator",
     "Lcom/samsung/android/sepunion/SemEventDelegationManager;"),
    # Gallery getSystemService("desktopmode") cast (run 50954093477).
    ("desktopmode",
     "Lcom/samsung/android/desktopmode/SemDesktopModeManager;"),
]


def _prepend_checks(text, method_sig, checks):
    """Insert checks (list of smali lines using register v{reg} and
    p1) at the top of the named method. Returns (new_text, True) or
    (text, False) when the method is not found."""
    lines = text.splitlines()
    start = None
    for i, ln in enumerate(lines):
        if ln.startswith(".method ") and method_sig in ln:
            start = i
            break
    if start is None:
        return text, False
    # Find .locals/.registers within the method header. Baksmali
    # emits .registers (total incl. params) for framework methods;
    # either form gets +1 with the new slot as scratch register.
    # With .registers N and P params (incl. this), params occupy
    # v{N-P}..v{N-1}; bumping to N+1 makes v{N-P} the new scratch
    # local (p-registers are symbolic, original v0..v{N-P-1} locals
    # are undisturbed).
    locals_i = None
    reg = None
    proto = method_sig[method_sig.index("("):method_sig.index(")") + 1]
    nparams = proto.count(";") + proto.count("[")  # rough; refined below
    # Count params properly: walk the proto type list.
    nparams = 0
    j = 1
    while j < len(proto) - 1:
        while proto[j] == "[":
            j += 1
        if proto[j] == "L":
            j = proto.index(";", j) + 1
        else:
            j += 1
        nparams += 1
    if " static " not in lines[start] and not lines[start].startswith(".method static"):
        nparams += 1  # this
    for i in range(start + 1, min(start + 40, len(lines))):
        m = re.match(r"\s*\.locals\s+(\d+)", lines[i])
        if m:
            locals_i = i
            nlocals = int(m.group(1))
            reg = nlocals
            lines[locals_i] = re.sub(r"\.locals\s+\d+",
                                     f".locals {nlocals + 1}", lines[locals_i])
            break
        m = re.match(r"\s*\.registers\s+(\d+)", lines[i])
        if m:
            locals_i = i
            nregs = int(m.group(1))
            reg = nregs - nparams
            lines[locals_i] = re.sub(r"\.registers\s+\d+",
                                     f".registers {nregs + 1}", lines[locals_i])
            break
        if lines[i].startswith(".end method"):
            break
    if locals_i is None:
        return text, False
    # Insertion point: after .locals and any header directive blocks
    # (.annotation ... .end annotation, .param ... .end param).
    ins = locals_i + 1
    while ins < len(lines):
        s = lines[ins].strip()
        if s.startswith(".annotation") or s.startswith(".param"):
            end = ".end annotation" if s.startswith(".annotation") else ".end param"
            while ins < len(lines) and not lines[ins].strip().startswith(end):
                ins += 1
            ins += 1
            continue
        break
    code = [ln.replace("{reg}", str(reg)) for ln in checks]
    lines[ins:ins] = code
    return "\n".join(lines) + "\n", True


def patch_context_impl(smali_dir):
    """Prepend Samsung-service checks to the getSystemService entry
    points: ContextImpl.getSystemService(String) (the String form
    apps use with "semclipboard"/"persona"/"semeventdelegator") and
    Context.getSystemService(Class) (ContextImpl inherits it; it
    resolves via SystemServiceRegistry's name map, which has no
    Samsung entries, so the Class form needs its own checks).
    Returns True when both were patched."""
    str_checks = []
    for idx, (name, cls) in enumerate(SEM_SERVICES):
        nxt = f":sem_svc_{idx + 1}" if idx + 1 < len(SEM_SERVICES) else ":sem_svc_orig"
        str_checks += [
            f'    const-string v{{reg}}, "{name}"',
            "    invoke-virtual {v{reg}, p1}, Ljava/lang/String;->equals(Ljava/lang/Object;)Z",
            "    move-result v{reg}",
            f"    if-eqz v{{reg}}, {nxt}",
            f"    invoke-static {{}}, {cls}->getInstance(){cls}",
            "    move-result-object v{reg}",
            "    return-object v{reg}",
            f"    {nxt}",
        ]
    cls_checks = []
    for idx, (name, cls) in enumerate(SEM_SERVICES):
        nxt = f":sem_cls_{idx + 1}" if idx + 1 < len(SEM_SERVICES) else ":sem_cls_orig"
        cls_checks += [
            f"    const-class v{{reg}}, {cls}",
            f"    if-ne v{{reg}}, p1, {nxt}",
            f"    invoke-static {{}}, {cls}->getInstance(){cls}",
            "    move-result-object v{reg}",
            "    return-object v{reg}",
            f"    {nxt}",
        ]
    seen = {}
    for descriptor, sig, checks in (
        ("Landroid/app/ContextImpl;",
         "getSystemService(Ljava/lang/String;)Ljava/lang/Object;",
         str_checks),
        ("Landroid/content/Context;",
         "getSystemService(Ljava/lang/Class;)Ljava/lang/Object;",
         cls_checks),
    ):
        f = smali_dir / class_path(descriptor)
        if not f.is_file():
            continue
        text, ok = _prepend_checks(f.read_text(), sig, checks)
        seen[descriptor] = ok
        if ok:
            f.write_text(text)
            print(f"service checks prepended: {descriptor} {sig}")
        else:
            print(f"service checks NOT applied: {descriptor} {sig}")
    # Both classes live in the same dex (classes.dex); success means
    # both were present here and both patched.
    return len(seen) == 2 and all(seen.values())


def patch_userhandle_sem_all(smali_dir):
    """Assign UserHandle.SEM_ALL = UserHandle.ALL in <clinit>.

    The field declaration comes from sem-patch-spec.json
    (EXTRA_FIELDS in gen_patch.py). A static final object field
    appended without an initializer would stay null; HoneyBoard
    passes SEM_ALL to Context.sendBroadcastAsUser (run
    50819091221), so it must hold the real all-users handle. The
    assignment is inserted immediately after ALL is stored, while
    v0 still holds the new UserHandle(USER_ALL) instance.
    Returns True when the field is present and assigned.
    """
    f = smali_dir / class_path("Landroid/os/UserHandle;")
    if not f.is_file():
        return False
    text = f.read_text()
    field_ref = "Landroid/os/UserHandle;->SEM_ALL:Landroid/os/UserHandle;"
    if "SEM_ALL:Landroid/os/UserHandle;" not in text:
        print("UserHandle SEM_ALL field declaration absent")
        return False
    if f"sput-object v0, {field_ref}" in text:
        return True
    anchor = "    sput-object v0, Landroid/os/UserHandle;->ALL:Landroid/os/UserHandle;"
    if anchor not in text:
        print("UserHandle ALL <clinit> anchor not found")
        return False
    text = text.replace(
        anchor,
        anchor + "\n\n    sput-object v0, " + field_ref,
        1,
    )
    # SEM_OWNER = OWNER (MyFiles FATAL run 50954093477), assigned
    # right after OWNER is stored while v0 holds that instance.
    owner_ref = "Landroid/os/UserHandle;->SEM_OWNER:Landroid/os/UserHandle;"
    owner_anchor = "    sput-object v0, Landroid/os/UserHandle;->OWNER:Landroid/os/UserHandle;"
    if "SEM_OWNER:Landroid/os/UserHandle;" in text and \
            f"sput-object v0, {owner_ref}" not in text:
        if owner_anchor in text:
            text = text.replace(
                owner_anchor,
                owner_anchor + "\n\n    sput-object v0, " + owner_ref,
                1,
            )
            print("UserHandle SEM_OWNER assigned from OWNER in <clinit>")
        else:
            print("UserHandle OWNER <clinit> anchor not found")
            return False
    f.write_text(text)
    print("UserHandle SEM_ALL assigned from ALL in <clinit>")
    return True


def patch_context_impl_get_display(smali_dir):
    """ContextImpl.getDisplay() fallback to the default display.

    Launcher FATAL run 51210629334: EdgeWindowContextModule calls
    createWindowContext() on a non-visual (application) context;
    AOSP getDisplay() throws UnsupportedOperationException for such
    contexts, killing com.sec.android.app.launcher repeatedly.
    Samsung's framework evidently returns a display here. This is a
    single-display kiosk, so: return mDisplay when the context is
    visual (original semantics preserved), else the real default
    display (id 0) via DisplayManagerGlobal instead of throwing.
    Returns True when the method was replaced in this dex.
    """
    f = smali_dir / class_path("Landroid/app/ContextImpl;")
    if not f.is_file():
        return False
    text = f.read_text()
    lines = text.splitlines()
    start = end = None
    for i, ln in enumerate(lines):
        if ln.startswith(".method ") and ln.rstrip().endswith(
                "getDisplay()Landroid/view/Display;"):
            start = i
        elif start is not None and ln.strip() == ".end method":
            end = i
            break
    if start is None or end is None:
        print("ContextImpl getDisplay method not found")
        return False
    has_mdisplay = any(
        ln.strip().startswith(".field ")
        and ln.strip().endswith("mDisplay:Landroid/view/Display;")
        for ln in lines)
    body = [lines[start], "    .locals 2"]
    if has_mdisplay:
        body += [
            "    iget-object v0, p0, Landroid/app/ContextImpl;->mDisplay:Landroid/view/Display;",
            "    if-eqz v0, :sem_default_display",
            "    return-object v0",
            "    :sem_default_display",
        ]
    body += [
        "    invoke-static {}, Landroid/hardware/display/DisplayManagerGlobal;->getInstance()Landroid/hardware/display/DisplayManagerGlobal;",
        "    move-result-object v0",
        "    const/4 v1, 0x0",
        "    invoke-virtual {v0, v1}, Landroid/hardware/display/DisplayManagerGlobal;->getRealDisplay(I)Landroid/view/Display;",
        "    move-result-object v0",
        "    return-object v0",
        ".end method",
    ]
    lines[start:end + 1] = body
    f.write_text("\n".join(lines) + "\n")
    print(f"ContextImpl getDisplay replaced (mDisplay field present={has_mdisplay})")
    return True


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
    context_patched = False
    get_display_patched = False
    userhandle_sem_all_patched = False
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
                # Exact definition-line dedup ONLY. Substring dedup
                # silently dropped DeviceStateManager.<init>()V in
                # iter10/11: "<init>()V" already occurs in that class
                # as the Object.<init>()V super-call, so the ctor
                # patch never landed (no member line, launcher FATAL
                # runs 51077208488/51110221352).
                defined = {}
                for ln in text.splitlines():
                    s = ln.strip()
                    if s.startswith(".method ") or s.startswith(".field "):
                        defined[s.split()[-1]] = s
                add, skipped = [], []
                for fld in patch["fields"]:
                    name = fld.split()[-1]
                    (skipped if name in defined else add).append(fld if name in defined else fld)
                    if name in defined:
                        skipped[-1] = name
                for meth in patch["methods"]:
                    sig = meth.splitlines()[0].split()[-1]
                    if sig in defined:
                        skipped.append(sig)
                    else:
                        add.append(meth)
                # Already-defined but non-public spec members: promote
                # to public. DeviceStateManager.<init>()V EXISTS in
                # AOSP (non-public; hiddenapi-blocked for apps ->
                # NoSuchMethodError in launcher, 51110221352), so
                # adding a duplicate would fail smali; widening the
                # existing definition is the actual patch.
                promoted = []
                for sig in list(skipped):
                    defn = defined.get(sig, "")
                    if any(t == "blacklist" or t.startswith("greylist")
                           for t in defn.split()):
                        # Hiddenapi blacklist/greylist* is the real
                        # block (DeviceStateManager blacklist;
                        # Context.getIApplicationThread greylist-max-o,
                        # bundle 51873640993).
                        newdef = " ".join(
                            "whitelist" if (t == "blacklist" or
                                            t.startswith("greylist")) else t
                            for t in defn.split())
                        text = text.replace(defn, newdef, 1)
                        promoted.append(f"{defn} -> {newdef}")
                        skipped.remove(sig)
                    elif defn.startswith(".method ") and " abstract " in f" {defn} ":
                        # Iter38 lab 51855039828: Context.
                        # getIApplicationThread exists abstract/public,
                        # dedup skipped it, launcher still FATAL.
                        # Make concrete with default-return body.
                        newdef = defn.replace(" abstract ", " ")
                        if " public " not in f" {newdef} ":
                            parts = [x for x in newdef.split()
                                     if x not in ("private", "protected")]
                            parts.insert(1, "public")
                            newdef = " ".join(parts)
                        ret = sig.rsplit(")", 1)[-1]
                        if ret == "V":
                            body = "    .locals 0\n    return-void\n"
                        elif ret.startswith("L") or ret.startswith("["):
                            body = ("    .locals 1\n    const/4 v0, 0x0\n"
                                    "    return-object v0\n")
                        else:
                            body = ("    .locals 1\n    const/4 v0, 0x0\n"
                                    "    return v0\n")
                        text = text.replace(defn + "\n", newdef + "\n" + body, 1)
                        promoted.append(f"{defn} -> {newdef} (concrete)")
                        skipped.remove(sig)
                    elif defn.startswith(".method ") and " public " not in f" {defn} ":
                        parts = defn.split()
                        parts = [x for x in parts if x not in ("private", "protected")]
                        parts.insert(1, "public")
                        newdef = " ".join(parts)
                        text = text.replace(defn, newdef, 1)
                        promoted.append(f"{defn} -> {newdef}")
                        skipped.remove(sig)
                if skipped:
                    print(f"{info.filename}: {cls} SKIPPED-DEFS "
                          f"{[(x, defined.get(x)) for x in skipped]}")
                if promoted:
                    f.write_text(text)
                    changed = True
                    print(f"{info.filename}: {cls} promoted {promoted}")
                if cls == "Landroid/hardware/devicestate/DeviceStateManager;":
                    print(f"{info.filename}: {cls} add={[m.splitlines()[0] for m in add]} skipped={skipped} promoted={promoted}")
                    ok = any("<init>()V" in m.splitlines()[0] for m in add) or \
                        any("<init>()V" in x and "whitelist" in x for x in promoted) or \
                        "whitelist" in defined.get("<init>()V", "")
                    if not ok:
                        raise SystemExit("DeviceStateManager <init>()V patch did not land")
                if add:
                    f.write_text(text.rstrip() + "\n\n" + "\n\n".join(add) + "\n")
                    changed = True
                    print(f"{info.filename}: {cls} +{len(add)} members"
                          + (f" (already-defined: {skipped})" if skipped else ""))
            if patch_context_impl(smali_dir):
                changed = True
                context_patched = True
                print(f"{info.filename}: ContextImpl getSystemService Samsung-service checks prepended")
            if patch_context_impl_get_display(smali_dir):
                changed = True
                get_display_patched = True
                print(f"{info.filename}: ContextImpl getDisplay default-display fallback applied")
            if patch_userhandle_sem_all(smali_dir):
                changed = True
                userhandle_sem_all_patched = True
                print(f"{info.filename}: UserHandle SEM_ALL <clinit> assignment applied")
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

    if not context_patched:
        raise SystemExit("ContextImpl getSystemService patch not applied "
                         "(class or methods not found in framework.jar)")
    if not get_display_patched:
        raise SystemExit("ContextImpl getDisplay patch not applied "
                         "(method not found in framework.jar)")
    if not userhandle_sem_all_patched:
        raise SystemExit("UserHandle SEM_ALL patch not applied "
                         "(field or <clinit> ALL anchor not found)")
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
