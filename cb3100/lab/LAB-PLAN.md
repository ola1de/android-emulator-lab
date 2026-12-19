# cb3100 Lab Plan — S26 Universal USB, Two ISO Editions (Dell Chromebook 3100)

Lab-test engineering for the S26 universal-USB build (user: Omotoso Omotayo
Olawande). This VM has no `/dev/kvm`, no Docker, no QEMU, so all boot testing
runs on GitHub Actions public runners (KVM available) in the public repo
`ola1de/android-emulator-lab`, driven through the `custom.github` PAT
Contents/Actions API. The PC S26 builder shares that repo under `s26/` +
`s26-laptop-test`; this lab owns `cb3100/` + `cb3100-lab` only and never
overwrites their files (enforced in `gh_lab_cb3100.py`).

Design inputs folded in (all 19 Dec 2026): WayDroid-ATV Android base
coordinator findings; Universal USB spec
(`S26-Universal-USB-Spec-19Dec2026.md`); **user pivot 08:28 WAT — two ISO
editions, one on the stick at a time**; **user decision 08:29 WAT — Open
edition tested first on his Dell, then switch to Private** (his sequence:
audio Steps 1–5 → USB speed check → Open live test → Private; lab timing
does not rush him, lab priority is Open ISO readiness). His Dell checklist:
`Dell3100-Open-ISO-Live-Test-Checklist.md` — lab evidence maps to its items
via `verdicts.json` `checklist_map`.

| File | Repo path | Role |
|---|---|---|
| `cb3100-lab.yml` | `.github/workflows/cb3100-lab.yml` | Workflow: build-image matrix [private, open] + lab job (pushed LAST) |
| `lab-test.sh` | `cb3100/lab/lab-test.sh` | In-runner driver: per-edition matrix, LUKS driving, offline checks, migration, verdicts |
| `gh_lab_cb3100.py` | `cb3100/lab/gh_lab_cb3100.py` | Local driver: push / dispatch / runs / artifacts / logs |
| `LAB-PLAN.md` | `cb3100/lab/LAB-PLAN.md` | This plan |

## The two ISO editions (what the lab must prove)

Two ISO files from one S26 core; **one edition on the stick at a time**.
The earlier dual-partition stick (both persistence volumes on one stick,
GRUB picks a persona) is **superseded** — the harness never attaches both
edition volumes to one boot and never presents combined-stick results as
deliverable evidence.

- **`S26-Private.iso`** — LUKS2 persistence, inner ext4 label **`s26priv`**,
  passphrase at boot, recovery passphrase as second keyslot. Lab build:
  `S26-Private-lab.iso` (`EDITION=private`).
- **`S26-Open.iso`** — plain ext4 persistence, label **`s26open`**, no
  prompt; anyone with the stick can read it. Lab build:
  `S26-Open-lab.iso` (`EDITION=open`).
- **Per-edition GRUB** (both editions): 0 kiosk (edition persistence
  params, default), 1 safe graphics, 2 fallback desktop, 3 no-persistence.
  Every boot verifies selection from `/proc/cmdline`
  (`persistence-label` + edition/session params) against the mounted
  persistence device label (`logs/label-evidence-<profile>.txt`).
- **exFAT shared** (~8 GB real, 1 G lab): created by both editions' setup;
  readable from Windows and S26; not private. Switching editions asks
  keep-shared: yes preserves it, no recreates it empty — **both ways are
  lab-proven** in migration.
- **Switching = migration** (his exact path): backup in Open → write
  Private ISO → Private setup (passphrase + recovery slot) → restore →
  data present. Required lab proof, not optional.
- Lab persistence is 6 G per edition (migration 4 G) vs ~48 G real —
  edition mechanics proven, capacity not.

**Lab priority order** (mirrors his Dell order): (1) Open app matrix +
persistence + coexistence; (2) Private unlock / offline unreadability /
app matrix; (3) Open→Private migration. Run order and `verdicts.json`
sections follow it: `editions.open` first, then `editions.private`, then
`migration`, `coexistence`, `checklist_map`.

