# cb3100 Lab Plan — Dell Chromebook 3100 S26 Build

Lab-test engineering for the S26-on-Chromebook build (user: Omotoso Omotayo
Olawande). This VM has no `/dev/kvm`, no Docker, no QEMU, so all boot testing
runs on GitHub Actions public runners (KVM available) in the public repo
`ola1de/android-emulator-lab`, driven through the `custom.github` PAT
Contents/Actions API. The PC S26 builder shares that repo under `s26/` +
`s26-laptop-test`; this lab owns `cb3100/` + `cb3100-lab` only and never
overwrites their files (enforced in `gh_lab_cb3100.py`).

Files in this directory:

| File | Repo path | Role |
|---|---|---|
| `cb3100-lab.yml` | `.github/workflows/cb3100-lab.yml` | GitHub Actions workflow (pushed LAST) |
| `lab-test.sh` | `cb3100/lab/lab-test.sh` | In-runner test driver (QEMU boot, shots, per-app verdicts) |
| `gh_lab_cb3100.py` | `cb3100/lab/gh_lab_cb3100.py` | Local driver: push / dispatch / runs / artifacts / logs |
| `LAB-PLAN.md` | `cb3100/lab/LAB-PLAN.md` | This plan |

## What the lab proves vs what it cannot

### The lab CAN prove (QEMU/KVM evidence)

1. **The image boots under UEFI** — GRUB/boot frames via QEMU monitor
   screendump, kernel + boot markers on the serial log.
2. **The Linux kiosk comes up** — non-blank Wayland session frame at
   1366×768, `CB3100_READY` serial marker and/or ssh reachability, Linux
   inventory (kernel, session processes, binder nodes, GL renderer).
3. **Waydroid starts and Android boots** — `sys.boot_completed=1`, Waydroid
   home screenshot (adb screencap, QEMU screendump fallback), Android
   identity dump (build, SDK, fingerprint).
4. **Per-Samsung-app verdicts** — for each app: installed (and by which
   method), launched, first-screen screenshot, crash lines from logcat,
   classified verdict (see taxonomy below).
5. **ARM-translation health on x86_64** — native bridge
   (`ro.dalvik.vm.native.bridge`), abilist, and whether crashes carry
   translation/native-lib evidence. This is the single biggest risk for
   arm64-only Samsung APKs, and the lab isolates it per app.
6. **Renderer path actually used** — `ro.hardware.egl` + SurfaceFlinger GLES
   line, so llvmpipe/swiftshader fallbacks are visible, never assumed.

### The lab CANNOT prove (only the user's live-USB test on the real Fleex proves)

- **Audio** — SOF/DA7219/MAX98357A codec behaviour, speakers, mic, jack.
  QEMU has no Fleex audio topology; the separate SOF driver work is the
  reference, not this lab.
- **Wi-Fi / Bluetooth** — QEMU user-net + virtio-net says nothing about the
  Chromebook's radio, firmware blobs, or rfkill behaviour.
- **Sleep / suspend / resume, lid events, brightness keys, battery/ACPI.**
- **Touchpad, touchscreen, keyboard matrix, function keys** — QEMU input is
  synthetic; real Elan touchpad behaviour needs the device.
- **Real GPU performance** — Gemini Lake UHD 600 with real drivers vs QEMU
  virtio-gpu + llvmpipe are different worlds. The lab proves correctness of
  the software path, not frame rates.
- **Boot from the internal eMMC / MrChromebox firmware quirks** — OVMF
  approximates UEFI boot; the hare-splash firmware on the device is ground
  truth.
- **Thermals, throttling, 16 GB storage wear, long-run stability.**

Rule: a green lab run means "ready for the user's live-USB test", never
"done". The user's screen on the real Chromebook is the verdict, exactly as
with his phone checks on other projects.

## Android base (coordinator-verified, 19 Dec 2026)

