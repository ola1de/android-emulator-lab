# Research notes — Fleex S26 base image

Research date: 19 Dec 2026. All URLs below were fetched/searched live on that date.
Nothing here claims hardware works on Fleex.

## 1. Waydroid image landscape (Dec 2026)

- Official Waydroid images are still LineageOS 20 / Android 13. The official OTA JSON
  `https://ota.waydro.id/system/lineage/waydroid_x86_64/VANILLA.json` tops out at
  `lineage-20.0-20260927-VANILLA-waydroid_x86_64-system.zip` (847,449,341 B, id
  `053552725bf4ae25e2d3f7e6f1947203294aa9d73dc17fe1f3abe646e5d3bd8a`); GAPPS equivalent
  1,191,198,089 B, id `1d79df0b17ab8f79d66fd3b5f94500cc02f1abe149cf8caa391380092ede6e2a`;
  vendor MAINLINE 20261022: 189,818,691 B, id `91663c33...`. SDK 33 → below our SDK 35 floor.
- Waydroid 1.6.3 (May 2026) added initial Android 16 image support and AIDL5/6 service-manager
  protocols for API 35+/36+ (changelog: `https://raw.githubusercontent.com/waydroid/waydroid/main/debian/changelog`).
- WayDroid-ATV (`https://github.com/WayDroid-ATV`) publishes regular builds for Android
  13/14/15/16/16-qpr2 in `WayDroid-ATV/waydroid-builds` ("Android 13-17 builds for Waydroid").
  Feature table there: ARM translation ✅ for A13–A17, A15 asterisked "*Available but with
  poor compatibility*"; VA-API ✅ all; seamless multi-window only A13 (we want fullscreen
  takeover anyway).
- A16-QPR2 OTA JSON verified live:
  `https://waydroid-atv.github.io/ota/a16-qpr2/system/lineage/waydroid_x86_64/VANILLA.json`
  → `lineage-23.2-20260717-VANILLA-waydroid_x86_64-system.zip`, 1,103,813,388 B,
  id `152e0f5c01cf10cc4c7ec93723c286308a06cb1334e6eeb4a4039cb345f97ae4`, ASB 2026-07-01,
  URL `https://sourceforge.net/projects/waydroid-atv/files/images/system/waydroid_x86_64/lineage-23.2-20260717-VANILLA-waydroid_x86_64-system.zip/download`.
  Vendor: `.../a16-qpr2/vendor/waydroid_x86_64/MAINLINE.json` →
  `lineage-23.2-20260717-MAINLINE-waydroid_x86_64-vendor.zip`, 210,854,104 B,
  id `28dfbd0e423dff6d5c7d2e34e15011fbaf4865da769d9923b84656d87e9f4d3c`.
- Release 20260717 notes (`https://github.com/WayDroid-ATV/waydroid-builds/releases`):
  "ARM translation layer is fully functional now", "Waydroid integration is now fully
  functional (requires Waydroid version 1.6.3 or later)", network fixed, Mesa 26.1.5,
  clipboard sync, two-finger touchpad gestures → swipes, no ARM64 images in that release.
  The older 20260302 pre-release said "Poor ARM support for x86 builds, try my Android 14
  build" and had broken integration — superseded by 20260717.