## Per-edition test matrix

QEMU profiles: **A** = Fleex-class (Dell Chromebook 3100 DMI, 4 GB, 2 vCPU,
virtio-gpu 1366×768, MAC `52:54:00:cb:31:0a`); **B** = second-PC simulation
(HP ProBook 450 G8 DMI, 8 GB, 4 vCPU qemu64, std VGA 1920×1080, MAC `..0b`).
Boot device is USB mass storage (xHCI) — the stick boot path itself is
under test. Each boot attaches only that edition's ISO + that edition's
persistence disk + exFAT shared + Windows-like internal disk.

### Open edition (priority 1)

| Boot | HW | GRUB | Proves |
|---|---|---|---|
| OA | A | 0 kiosk | **No passphrase prompt** (serial watch), S26 home, markers, **app matrix full (21 placement packages)**, coexistence (NTFS RO/write-blocked/RTC), shared exchange file, checklist AOSP probe |
| OA2 | A | 0 kiosk | Reboot survival (home file + dummy Wi-Fi + Android files = his wallpaper/note/Wi-Fi test) |
| OB | B | 0 kiosk | Second-PC portability sim, apps spot-check, pc-profile distinct from OA |
| OD | A | 2 fallback desktop | Desktop entry reaches Linux with `s26.session=desktop` cmdline |
| offline | host | — | **Contrast evidence: Open is open** — marker tokens FOUND in raw persistence bytes, `debugfs` reads probe files, not LUKS |

### Private edition (priority 2)

| Boot | HW | GRUB | Proves |
|---|---|---|---|
| PA | A | 0 kiosk | Correct-passphrase unlock → home, markers, **app matrix full**, `unlock_seconds` measured |
| PWRONG | A | 0 kiosk | **Wrong passphrase ×2 → retry prompt, never unlocks** (no READY/ssh after each), then correct works; PA markers present = reboot survival |
| PB | B | 0 kiosk | Unlock + portability sim, apps spot-check, pc-profile distinct |
| PS | B | 1 safe graphics | Software-rendering path reaches Android home (renderer recorded) |
| PNP | A | 3 no-persistence | Boots **without unlock prompt**, persistence unmounted/locked, fresh state |
| offline | host | — | **Unreadability**: `cryptsetup isLuks` yes; marker tokens **absent** from raw bytes (grep); mount without passphrase fails; wrong-pass open fails; **recovery keyslot** added + unlock verified |

### Migration Open → Private (priority 3, required)

| Boot | Image | Proves |
|---|---|---|
| MO | Open | Markers + `shared-keep.txt`; **backup helper in-guest** (`s26-persistence-backup` if present, else lab tar — method recorded) → `shared/mig-backup` |
| MP0 | Private (entry 3) | Recreate migration volume as Private via **`s26-lab-luks-setup private`** in-guest (host-side fallback recorded) + **recovery slot** added/verified; restore backup (real helper tried first, cross-edition behaviour recorded; lab tar carries proof). Shared untouched (keep=yes simulation) |
| MP | Private (entry 0) | Unlock → **migration markers present** (Linux + Android); shared keep-file intact; shared UUID + file hash unchanged across rewrite |
| MP2 | Private (entry 0) | After shared recreated empty (**keep=no**): shared empty by choice, Private markers still survive |

### Coexistence (once, in OA) + fallthrough

Internal NTFS disk sha256 unchanged across the whole run; NTFS read-only
mount works and writes are blocked; RTC in UTC (`timedatectl`); FT boot
(USB absent) falls through to internal ESP stub (OVMF simulation —
MrChromebox ESC/NVRAM reality is his Dell test).

**Second-PC honesty:** B/OB/PB/PS are QEMU simulations (DMI/hardware
change). The real second-PC test is the user's ProBook; lab results say
"simulation" and never claim otherwise.

`profile_matrix` inputs: `a-only` = OA + PA (+ offline); `a-b` = +
OA2/OB/PWRONG/PB; `full` = + OD/PS/PNP/migration/FT.