- **WayDroid-ATV REGULAR builds**, not official Waydroid A13.
- Primary: **A16-QPR2 `lineage-23.2-20260717` VANILLA x86_64** (1.10 GB),
  OTA `https://waydroid-atv.github.io/ota/a16-qpr2/system` +
  `/vendor`; needs **Waydroid ≥ 1.6.3**.
- Secondary candidate: their **A15 regular build (SDK 35)**.
- The workflow takes `waydroid_ota_system`, `waydroid_ota_vendor`, and
  `system_type` (VANILLA|GAPPS) as inputs, so A15↔A16 swaps need no
  workflow edit. `verdicts.json` always records which base was tested.
- **All S26 APKs are arm64-native-only.** WayDroid-ATV's 20260302 notes warn
  ARM support on x86 builds is poor (A14 was better). Expect translation
  failures; the taxonomy below separates them from ordinary crashes.
- Install path: try `waydroid app install` over ssh first (20260717 claims
  the integration is fixed with Waydroid ≥ 1.6.3; an older ATV build had it
  broken), fall back to `adb install`. The method that worked is recorded
  per app — that itself is a finding about the base.

## QEMU hardware profile (mirrors the device)

| Parameter | Value | Why |
|---|---|---|
| Machine | `q35,accel=kvm` | Modern PCIe topology; KVM on GH runners |
| CPU | `host` (fallback `qemu64`) | Fastest; guest is x86_64 either way |
| RAM | 4096 MB | Device has 4 GB — memory pressure must match reality |
| vCPUs | 4 | Gemini Lake Celeron N4020 is 2C/2T; 4 vCPUs keeps lab snappy without hiding RAM limits (note the difference when judging smoothness) |
| Display | 1366×768 guest mode | Device panel resolution; kiosk + Waydroid must fit it |
| GPU | `virtio-gpu-pci` (non-GL), fallback `std` | Closest headless-safe path to a real virtio-gpu stack; screendump works with `-display none` via pixman. `virtio-gpu-gl`/virgl needs an EGL host context headless runners don't reliably provide, so the guest renders via llvmpipe/swiftshader — recorded, not assumed |
| Firmware | OVMF pflash (BIOS fallback) | Mirrors the MrChromebox UEFI Full ROM boot on the device |
| Net | user-mode, hostfwd 2222→22, 5555→5555 | ssh + adb into the guest without tap/bridge privileges |
| Disk | qcow2 overlay over the source image | Source image never mutated; reruns start clean |
| Serial | `console=ttyS0` → `serial.log` | Kernel + `CB3100_READY` marker evidence |
| Monitor | unix socket | `screendump` for Linux-side frames |

Screenshot split: **QEMU screendump** for Linux-side frames (GRUB, kiosk),
**`adb exec-out screencap`** for Android-side frames (Waydroid home, app
first-screens), each falling back to the other when one path is down.

## Harness flow

```
dispatch (mode=smoke|full)
  → KVM on, disk freed, qemu+tools installed
  → image obtained:
      smoke: stock Debian live ISO (cached)
      full:  image_url → image_artifact → cb3100/base/build-image.sh
  → lab-test.sh:
      QEMU headless (monitor socket + serial log)
      00-grub-boot, 00b-boot-progress        (QEMU screendump)
      wait: CB3100_READY | ssh up | non-blank frame   (≤ ~8 min)
      01-linux-kiosk                          (QEMU screendump + variance)
      smoke ends → verdicts.json (smoke_pass)
      full:
        Linux inventory over ssh (waydroid status, binder, GL)
        Waydroid adb: direct 5555 → ssh IP → tunnel 5556   (≤ 10 min)
        Android identity (bridge, abilist, EGL, SurfaceFlinger)
        02-waydroid-home                      (adb screencap)
        per app: install (waydroid→adb) → launch → 8s → pid/logcat/shot
        90-final-home, full logcat dump
      verdicts.json (per-app verdicts + counts + provenance)
  → artifacts: cb3100-results-<mode>-<run_id>  (shots/ logs/ verdicts.json)
```

