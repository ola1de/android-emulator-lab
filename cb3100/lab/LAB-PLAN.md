# cb3100 Lab Plan — S26 Universal USB (Dell Chromebook 3100)

Lab-test engineering for the S26 universal-USB build (user: Omotoso Omotayo
Olawande). This VM has no `/dev/kvm`, no Docker, no QEMU, so all boot testing
runs on GitHub Actions public runners (KVM available) in the public repo
`ola1de/android-emulator-lab`, driven through the `custom.github` PAT
Contents/Actions API. The PC S26 builder shares that repo under `s26/` +
`s26-laptop-test`; this lab owns `cb3100/` + `cb3100-lab` only and never
overwrites their files (enforced in `gh_lab_cb3100.py`).

Design inputs folded in (all 19 Dec 2026): WayDroid-ATV Android base
coordinator findings; Universal USB spec
(`S26-Universal-USB-Spec-19Dec2026.md`); user decisions — LUKS-encrypted
persistence, **two versions on one stick (S26 Private + S26 Open)**,
dual-OS coexistence (Windows stays internal).

| File | Repo path | Role |
|---|---|---|
| `cb3100-lab.yml` | `.github/workflows/cb3100-lab.yml` | Workflow: build-image job + lab job (pushed LAST) |
| `lab-test.sh` | `cb3100/lab/lab-test.sh` | In-runner driver: profile matrix, LUKS driving, verdicts |
| `gh_lab_cb3100.py` | `cb3100/lab/gh_lab_cb3100.py` | Local driver: push / dispatch / runs / artifacts / logs |
| `LAB-PLAN.md` | `cb3100/lab/LAB-PLAN.md` | This plan |

## The two-version stick (what the lab must prove)

One stick, shared read-only core squashfs, two persistence personas:

- **S26 Private** — LUKS2 persistence, inner ext4 label **`s26priv`**,
  passphrase at boot. GRUB entry 1 (`persistence-label=s26priv
  persistence-encryption=luks`).
- **S26 Open** — plain ext4 persistence, label **`s26open`**, no prompt.
  GRUB entry 0 (`persistence-label=s26open`).
- **exFAT shared** — unencrypted bridge, labelled not-private; the only
  intended cross-visibility between personas.
- No-persistence entry (4) boots fresh without unlocking Private.
  Safe-graphics entry (2) uses Open persistence in the lab matrix.
- Default capacity split Private 28 GB / Open 20 GB / Shared 8 GB is
  **pending user choice**; lab volumes are 6 G/6 G/1 G — isolation
  mechanics are proven at lab sizes, capacity is not.

`verdicts.json` carries a `two_version` section:
`private_unlock_ok`, `wrong_pass_no_fallback`, `open_no_prompt`,
`isolation_private_to_open`, `isolation_open_to_private`,
`shared_bridge_ok`, `nopersist_no_unlock`, `survives_reboot_private/open`,
`survives_profile_b_private/open`, `unlock_seconds`,
`label_selection_reliable` (+ per-boot label evidence). Isolation markers:
Linux home file + Android `/sdcard` and `/data/local/tmp` files + dummy
Wi-Fi connection, distinct tokens per persona.

**Persistence-label mechanism verdict:** every boot records
`/proc/cmdline` label param + mounted persistence source device + its
blkid label (`logs/label-evidence-<profile>.txt`). If live-boot selects
the wrong partition on any boot, `label_selection_reliable=0` with that
evidence attached — pivot candidates are separate system partitions or
full-install two roots. The harness never silently works around a
selection failure.

## Profile matrix (same stick moved between "PCs")

| Profile | Hardware | GRUB | Persistence | Proves |
|---|---|---|---|---|
| A | Fleex-class: Dell Chromebook 3100 DMI, 4 GB, 2 vCPU, virtio-gpu 1366×768 | 1 Private | s26priv LUKS | Unlock, live Waydroid, app sweep, coexistence, timings |
| OP | A hardware | 0 Open | s26open | No prompt, Private invisible + LUKS sealed, Open markers |
| B | Second-PC sim: HP DMI, 8 GB, 4 vCPU qemu64, std VGA 1920×1080, other MAC | 1 Private | s26priv | Private portability, pc-profile distinct |
| OPB | B hardware | 0 Open | s26open | Open portability |
| A2 | A hardware | 1 Private | s26priv | Wrong passphrase → retry, still locked, no Open fallback; correct → Private data survives reboot |
| OP2 | A hardware | 0 Open | s26open | Open reboot survival |
| NP | A hardware | 4 No-persistence | none (both attached) | No prompt, Private locked/unmounted, fresh state |
| A3 | A hardware | 1 Private | s26priv | Data intact after NP; Open still invisible |
| S | B hardware | 2 Safe graphics | s26open | Software-rendering path reaches home |
| FT | A hardware, USB absent | — | — | Firmware fallthrough to internal disk stub |