## verdicts.json schema

- `run` — mode, images, matrix, verdict counts, notes/caveats.
- `editions.open` / `editions.private` (Open first) — per-edition verdicts
  reported separately: unlock/no-prompt, wrong-pass (Private), offline
  results, persistence reboot + profile-B, shared exchange, app counts
  (`app_verdict_counts`, `apps_total`, `apps_runs`), `timings` per
  profile (`boot_to_ready_s`, `boot_to_android_home_s`, `unlock_seconds`),
  `label_selection_per_boot` + `label_selection_reliable`.
- `migration` — backup/restore methods, helper presence + cross-edition
  behaviour, recovery slot, markers after, shared keep yes/no both ways.
- `coexistence` — internal hash before/final, NTFS RO + write-blocked,
  RTC, fallthrough, edition used.
- `checklist_map` — each Dell checklist item → lab evidence + who decides
  (lab vs user Dell).
- `profiles.<boot>` — per-boot detail (cmdline, label evidence, timings,
  markers, renderer, pc-profile). `apps[]` — per-app verdicts with
  `edition` field; taxonomy unchanged: `runs`, `crash-native`,
  `crash-other`, `install-fail`, `apk-missing`, `no-launcher`,
  `launch-timeout`.

## What the lab CAN prove

1. **Per-edition live boot**: UEFI → edition GRUB entry (sendkey, verified
   via `/proc/cmdline`) → squashfs + overlay, persistence mounted from the
   correct labelled volume, `CB3100_READY`/ssh.
2. **Open no-prompt boot** and **Private unlock behaviour**: correct pass
   unlocks; wrong pass ×2 never unlocks and never falls back to readable
   data; no-persistence boots without unlocking; unlock seconds on the
   Fleex-class profile (runner CPU ≠ Fleex CPU caveat recorded).
3. **Offline contrast**: Private unreadable without passphrase (LUKS
   header, no plaintext markers in raw bytes, mount/open fail); Open
   readable (markers found) — the honest Open warning, proven.
4. **Recovery slot**: second keyslot unlocks Private (lab passphrase
   values only; his real recovery passphrase is set by him, shown once,
   stored offline).
5. **Per-edition app matrix** (21 placement.json packages, A full + B
   spot): install method, launch, first-screen shot, logcat crash
   classification, launch-to-first-frame seconds — separately per edition.
6. **Persistence survival per edition**: markers survive reboot and
   second-PC-profile boots; no-persistence leaves saved data untouched.
7. **Migration**: Open backup → Private setup → restore → markers present;
   shared keep=yes preserves (UUID + hash), keep=no recreates empty.
8. **Dual-OS coexistence (S26 side)**: internal NTFS hash unchanged; NTFS
   RO mount + write blocked; exFAT shared exchange; RTC UTC; fallthrough
   simulation.
9. **Live Waydroid start** per edition: container up in live mode,
   `boot_completed`, home screenshot, identity dump (bridge, abilist, EGL
   renderer). If the container fails in live mode, journal + mount
   evidence is captured for the coordinator's full-install pivot decision
   — the harness never silently switches to installed mode.

## What the lab CANNOT prove (user's Dell/ProBook tests decide)

- Fleex hardware (his checklist hardware section): display/brightness,
  Wi-Fi/Bluetooth radios, SOF audio (speakers/jack/mics), keyboard/touchpad,
  webcam, battery/ACPI, sleep/resume, USB-C charging/display, second
  USB-A port. Lab records DMI/resolution/renderer only.
- Real MrChromebox ESC boot menu + NVRAM boot order (lab fallthrough is
  OVMF bootindex + ESP GRUB stub — simulation, labelled as such).
- Windows-side coexistence: Windows booting intact, clock behaviour, Fast
  Startup interaction (lab proves the S26 side only).
- Real stick speed: QEMU storage is not USB flash. His
  `USB-SPEED-CHECK.ps1` result + on-device benchmark decide the tier; lab
  benchmark output (if the image ships one) is recorded, not a verdict.