- A15 (LineageOS 22.2): manual zip only (`lineage-22.2-*-UNOFFICIAL-waydroid_x86_64.zip`),
  integration broken (use `adb install`), no OTA channel. The `WayDroid-ATV/ota` repo root
  contains only `a13-tv`, `a16-qpr0`, `a16-qpr2`, `a16-tv`, `a17-qpr0` (+ `system`/`vendor`
  symlinks) — `https://waydroid-atv.github.io/ota/a15/system/lineage/waydroid_x86_64/VANILLA.json`
  returns 404 (verified). A15 also spoofs Pixel Tablet fingerprint in A16 builds ("no more
  Play certification required for Google account sign-in", 20260302 notes) — do not override.
- Manual/offline install (both projects): extract `system.img` + `vendor.img` to
  `/etc/waydroid-extra/images/`, then `waydroid init -f`. This is our pre-seed mechanism.
- WayDroid-ATV asks "Do not mirror my builds!" — build script downloads from their
  SourceForge at build time; ISO is for personal use, not public redistribution.

## 2. ARM translation

- WayDroid-ATV TV builds state "Built-in libhoudini ARM translation layer" and updated it to
  `14.0.0_z.GoogleGame_com1.2` fixing the 2026 time bomb (`https://newreleases.io/project/github/WayDroid-ATV/waydroid-androidtv-builds/release/20260106`).
  Regular builds carry the same feature (feature table ✅).
- Standalone libhoudini via `casualsnek/waydroid_script` is now a dead end: builds embed a
  2026-08-31 expiry; the maintained fork (`https://github.com/AlphaLawless/waydroid_script/blob/HEAD/README.md`)
  says "libhoudini no longer works… Use libndk instead, on Intel and AMD alike."
  libndk comes from guybrush (Chromebook) firmware. Classic install:
  `sudo venv/bin/python3 main.py install libndk` (or `libhoudini` historically), sets
  `ro.dalvik.vm.native.bridge=libhoudini.so`, `ro.dalvik.vm.isa.arm=x86`,
  `ro.dalvik.vm.isa.arm64=x86_64`, abilist gains `arm64-v8a`.
- Licensing: libhoudini = proprietary Intel (via Microsoft WSA 11 images, versions
  `11.0.1b_y.38765.m`/`11.0.1b_z.38765.m` in waydroid_script); libndk = Google proprietary
  from firmware. Personal-use only; recorded in build manifest.
- Decision: rely on WayDroid-ATV's bundled layer on A16-QPR2; waydroid_script+libndk kept
  as documented contingency only.

## 3. GAPPS vs VANILLA

- `waydroid init -s` takes VANILLA (default) / FOSS / GAPPS. GAPPS needs Play Protect
  certification: register the device `android_id` at `google.com/android/uncertified`
  (Waydroid docs; wait 10–20 min). FOSS channel currently publishes no build ("No images
  found"). Source: `https://www.techlila.com/waydroid/`, `https://tech-insider.org/waydroid-setup-linux-steam-deck-2026/`.
- Decision: VANILLA. S26 apps don't need Play services; smaller; user may add Google later
  himself. Script switch: `WAYDROID_SYSTEM_TYPE=GAPPS` (requires data wipe to switch).

## 4. Debian host

- Debian 13 trixie ships kernel 6.12 LTS (`https://www.kernelhost.com/en/blog/upgrade-debian-12-to-13-trixie`).
- Waydroid packaging: Debian 14+ main repo; **trixie-backports has `waydroid 1.6.3+ds-3~bpo13+1`**
  (accepted 25 Nov 2026; `https://packages.debian.org/en/trixie-backports/m68k/waydroid`,
  `https://lists.debian.org/debian-backports-changes/2026/11/msg00125.html`). Meets ≥1.6.3 —
  no `repo.waydro.id` third-party repo needed. Install docs: `https://github.com/waydroid/docs/blob/master/usage/install-on-desktops.md`.
- Binder: Debian/Ubuntu compile `CONFIG_ANDROID_BINDER_IPC=m` + `CONFIG_ANDROID_BINDERFS=m`
  (module `binder_linux`); Waydroid works there stock (`https://github.com/waydroid/waydroid/issues/811`,
  `https://github.com/waydroid/waydroid/issues/1003`). Ashmem not needed (memfd translation).
  Also required: IPv6, PSI (`psi=1` if `CONFIG_PSI_DEFAULT_DISABLED`), loop, netlink
  (`https://tech-insider.org/waydroid-setup-linux-steam-deck-2026/`).
- Firmware: `firmware-iwlwifi` (AC9560), `firmware-sof-signed` + `alsa-ucm-conf` for SOF
  (non-free-firmware component required). PipeWire 1.4.x in trixie.
- Session pieces in trixie: `greetd 0.10.3-4` (amd64 pkg 345.1 kB, installed 1,277 kB;
  `https://packages.debian.org/trixie/greetd`), `labwc 0.8.3-1` (installed ~713 KiB),
  `cage 0.2.0`. greetd autologin = `[initial_session]` in `/etc/greetd/config.toml`
  (`https://wiki.archlinux.org/title/Greetd`). cage `-s` enables VT switching (recommended
  to avoid lockout).

## 5. Fleex/Octopus audio

- Dell 3100 Fleex confirmed `sof-audio-pci-intel-apl`, chip `8086:3198`, card
  `sofglkda7219max [sof-glkda7219max]` with Speakers/Headset/HDMI devices
  (`https://forum.zorin.com/t/solved-no-audio-dell-chromebook-3100-fleex-motherboard/43968`).
- WeirdTreeThing `chromebook-linux-audio` (`https://github.com/WeirdTreeThing/chromebook-linux-audio`):
  officially supports Debian Trixie; warns live-USB sessions won't work for its runtime flow
  (hence our static vendoring). It clones `alsa-ucm-conf-cros -b standalone`, copies `ucm2/`
  → `/usr/share/alsa/ucm2/` and `overrides/` → `conf.d/`, sets WirePlumber
  `api.alsa.headroom = 2048` ("fixes instability"), runs `alsactl init`
  (detailed reconstruction: `https://git.ergosteur.com/ergosteur/hp-chell/raw/branch/main/AUDIO.md`).
- Runtime-PM freeze on GLK DA7219+MAX98357A (BOBBA, same combo): headroom 2048 fixes
  stutter; freezes after idle need a systemd oneshot that waits for `sofglkda7219max` to
  register and writes `on` to `power/control` for PCI `0000:00:0e.0` and the HDA codec,
  because SOF re-enables runtime PM at late probe (udev rule alone insufficient)
  (`https://niteria.github.io/posts/turning-an-acer-chromebook-into-a-linux-laptop/`).
- MAX98357A has no volume limiter — speaker-damage warning is real; script disables speakers
  by default on some boards / requires care (`https://forum.chrultrabook.com/t/hp-11-g6-snappy-audio-linux/8957`).
  Our image: conservative UCM gains + capped default volume; lab raises gradually.
- UCM `Syntax 7` vs older alsa-lib: cros UCM files use Syntax 7; alsa-lib <1.2.12 rejects
  them (fix: sed to Syntax 6). Trixie alsa-lib is newer; build script checks and downgrades
  only if needed (`https://forum.chrultrabook.com/t/touchpad-not-working-after-full-uefi-flash/8398`).
- SOF on Octopus historically broken OOB (dummy output) on old kernels/firmware
  (`https://github.com/thesofproject/sof/issues/5440`) — modern kernel 6.12 + current SOF
  firmware + cros UCM is the community-proven combination; still lab-gated here.
- DSP driver pin: SOF = `snd-intel-dspcfg dsp_driver=3`. `dsp_driver=4` (AVS) is for
  Skylake/Kabylake/Apollolake — not Fleex.

## 6. Keyboard / EC / platform

- Top row: Chromebooks send F1–F10; fix via hwdb extending systemd `60-keyboard.hwdb`
  following ChromeOS layouts (layout 1 = Back/Fwd/Refresh/Fullscreen/Overview/Brightness/
  Mute/Volume for pre-Vivaldi boards incl. Octopus). Project:
  `https://github.com/tobias-nichols/chromebook-keyboard-hwdb` — install to
  `/etc/udev/hwdb.d/61-keyboard-chromebook.hwdb`, `systemd-hwdb update`,
  `udevadm trigger --subsystem-match=input`; verify with `evtest` (KEY_BACK not KEY_F1).
  Caveat: built-in-keyboard matching uses DMI product-family (`pfa`) modalias added in
  Linux 7.0 — on 6.12 matching may fail; keyd fallback documented (Search+top = F-keys,
  Search+Backspace = Delete, Search+arrows = Home/End/PgUp/PgDn;
  `https://git.ergosteur.com/ergosteur/hp-chell/raw/branch/main/NEON-CUSTOMIZATIONS.md`).
- `cros_ec_typec` + `typec_displayport` may not autoload; load explicitly for USB-C DP
  alt-mode (same source as above).
- Touchpad pressure quirk pattern (if needed): `/etc/libinput/local-overrides.quirks`
  with `AttrPressureRange`/`AttrResolutionHint`
  (`https://forum.chrultrabook.com/t/speaker-and-touchpad-support-up-and-running-on-acer-514-rorick/8616`).

## 7. S26 props / Play Integrity

- Waydroid props live in `/var/lib/waydroid/waydroid.cfg` `[properties]` +
  `waydroid_base.prop`; apply with `waydroid upgrade --offline`
  (example spoof set: `https://dashlander.github.io/posts/waydroid/`).
- Play Integrity: prop spoofing can at best influence software-visible identity;
  `MEETS_DEVICE_INTEGRITY` on Android 13+ needs hardware-backed attestation (locked
  bootloader + certified image) — impossible in a container; spoofed fingerprints get banned
  for spoofing (`https://www.itechguides.com/can-a-custom-fingerprint-or-build-prop-make-play-integrity-pass-what-still-works-in-2026/`,
  `https://xdaforums.com/t/module-play-integrity-fix.4607985/page-222`).
- Decision: cosmetic subset only (brand/manufacturer/model/name/device = samsung/SM-S942B/
  s26x); never touch fingerprint family (WayDroid-ATV's Pixel Tablet spoof keeps Google
  sign-in working). Banking/Wallet apps won't pass — stated plainly to user.

## 8. Build system

- `live-build` produces hybrid ISOs (BIOS+UEFI) from a declarative config tree; reproducible
  (`https://create.borecraft.com/debian-rescue-iso/index.html`, `https://rajib.uk/blog/build-custom-debian-iso/`).
  Build on Debian (Ubuntu's live-build variant differs) → GH runner uses `debian:13` Docker.
- Persistence: `boot=live persistence` + ext4 partition labelled `persistence` with
  `persistence.conf` (`/ union`) (`https://pendrivelinux.com/create-your-own-live-linux-distribution/`,
  `https://cache.forums.debian.net/index.php?title=Debian_Live_USB_with_Persistence`).
- This VM: no docker/qemu/xorriso, low RAM → script's `--check` mode does static validation
  locally; full build runs on the runner.

## 9. Fallback routes

- BlissOS v20.2 DesktopAlpha: bare-metal Android-x86, ~3.4 GB ISO, Android version unstated,
  public images paused. Fleex SOF audio in Android-x86 kernel unproven. Not primary.
- CapivaOS: LineageOS 24 bare-metal. Same HAL/audio uncertainty, small community. Not primary.
- Route B keeps Linux audio/graphics; Android risk confined to container. Primary stands.

## 10. Blockers / open items

1. **Lab proof pending for everything Fleex-specific** (audio paths, hwdb on 6.12, suspend,
   backlight/battery passthrough, touchpad). No hardware claim is made in this deliverable.
2. ARM translation quality for the ten S26 APKs on A16-QPR2/20260717 — coordinator lab-tests
   first; A15 fallback track is wired in the script if SDK 36 breaks an APK.
3. `waydroid init` inside live-build chroot (no binder in chroot): init should only write
   config + consume pre-seeded images; build asserts `waydroid.cfg` exists and defers
   container start to first boot. If chroot init misbehaves, fallback is first-boot init
   (still offline thanks to pre-seeded images) — script supports both (`WAYDROID_INIT_AT_BUILD=0`).
4. UCM vendoring: exact `alsa-ucm-conf-cros` commit must be recorded at first runner build
   (script clones `standalone` and writes the resolved commit into the manifest; pin it
   after first successful lab audio test).
5. RAM: Android 16 on 4 GB is the main performance risk; zram included; A15 fallback is
   lighter if needed.
6. WayDroid-ATV "do not mirror" — ISO must not be publicly redistributed with their images
   inside; personal-use only. If the user ever wants a shareable image, switch to a
   download-on-first-boot model (needs network on Fleex first boot).

## 11. Universal USB mechanisms (19 Dec 2026)

- **persistence.conf syntax**: lines are `DIR [OPTION]...`; options `bind` (default;
  bootstraps by copying the live dir), `union` (only changes stored; base files stay
  visible), `link`, plus `source=PATH`. Tailored entries like `/home union` are the
  documented alternative to `/ union`. Source: persistence.conf(5),
  https://manpages.debian.org/unstable/open-infrastructure-system-boot/persistence.conf.5.en.html
- **LUKS persistence**: kernel params `persistence persistence-encryption=luks` make
  live-boot search for a LUKS volume, prompt for the passphrase in the initramfs, and
  open it with cryptsetup; the decrypted filesystem carries label `persistence`.
  Requires cryptsetup in the initramfs. Sources:
  https://liveng.readthedocs.io/en/latest/persistence.html and
  https://codeberg.org/lgrn/live-build (tailored persistence.conf + LUKS walkthrough).
- **Volume selection**: live-boot `persistence-label=LABEL` selects which labelled
  volume to use — Private `s26priv` vs Open `s26open`, both with
  `persistence-media=removable-usb`. `persistence-label` is documented in trixie's
  live-boot(7); the lab still verifies behaviour on first boot (wrong-volume
  mounting = pivot trigger, DESIGN §10.3).
- **Waydroid GPU selection**: `tools/helpers/gpu.py` `getDriNode()` scans
  `/dev/dri/renderD*`, reads the kernel driver from sysfs, skips the proprietary
  `nvidia` driver; explicit override is `[waydroid] drm_device` in
  `/var/lib/waydroid/waydroid.cfg`. Hardware path: `ro.hardware.gralloc=gbm` +
  `ro.hardware.egl=mesa`. Software path: `ro.hardware.gralloc=default` +
  `ro.hardware.egl=swiftshader` in `[properties]`. There is no
  `persist.waydroid.gles.renderer` property (a circulating blog claim; do not use).
  Sources: https://perciocastelo.com.br/blog/en/running-android-on-linux-with-waydroid-hybrid-gpu-arm-games.html,
  https://shangshui0302.github.io/en/writing/waydroid-gpu/,
  https://wiki.archlinux.org/index.php?title=Waydroid
- **Removable Secure Boot**: `shim-signed` provides the Microsoft-signed shim;
  `grub-efi-amd64-signed` the Debian-signed GRUB; Debian kernel packages are signed.
  Removable layout: shim copied to `EFI/BOOT/BOOTX64.EFI` with `grubx64.efi` +
  `mmx64.efi` alongside. Sources: https://wiki.debian.org/SecureBoot,
  https://rootshell.info/debian/07-boot-kernel/7-2-managing-grub-and-firmware-boot-entries.html
- **LUKS2 argon2id tuning**: `--iter-time 2000` targets ~2 s derivation;
  `--pbkdf-memory 262144` caps memory at 256 MB (safe on 4 GB); `--pbkdf-parallel 2`
  matches the 2-core Celeron. Unlock time on real Fleex hardware is a lab/user-unit
  measurement, not a claim.
- **NTFS hibernation detection**: `ntfsfix -n` (read-only) reports hibernated
  volumes left by Windows Fast Startup; `s26-mount-windows-ro` refuses those.
  ntfs-3g likewise refuses rw mounts of hibernated volumes; we mount `ro` only.
- **RTC dual-boot**: Linux standard is RTC=UTC; Windows defaults to local time
  unless `RealTimeIsUniversal=1`. S26 sets UTC and cannot read the Windows
  registry reliably from Linux, so verification stays a Windows-side prep step
  (`DUALOS-WINDOWS-PREP.ps1`, main agent's file in goal files).
- **USB flash random-write reality** (tier thresholds): typical flash drives
  0.5–2 MB/s random 4K write vs SSD 30–80 MB/s (spec sources:
  https://selfhosting.sh/hardware/usb-boot-home-server/). Slow tier threshold
  (< 3 MB/s small-file) sits just above the typical flash range.
