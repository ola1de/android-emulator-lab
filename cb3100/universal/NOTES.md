# Universal USB integration — what changed (19 Dec 2026)

Scope: `build/base/` patched, `build/universal/` created. Requirements:
universal spec + locked decisions (LUKS default; two versions Private/Open;
Windows internal forever, S26 USB-only).

## Files changed

**base/**
- `build-image.sh` — LAB_MODE/OUTPUT guards + ISO naming (`s26-universal-*`,
  `s26-lab-*`, `s26-fleex-*`); bundle fetch (`S26_ASSET_BUNDLE` dir or
  `S26_ASSET_BUNDLE_URL`+sha256) with placement validation; universal firmware
  package list (`FLEEX_ONLY=1` drops it); `cryptsetup`/`cryptsetup-initramfs`,
  `systemd-zram-generator` (replaces zram-tools), `exfatprogs`, `ntfs-3g`, `jq`;
  `--uefi-secure-boot enable` + binary shim package list + shim-check hook;
  bundle staged into Waydroid overlay at build time; services hook enables
  `s26-probe` + shared automount, sets UTC RTC, rebuilds generic initramfs and
  warns if cryptsetup is missing from it; lab hook (lab user/sshd/CB3100_READY/
  test-LUKS note) written only for LAB_MODE; manifest records flavour, bundle
  sha256, persistence/dual-OS facts; stick helpers copied from `universal/`;
  `--check` extended (new files, python syntax, GRUB contract, bundle dry-run,
  universal script syntax).
- `config/boot/grub/grub.cfg` — Private (default, LUKS) / Open / safe-graphics
  ×2 / fallback desktop (Private) / no-persistence; all entries `psi=1` +
  `console=ttyS0,115200`; no Fleex entry (probe auto-applies Fleex profile).
- New: `usr/local/bin/s26-probe` (per-PC profile JSON, GPU pinning, software
  profile, benchmark, shared bind, NTFS/RTC records), `s26-stage-overlay`
  (placement.json-driven overlay staging), `s26-provision` (U installs with
  per-app verdicts, HOME, wallpaper/ringtone, tier tuning, notes),
  `s26-lab-ready`, `s26-lab-luks-setup` (private|open test volumes),
  `s26-mount-windows-ro`; services `s26-probe`, `s26-lab-ready`, shared
  mount/automount units; `journald` volatile caps, `zram-generator.conf`,
  initramfs `MODULES=most`, cache tmpfs tmpfiles; notes (safe-graphics,
  slow-stick, dual-os).
- Rewritten: `s26-firstboot` (init → stage overlay → props → provision, marker
  in persisted `/var/lib/s26`), `s26-kiosk` (probe-driven GPU/software env; the
  Fleex-only iris override removed — it would break AMD PCs). Patched:
  `s26-session` (tier banners), `s26-sof-runtime-pm` (instant no-op off Fleex),
  `s26-firstboot.service` condition path, `etc/default/s26` (bundle path).
- `DESIGN.md` §10 (universal + dual-OS design, size budget), §1/§4.2/§4.3/§4.4
  updated; `NOTES.md` §11 (mechanism sources).

**universal/**
- `make-stick.sh` — three-partition setup (Private LUKS 28 / Open 20 / Shared 8
  default), removable+label+typed-confirmation gates, recovery slot generation
  + dual verification, tailored persistence.conf on both volumes, NOT-PRIVATE
  README on shared, layout + ISO sha256 printout.
- `s26-persistence-backup.sh` — tar + sha256 manifest backup while unlocked;
  restore unlocks first, verifies, refuses non-S26 volumes.
- `NOTES.md` — this file.

## Size estimates

Universal firmware delta +120–180 MB installed; bundle +~850 MB; total installed
~5.8–6.3 GB, ISO ~2.9–3.3 GB (planning figures; manifest records real numbers).

## Lab contract compliance

UEFI boot (shim removable path, hook-verified) ✓ design; `console=ttyS0,115200`
on every entry ✓; `CB3100_READY` via `s26-lab-ready` when kiosk + Android
boot_completed ✓; sshd 22 lab/lab + passwordless sudo (LAB_MODE only) ✓;
Waydroid 1.6.3 pinned ✓; binder asserted at build ✓; kiosk 1366×768 default
(probe fallback when no EDID) ✓; guest 5555 → container adb via socat forward +
adb TCP props ✓. LAB_MODE cannot produce a user ISO (guard + naming).

## Remaining lab questions

1. live-mode Waydroid start on the universal image (binder, kiosk, first
   provision) at 4 GB QEMU profile; per-app verdicts incl. ARM translation.
2. `persistence-label` parameter name/behaviour in trixie live-boot; Private
   unlock, wrong-passphrase retry, Open/No-persistence boot without unlock;
   Private↔Open isolation proof; unlock timing on Fleex-class profile.
3. Shim ESP layout from this live-build version (`070-s26-shim-check` output);
   OVMF Secure Boot boot proof.
4. Provider authority replacement: `overlay_dir` shadowing for Samsung
   contacts/calendar providers; sharedUserId signing verdicts; saiv.jar in bundle.
5. Renderer strings: accelerated (GBM/Mesa) vs software (SwiftShader) per
   profile; hybrid `drm_device` pinning on a two-node guest if available.
6. Benchmark tiers + boot-block timing; slow-tier tuning effect.
7. S26-SHARED visibility in Android Files/Gallery via the bind mount;
   NetworkManager connection persistence across reboot (bind perms).
8. Fleex-only items unchanged: SOF audio paths, hwdb vs keyd, suspend, panel
   native res, MAX98357A gain ceiling.