- First-boot feel/smoothness on the Dell (dexopt, Celeron, stick speed).
- Tier 3 PCs (ARM, 32-bit, USB-boot-locked) cannot boot — unprovable and
  out of scope. **Never read a lab pass as "works on any PC".**

## Checklist mapping (Dell3100-Open-ISO-Live-Test-Checklist.md)

| Checklist item | Lab evidence | Decided by |
|---|---|---|
| ESC → USB stick (USB-A) | USB-storage boot + GRUB selection in OVMF sim | User Dell |
| S26 home, no password prompt (Open) | OA prompt watch + home shot + timings | Lab mechanics; user feel/time |
| Hardware Works/Fails/Partly | DMI/res/renderer only | User Dell |
| App checklist (launcher, gallery, …) | Per-edition app matrix + OA AOSP probe | Lab classification; user smoothness |
| Install one extra app | Install-method evidence per app | Lab path; user picks app |
| Persistence (wallpaper/note/Wi-Fi) | OA2/OB marker survival | Lab mechanics; user repeats real |
| Windows starts, clock correct | NTFS hash + RTC UTC (S26 side) | User Dell |
| Switch to Private (backup/setup/restore, wrong+correct pass) | Migration + PWRONG/PA + recovery slot | Lab data path; user sets passphrase |

## Android base (coordinator-verified, 19 Dec 2026)

- WayDroid-ATV REGULAR builds. Primary: A16-QPR2
  `lineage-23.2-20260717` VANILLA x86_64, OTA
  `https://waydroid-atv.github.io/ota/a16-qpr2/system` + `/vendor`,
  Waydroid ≥ 1.6.3. Secondary: A15 regular (SDK 35).
- Workflow inputs `waydroid_ota_system/vendor` + `system_type` swap
  A15↔A16 without workflow edits; build jobs map them to the base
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
| Boot | USB storage (xHCI), bootindex 0 | same edition stick |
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

## Base-image contract (LAB_MODE + EDITION; coordinator patches base)

1. `build-image.sh` with `EDITION=private|open LAB_MODE=1 OUTPUT=lab`
   produces `out/S26-Private-lab.iso` / `out/S26-Open-lab.iso`. Workflow
   build matrix runs both editions (isolated runners), uploads artifacts
   `cb3100-image-private` / `cb3100-image-open`; the lab job downloads
   both. Bundle reassembly + sha256 verify in every job; build env
   `S26_ASSET_BUNDLE=<extracted>/s26-asset-bundle` (+ `_DIR`/`S26_ASSETS_DIR`
   compat vars). If `EDITION` support is absent, the build job fails fast
   naming the gap.
2. Per-edition GRUB: 0 kiosk (Private: `persistence
   persistence-label=s26priv persistence-encryption=luks`; Open:
   `persistence persistence-label=s26open`), 1 safe graphics, 2 fallback
   desktop, 3 no-persistence (no persistence params).
   `console=tty0 console=ttyS0,115200` on every entry.
3. LAB_MODE adds: sshd + lab-only `lab/lab` (passwordless sudo),
   `CB3100_READY` serial marker at kiosk-up, adb forward guest
   5555→Waydroid, `s26-mount-windows-ro`, `s26-lab-luks-setup
   private|open /dev/<part>` (lab passphrase `lab-test-only`, matching the
   workflow default), per-PC probe writing
   `/home/s26/.local/share/s26/pc-profile.json`, stick benchmark binary.
4. Tailored `persistence.conf` (`/home union`, `/var/lib/waydroid union`,
   `/var/lib/s26 bind`, `/var/lib/bluetooth bind`,
   `/etc/NetworkManager/system-connections bind`) — harness lab volumes
   carry the same conf.