Both persistence volumes + exFAT shared + Windows-like internal disk ride
along on every S26 boot, as on the real stick/PC. Boot device is USB
mass storage (xHCI) by default — the stick boot path itself is under test.

**Second-PC honesty:** B/OPB are QEMU simulations (DMI/hardware change).
The real second-PC test is the user's ProBook; lab results say
"simulation" and never claim otherwise.

## What the lab CAN prove

1. **Live-mode boot**: UEFI → GRUB entry selection (sendkey, verified via
   `/proc/cmdline`) → squashfs + overlay mounts, persistence mounted from
   the correct labelled volume, `CB3100_READY` serial marker / ssh.
2. **Live Waydroid start**: container up in live mode, `boot_completed`,
   home screenshot, identity dump (bridge, abilist, EGL renderer). If the
   container fails in live mode, container journal + mount evidence is
   captured for the coordinator's full-install pivot decision — the
   harness never silently switches to installed mode.
3. **LUKS behaviour**: correct-pass unlock, wrong-pass retry with no
   fallback, unlock seconds on the Fleex-class profile (argon2id,
   iter-time 2000 ms; runner CPU ≠ Fleex CPU — KDF seconds will differ on
   the device), no-persistence boot without unlocking.
4. **Two-version isolation**: persona markers invisible across personas
   (Linux + Android), LUKS sealed during Open (no mapper; wrong-pass
   unlock attempt fails), shared bridge readable both ways by design.
5. **Persistence survival**: markers survive reboot and second-PC-profile
   boots, per version; no-persistence boot leaves saved data untouched.
6. **Per-app verdicts** (profile A sweep, B spot-check): install method
   (`waydroid app install` tried first, `adb install` fallback), launch,
   first-screen shot, logcat crash classification, launch-to-first-frame
   seconds.
7. **Dual-OS coexistence (S26 side)**: internal NTFS disk hash unchanged
   across full sessions; NTFS read-only mount works and writes are
   blocked; exFAT shared visible at `/mnt/s26-shared` with exchange file
   surviving reboot; RTC in UTC (`timedatectl`); boot fallthrough
   simulation with USB absent.
8. **Timings**: boot→ready, boot→Android home, per-app
   launch→first-frame, unlock seconds — all measured, per profile, with
   the llvmpipe/runner-CPU caveat recorded in `verdicts.json`.

## What the lab CANNOT prove (user's Dell/ProBook tests decide)

- Fleex hardware: SOF audio (speakers/mics/jack), Wi-Fi/Bluetooth radios,
  sleep/resume, lid, brightness, touchpad/keyboard matrix, webcam,
  battery/ACPI, real UHD 600 GPU performance.
- Real MrChromebox NVRAM boot order and ESC-menu behaviour (lab fallthrough
  is OVMF bootindex + an ESP GRUB stub — simulation, labelled as such).
- Windows-side coexistence: Windows booting intact after S26 sessions,
  Windows clock behaviour, Fast Startup interaction (lab proves the S26
  side only: UTC RTC + untouched NTFS hash).
- Real stick speed: QEMU storage is not USB flash. Stick speed tier comes
  from the user's 64 GB stick check + on-device benchmark; lab benchmark
  output (if the image ships one) is recorded but not a stick verdict.
- Tier 3 PCs (ARM, 32-bit, USB-boot-locked) cannot boot — unprovable and
  out of scope. Lab profiles simulate Tier 1/2 x86_64 UEFI PCs only.
  **Never read a lab pass as "works on any PC".**

## Android base (coordinator-verified, 19 Dec 2026)

- WayDroid-ATV REGULAR builds. Primary: A16-QPR2
  `lineage-23.2-20260717` VANILLA x86_64, OTA
  `https://waydroid-atv.github.io/ota/a16-qpr2/system` + `/vendor`,
  Waydroid ≥ 1.6.3. Secondary: A15 regular (SDK 35).
- Workflow inputs `waydroid_ota_system/vendor` + `system_type` swap
  A15↔A16 without workflow edits; the build job maps them to the base
  builder's `ANDROID_TRACK`/`WAYDROID_TYPE`.
- All S26 APKs are arm64-native-only; ARM translation on x86 ATV builds
  is weak (20260302 notes). Verdicts separate `crash-native`
  (UnsatisfiedLinkError/libhoudini/libndk evidence) from `crash-other`,
  `install-fail`, `apk-missing`, `no-launcher`, `launch-timeout`, `runs`.

## QEMU profiles