Timeouts: job ≤ 120 min, test step ≤ 100 min, per-app work bounded
(install ≤ 300 s, launch settle 8 s). Per-app failures never kill the run
(`set -uo pipefail`, no `set -e` around expected failures).

### Base-image contract (what `build/base/build-image.sh` must produce)

The base build is designed in parallel; the harness accepts any image that
meets this contract, via URL, artifact, or in-repo build:

1. UEFI-bootable disk image (qcow2/raw/img) or ISO; image left under
   `cb3100/base/out/` when built in-workflow.
2. GRUB kernel line includes `console=ttyS0,115200`.
3. Prints `CB3100_READY` to the serial console when the kiosk session is up
   (absence is tolerated — ssh/adb/frame fallbacks apply — but presence
   makes boot verdicts unambiguous).
4. sshd on guest port 22; lab-only account `lab` / `lab`, passwordless
   sudo. Lab-only: ephemeral QEMU guest on a public runner, never a real
   account.
5. Waydroid ≥ 1.6.3; container adb reachable via guest 5555 forward or
   discoverable from `waydroid status`.
6. Wayland kiosk autostarts Waydroid fullscreen at 1366×768; host kernel
   has binder (`/dev/binderfs` or `/dev/binder`) for Waydroid.
7. Build consumes `WAYDROID_OTA_SYSTEM`, `WAYDROID_OTA_VENDOR`,
   `SYSTEM_TYPE` env vars (the workflow passes the dispatch inputs).

## Verdict taxonomy

### Run-level (`verdicts.json` top level)

| Field | Meaning |
|---|---|
| `harness` | `qemu-started` / `smoke-complete` / `full-complete` / `full-waydroid-failed` / `fatal-*` |
| `boot_ok`, `boot_evidence` | Linux boot proven, and by what (serial marker / ssh / frame) |
| `smoke_pass` | Smoke mode only: QEMU booted Linux to a real frame |
| `waydroid_ok`, `adb_target` | Android reachable, and via which adb path |
| `native_bridge`, `abilist` | ARM-translation provenance for the tested base |
| `verdict_counts` | Per-verdict app tallies |

### Per-app

| Verdict | Meaning | Typical next step |
|---|---|---|
| `runs` | Installed/preinstalled, launched, process alive, no FATAL in window | Screenshot review; deeper interaction test later |
| `crash-native` | Died with translation/native-lib evidence (`UnsatisfiedLinkError`, `libhoudini`, `libndk`, dlopen/ELF errors) | Base/translation problem — try the other ATV build (A15 vs A16) or accept the app as unsupported on x86 |
| `crash-other` | FATAL EXCEPTION without native evidence (framework, permission, resource, missing Samsung service…) | Read the app logcat; may need framework jars/permissions from the S26 harvest |
| `install-fail` | APK present, install rejected (SDK/ABI/signature) | Check `INSTALL_FAILED_*` in the log; ABI fails confirm the arm64-only risk |
| `apk-missing` | No APK supplied and not preinstalled | Supply the APK (bundle URL or `cb3100/apks/`) — not a device finding |
| `no-launcher` | Installed, no LAUNCHER activity | Service/widget app; test via its real entry point or drop from the set |
| `launch-timeout` | Start issued, process never appeared, no crash lines | Slow first-run under llvmpipe, or silent death; check full logcat + shot |

### Failure taxonomy (harness level)