5. Backup helper `s26-persistence-backup` (backup/restore with sha256
   manifest). **Known tension:** the current helper tags backups
   per-version and refuses cross-version restore, while the edition spec
   requires Open→Private restore. The lab tries the helper first, records
   `migration.helper_cross_edition`, and carries the data-path proof with
   a lab tar; the helper policy needs a coordinator decision before the
   user's real switch.
6. Waydroid ≥ 1.6.3, binder in host kernel, kiosk autostarts Waydroid
   fullscreen; S26 APKs under `/usr/share/s26/apks` or supplied via
   `apk_bundle_url` / `cb3100/apks/`.

## Screenshot inspection checklist (mandatory after every run)

The lab engineer (Muse) must **personally view** returned screenshots
with `muse.read` — job status is not evidence:

**Open edition:**
1. `OA-00-grub` / `OA-00b-after-grub` — Open menu, kiosk entry behaviour.
2. `OA-01-kiosk`, `OA-02-waydroid-home`, `OA-90-final-home` — S26 home
   rendered with **no password prompt anywhere** in the sequence.
3. Each `OA-NN-<package>` — the app's real first screen; a `runs` verdict
   with a crash-dialog shot is a harness bug — flag it.
4. `OA-03-coexistence`, `OD-04-desktop` — coexistence/desktop frames
   match their verdicts.

**Private edition:**
5. `PA-00l-luks-prompt` — passphrase prompt frame; `PWRONG-00l-wrong-pass-1/2`
   — retry frames still locked, matching `wrong_pass_*_still_locked`.
6. `PA-02-waydroid-home`, each `PA-NN-<package>`, `PA-90-final-home` —
   home + app screens after unlock.
7. `PNP-01-kiosk` — no-persistence session, no prompt frame before it.
8. `PS-02-waydroid-home` — safe-graphics home rendered.

**Migration + fallthrough:**
9. `MO-02-waydroid-home`, `MP-02-waydroid-home`, `MP2-02-waydroid-home` —
   home before/after migration and after keep=no.
10. `FT-00-fallthrough` — internal-disk stub frame.
11. Record what each shot shows in the run log; note contradictions.

## Failure taxonomy (selected)