| | A (Fleex-class) | B (second-PC sim) |
|---|---|---|
| RAM / vCPU | 4 GB / 2 | 8 GB / 4 |
| CPU | host | qemu64 (distinct model; perf caveat noted) |
| GPU / display | virtio-gpu-pci 1366×768 | std VGA 1920×1080 |
| DMI | Dell Inc. / Chromebook 3100 | HP / HP ProBook 450 G8 |
| MAC | 52:54:00:cb:31:0a | 52:54:00:cb:31:0b |
| Firmware | OVMF pflash | OVMF pflash |
| Boot | USB storage (xHCI), bootindex 0 | same stick |
| Net | user-mode hostfwd 2222→22, 5555→5555 | same |

virtio-gpu-pci (non-GL) is the headless-safe GPU path; virgl needs an EGL
host context runners don't reliably provide, so guests render via
llvmpipe/swiftshader — recorded per profile (`ro.hardware.egl`,
SurfaceFlinger GLES), never assumed. Screenshots: QEMU screendump for
Linux frames, `adb exec-out screencap` for Android frames, each with the
other as fallback. Serial is a socket chardev with logfile, so the
harness can both read boot markers and answer the initramfs LUKS prompt
(`/dev/console` is ttyS0 per the base GRUB line); sendkey typing is the
graphical-prompt fallback. The method used is recorded per unlock.

## Base-image contract (LAB_MODE; coordinator patches base)

1. ISO-hybrid live image in `cb3100/base/out/` when built in-workflow;
   build consumes `LAB_MODE=1 LAB_TWO_VERSION=1 ANDROID_TRACK
   WAYDROID_TYPE S26_LAB_LUKS_PASSPHRASE` + OTA env.
2. GRUB entries with **label params**: 0 Open
   (`persistence persistence-label=s26open`), 1 Private
   (`persistence persistence-label=s26priv persistence-encryption=luks`),
   2 Safe graphics, 3 Fallback desktop, 4 No-persistence (no persistence
   params). `console=tty0 console=ttyS0,115200` on every entry.
3. LAB_MODE adds: sshd + lab-only `lab/lab` (passwordless sudo),
   `CB3100_READY` serial marker at kiosk-up, adb forward guest
   5555→Waydroid, `s26-mount-windows-ro` NTFS-RO helper, per-PC probe
   writing `/home/s26/.local/share/s26/pc-profile.json` (hardware,
   display, `rtc_mode`, stick speed tier), stick benchmark binary.
4. Waydroid ≥ 1.6.3, binder in host kernel, kiosk autostarts Waydroid
   fullscreen; S26 APKs under `/usr/share/s26/apks` or supplied via
   `apk_bundle_url` / `cb3100/apks/`.
5. The harness creates its own lab persistence volumes (s26open plain,
   s26priv LUKS2/argon2id, ephemeral lab passphrase) and the Windows-like
   internal disk (GPT: ESP GRUB stub + real NTFS `WINDOWS` with markers)
   and exFAT `S26SHARED` disk, so evidence does not depend on base-side
   provisioning. LAB_MODE provisioning of both test partitions is
   compatible but not required by the harness.

Known base gaps at harness-v2 time (checked 19 Dec 2026): base
`grub.cfg` has no `persistence-label` params yet and `build-image.sh`
has no LAB_MODE/s26-probe/benchmark — coordinator patch in progress.
Until the label params land, full runs will produce label-selection
failure evidence (by design, item 7 above), and ssh-dependent checks
degrade to serial/frame evidence. The harness records each gap by name
(`pc_profile_present=0`, `benchmark=absent`, ssh user used, mount method)
rather than failing silently.

## Screenshot inspection checklist (mandatory after every run)

The lab engineer (Muse) must **personally view** returned screenshots
with `muse.read` — job status is not evidence:

1. `A-00-grub` / `*-00b-after-grub` — correct menu/entry behaviour.
2. `*-00l-luks-prompt`, `*-00l-wrong-pass` — prompt + retry frames match
   the recorded unlock story.
3. `*-01-kiosk` — kiosk session, not a bare TTY or black frame.
4. `*-02-waydroid-home` — S26 home rendered, no wizard blocking.
5. Each `A-NN-<package>` — the app's real first screen; a `runs` verdict
   with a crash-dialog shot is a harness bug — flag it.
6. `OP-90-open-home`, `A-90-final-home`, `A-03-coexistence`,
   `FT-00-fallthrough` — persona/coexistence/fallthrough frames match
   their verdicts.
7. Record what each shot shows in the run log; note contradictions.

## Failure taxonomy (selected)