| Failure | Signature | Response |
|---|---|---|
| No image | `fatal-no-image` | Supply `image_url` / artifact / base build |
| QEMU won't start | `fatal-qemu-start`, qemu.log tail | Check GPU/CPU fallback chain in the log; KVM perms step |
| Black frames | screendump variance ≈ 0 | Display device or guest modeset issue; try `qemu_gpu=std` |
| Linux boots, no ssh/adb | `boot_ok=1`, `waydroid_ok=0` | Base-image contract gap (sshd/adb forward/marker) |
| Waydroid container down | `full-waydroid-failed` | Linux inventory: binder nodes, `waydroid status`, session logs |
| Android boots, all apps `crash-native` | bridge empty or libhoudini errors | Translation absent/broken in this base — swap OTA inputs |
| Mass `install-fail` (ABI) | `INSTALL_FAILED_NO_MATCHING_ABIS` | Confirms arm64-only set needs working translation |

## Screenshot inspection checklist (mandatory after every run)

The lab engineer (Muse) must **personally view** the returned screenshots —
a green job status is not evidence. After downloading artifacts:

1. Unzip `cb3100-results-*.zip`; open each PNG with `muse.read`
   (image inspection) — never judge from filenames or file sizes alone.
2. `00-grub-boot` — GRUB/UEFI frame present, correct boot entry, no error text.
3. `01-linux-kiosk` — kiosk session visible (not a bare TTY, not black),
   1366×768 framing sane, no desktop clutter leaking outside the kiosk.
4. `02-waydroid-home` — Android home/launcher rendered, S26 identity
   (wallpaper, icons) as expected, no setup wizard blocking.
5. Each `NN-<package>` — the app's real first screen (not a crash dialog,
   not a blank window, not the previous app). Cross-check against its
   verdict: a `runs` verdict with a crash-dialog screenshot is a harness
   bug — flag it, don't ship the verdict.
6. `90-final-home` — system still healthy after the app sweep.
7. Record what each shot actually shows in the run log below; note any
   shot that contradicts its verdict.

## How to run

```bash
cd ~/workspace/s26-port/chromebook-3100/build/lab

python3 gh_lab_cb3100.py test                 # repo access (read-only)
python3 gh_lab_cb3100.py push-harness         # scripts first, workflow LAST
python3 gh_lab_cb3100.py dispatch mode=smoke  # harness proof
python3 gh_lab_cb3100.py runs                 # find the run ID
python3 gh_lab_cb3100.py status <run_id>
python3 gh_lab_cb3100.py artifacts <run_id> ./runs/<run_id>
python3 gh_lab_cb3100.py logs <run_id> ./runs/<run_id>/job.log

# Full run once a base image exists:
python3 gh_lab_cb3100.py dispatch mode=full \
  image_url=<url> apk_bundle_url=<url> \
  waydroid_ota_system=https://waydroid-atv.github.io/ota/a16-qpr2/system \
  waydroid_ota_vendor=https://waydroid-atv.github.io/ota/a16-qpr2/vendor \
  system_type=VANILLA app_list=default
```

## Run log

| Date (WAT) | Run ID | Mode | Result | Evidence / notes |
|---|---|---|---|---|
| 2026-12-19 | — | repo check | access OK | `test`: repo 200, public, `main`; workflows: `emulator.yml`, `s26-laptop-test` (PC builder, untouched); `cb3100/` did not exist — namespace free. Recent runs all `s26-laptop-test` (latest seen: 50454224916 in_progress at check time). |
| _smoke run pending — filled after dispatch_ | | | | |

## Open items / blockers

- Base image build (`build/base/build-image.sh`) is being designed in
  parallel and does not exist yet — full mode is blocked on it (or on an
  `image_url`); smoke mode is unblocked.
- Samsung APK bundle: full-mode app verdicts need APKs via
  `apk_bundle_url` or `cb3100/apks/` in the repo. The PC builder's harvest
  produces the same APK set under `s26/assets/apks/` in workflow artifacts
  (`s26-core-apks`) — a bundle can be assembled from there without touching
  their paths.
- ARM translation on WayDroid-ATV x86 builds is the known-weak point;
  expect `crash-native` verdicts on the first full run. A15 vs A16 OTA swap
  is the first lever.