| Failure | Signature | Response |
|---|---|---|
| Frame stuck at GRUB | settled hash == GRUB hash | GRUB driving/timing fault (v1 smoke bug) |
| Open prompts for passphrase | `OA luks_prompt_seen=1` | Critical: Open edition must never prompt |
| Wrong pass boots something | READY/ssh after wrong pass | Critical: unlock fallback bug — stop, escalate |
| Private marker in raw bytes | offline grep finds token | Critical: encryption not protecting data |
| Open marker absent raw | offline grep empty | Persistence not writing (mount/conf fault) |
| Label selection wrong | mounted label ≠ cmdline label | Per-edition GRUB/live-boot fault; evidence in label-evidence logs |
| Migration markers missing | MP markers_ok=0 | Backup/restore path broken — his switch path blocked |
| Shared keep=yes changed | UUID/hash differ | Setup rewrite touched shared — keep-shared broken |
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
python3 gh_lab_cb3100.py dispatch mode=full profile_matrix=full
python3 gh_lab_cb3100.py runs
python3 gh_lab_cb3100.py status <run_id>
python3 gh_lab_cb3100.py artifacts <run_id> ./runs/<run_id>
python3 gh_lab_cb3100.py logs <run_id> ./runs/<run_id>/job.log
```

Full mode with no URL/run inputs builds both editions from `cb3100/base/`
(matrix) and tests them. Per-edition overrides:
`image_url_private=… image_url_open=…`, or `image_run_id=<run>` to reuse a
previous run's `cb3100-image-private`/`cb3100-image-open` artifacts.

## Run log

| Date (WAT) | Run ID | Mode | Result | Evidence / notes |
|---|---|---|---|---|
| 2026-12-19 07:35 | 50455145535 | smoke (v1) | job success, **smoke evidence INVALID** | Personal shot inspection: all 4 PNGs identical (md5 df1b5a35…) — Debian 13 GRUB menu, Linux never booted. v1 accepted a non-blank GRUB frame as boot proof and never pressed Enter. Screendump plumbing itself proven (real GRUB frame captured). Fixed in v2: GRUB sendkey driving + frame-progression pass criteria (settled hash ≠ GRUB hash) + USB boot path. v1 `smoke_pass=1` is retracted. |
| 2026-12-19 | — | repo check | access OK | Repo public, `main`; workflows `emulator.yml`, `s26-laptop-test` (PC builder, untouched); `cb3100/` was free. |
| 2026-12-19 07:43 | 50455876863 | smoke (v2 first dispatch) | job failure | Harness bug: smoke attached the exFAT shared disk before it was created (full-mode-only creation) → QEMU start failure. Fixed by existence-guarding all lab-disk attachments; verdicts.json still produced. |
| 2026-12-19 07:46 | 50456186471 | smoke (v2) | **PASS, personally verified — RETAINED** | USB-storage boot (xHCI, no cdrom fallback needed). Frame progression: GRUB (md5 df1b5a35…) → kernel transition → settled console (md5 0cfbeddb…). Settled shot inspected: Debian GNU/Linux 13 live, auto-login `user@debian`, kernel 6.12.117+deb13. boot_to_ready_s=136 (polling granularity included). Harness plumbing proven: KVM, OVMF, USB boot, GRUB sendkey driving, screendump, frame-progression verdicts, artifact upload. **Still valid core evidence under the edition pivot.** |
| 2026-12-19 | 50456806396 | full (v2 dual-partition) | **SUPERSEDED** | Dual-partition two-persona matrix; superseded by the 08:28 two-ISO-edition pivot. Any results are not deliverable evidence. |
| 2026-12-19 | 50457131624 | full (v2 dual-partition) | **SUPERSEDED** | As above. |
| 2026-12-19 | 50457983301 | full (v2 dual-partition) | **SUPERSEDED** | As above. |
| 2026-12-19 | 50458804368 | full (v2 dual-partition) | **SUPERSEDED / CANCELLED** | Cancelled under the edition pivot (coordinator note); no local evidence retained. |
| 2026-12-19 08:28–08:30 | — | edition rework (v3) | harness + workflow rewritten | Two-ISO-edition lab: build matrix [private, open], per-edition suites (Open first per 08:29 decision), offline contrast, recovery slot, migration with keep=yes/keep=no, checklist_map. Full dispatch waits for base `EDITION` rework; smoke re-validates harness plumbing. |

## Open items / blockers

- **Base `EDITION` rework** (`EDITION=private|open`, `S26-Private-lab.iso`
  / `S26-Open-lab.iso`, per-edition GRUB 0–3): coordinator/base-owned, in
  parallel. Until it lands, full dispatch fails fast at the build job
  naming the gap (or dispatch with `image_url_private`/`image_url_open`).
  Lab harness is ready and records each base gap by name
  (`pc_profile_present=0`, `benchmark=absent`, helper presence, ssh user).
- **Backup helper cross-edition policy**: current
  `s26-persistence-backup.sh` refuses cross-version restore; the spec's
  switch path requires Open→Private restore. Coordinator decision needed
  (allow cross-edition restore with warning, or edition-aware retag);
  lab records the behaviour either way.
- **Base in repo**: in-workflow builds need `cb3100/base/` pushed to the
  repo (coordinator-owned). Asset bundle IS in repo
  (`cb3100/bundle/part-00..17`, sha256
  `ff2618adf12f79683335c2306cc46df8c8810b62c04f27632e628d8b10fe90d3`):
  all jobs reassemble + verify per-part and whole-zip hashes; builds get
  `S26_ASSET_BUNDLE`; the lab derives the app list + APK map from
  `placement.json` (21 packages).
- ARM translation weakness on x86 ATV builds: expect `crash-native`
  verdicts; A15↔A16 OTA swap is the first lever.
- User-side gates (not lab blockers): audio Steps 1–5, USB speed check,
  Open-first Dell test, Private passphrase + recovery storage choices at
  stick setup.