| Failure | Signature | Response |
|---|---|---|
| Frame stuck at GRUB | settled hash == GRUB hash | GRUB driving/timing fault (v1 smoke bug) |
| Label selection wrong | mounted label ≠ expected | Pivot evidence: separate system partitions / two roots |
| LUKS unlock unconfirmed | no persistence mount after submit | Serial/frame evidence; prompt-path (serial vs sendkey) review |
| Wrong pass boots something | ready/ssh after wrong pass | Critical: fallback bug — stop, escalate |
| Isolation leak | other token in home/Android | Critical: persona separation broken |
| Container down in live mode | `live_container_started=0` | Journal evidence → coordinator full-install pivot |
| Internal hash changed | sha256 differs | Critical: S26 wrote to Windows disk |
| NTFS write succeeds | write-blocked=0 | Critical: RO enforcement broken |
| All apps `crash-native` | bridge empty / libhoudini errors | Swap OTA track (A15↔A16) |

## How to run

```bash
cd ~/workspace/s26-port/chromebook-3100/build/lab
python3 gh_lab_cb3100.py test
python3 gh_lab_cb3100.py push-harness        # scripts first, workflow LAST
python3 gh_lab_cb3100.py dispatch mode=smoke
python3 gh_lab_cb3100.py dispatch mode=full profile_matrix=full \
  apk_bundle_url=<url>   # or rely on cb3100/base build job + cb3100/apks
python3 gh_lab_cb3100.py runs
python3 gh_lab_cb3100.py status <run_id>
python3 gh_lab_cb3100.py artifacts <run_id> ./runs/<run_id>
python3 gh_lab_cb3100.py logs <run_id> ./runs/<run_id>/job.log
```

## Run log

| Date (WAT) | Run ID | Mode | Result | Evidence / notes |
|---|---|---|---|---|
| 2026-12-19 07:35 | 50455145535 | smoke (v1) | job success, **smoke evidence INVALID** | Personal shot inspection: all 4 PNGs identical (md5 df1b5a35…) — Debian 13 GRUB menu, Linux never booted. v1 accepted a non-blank GRUB frame as boot proof and never pressed Enter. Screendump plumbing itself proven (real GRUB frame captured). Fixed in v2: GRUB sendkey driving + frame-progression pass criteria (settled hash ≠ GRUB hash) + USB boot path. v1 `smoke_pass=1` is retracted. |
| 2026-12-19 | — | repo check | access OK | Repo public, `main`; workflows `emulator.yml`, `s26-laptop-test` (PC builder, untouched); `cb3100/` was free. |
| 2026-12-19 07:43 | 50455876863 | smoke (v2 first dispatch) | job failure | Harness bug: smoke attached the exFAT shared disk before it was created (full-mode-only creation) → QEMU start failure. Fixed by existence-guarding all lab-disk attachments; verdicts.json still produced. |
| 2026-12-19 07:46 | 50456186471 | smoke (v2) | **PASS, personally verified** | USB-storage boot (xHCI, no cdrom fallback needed). Frame progression: GRUB (md5 df1b5a35…) → kernel transition → settled console (md5 0cfbeddb…). Settled shot inspected: Debian GNU/Linux 13 live, auto-login `user@debian`, kernel 6.12.117+deb13. boot_to_ready_s=136 (polling granularity included). Harness plumbing proven: KVM, OVMF, USB boot, GRUB sendkey driving, screendump, frame-progression verdicts, artifact upload. |

## Open items / blockers

- **Base LAB_MODE patch** (label params in GRUB, sshd/lab account,
  `CB3100_READY`, adb forward, s26-probe/pc-profile, benchmark,
  `s26-mount-windows-ro`, both-partition provisioning): coordinator-owned;
  full-matrix verdicts that depend on ssh/pc-profile stay `unproven`
  until it lands. Harness is ready and records each gap by name.
- **Base in repo**: in-workflow builds need `cb3100/base/` pushed to the
  repo (coordinator pushes `cb3100/base/` + `cb3100/universal/` after the
  universal agent completes; lab driver refuses non-`cb3100/` paths but
  base push is outside the lab remit). Asset bundle IS in repo
  (`cb3100/bundle/part-00..17`, sha256
  `ff2618adf12f79683335c2306cc46df8c8810b62c04f27632e628d8b10fe90d3`):
  both jobs reassemble + verify per-part and whole-zip hashes, extract,
  pass `S26_ASSET_BUNDLE_DIR` to the build, and derive the app list +
  APK map from `placement.json` (21 packages). Until base lands, dispatch
  full mode with `image_url`/`image_artifact`.
- **APK bundle**: full app sweep needs APKs via `apk_bundle_url` or
  `cb3100/apks/` (PC builder's `s26-core-apks` artifact is a source).
- ARM translation weakness on x86 ATV builds: expect `crash-native`
  verdicts; A15↔A16 OTA swap is the first lever.
