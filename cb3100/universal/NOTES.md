# Universal USB integration — what changed (19 Dec 2026)

Scope: `build/base/` patched, `build/universal/` created. Requirements:
universal spec + locked decisions (two ISO editions Private/Open, one per
stick; Windows internal forever, Tab USB-only).

## Tab re-base — Route A (19 Dec 2026 08:35 WAT) — read this first

The stick's Samsung layer was re-based from S26 phone software to
Galaxy Tab S12 Ultra software (SM-X946B, X946BXXS3AZL3); S26 software
is A56-only. Where anything below conflicts with this section, this
section wins. Spec: `Tab-Universal-USB-Spec-19Dec2026.md`.

- Editions renamed: `Tab-Private.iso` (LUKS `tabpriv`, volume
  `TAB-PRIVATE`) / `Tab-Open.iso` (plain `tabopen`, volume
  `TAB-OPEN`); lab: `Tab-Private-lab.iso` / `Tab-Open-lab.iso`.
  GRUB titles "Tab Private (kiosk)" / "Tab Open (kiosk, no
  password)"; hostname `tab-universal`; kernel param
  `tab.version=private|open` (legacy `s26.version` still read).
- Identity: `tab.props` SM-X946B (codename placeholder `x946b` —
  coordinator confirms; single place to change), density 160 for
  tablet layouts, no fingerprint spoofing. HOME package from
  placement `"home": true` or `TAB_HOME_PACKAGE` (default
  `com.sec.android.app.launcher`). Freeform settings best-effort;
  Samsung DeX not faked; no S Pen (mouse/touchpad only).
- Bundle env: `ASSET_BUNDLE`/`ASSET_BUNDLE_URL`/`ASSET_BUNDLE_SHA256`
  with `S26_ASSET_BUNDLE*` fallbacks; layout unchanged. Tab boot
  animation (1366×768) staged to
  `overlay/system/media/bootanimation.zip`.
- Shared bridge renamed `TAB-SHARED` (Android folder `Tab-Shared`);
  legacy `S26-SHARED` recognised (kept content, label updated).
  `make-stick.sh` refuses old S26 edition ISOs with rewrite
  guidance and removes legacy `s26priv`/`s26open` partitions
  cleanly; backup helper migrates legacy volumes/backups forward,
  restore targets must be `tabpriv`/`tabopen`.
- Update watch: Tab builds `X946BXXS*`, weekly Muse-maintained
  rebuild watch; Samsung OTA cannot reach Intel (DESIGN §10.10).
- Internal `s26-*` names and live user `s26` retained deliberately.

## Edition rework (19 Dec 2026 08:28 WAT; Open first 08:29)

The original universal pass below built two persistence partitions on
one stick (Private 28 / Open 20) behind a dual-entry GRUB menu. The
user pivoted: deliverable is now two ISOs from the same core —
`Tab-Private.iso` (LUKS `tabpriv`, volume `TAB-PRIVATE`) and
`Tab-Open.iso` (plain `tabopen`, volume `TAB-OPEN`) — one edition on
the stick at a time, Open tested first on the Dell. Where the notes
below conflict with this section, this section wins.

- `build-image.sh`: required `EDITION=private|open` (no silent
  default; `--check` validates), edition ISO naming + volume labels,
  per-edition GRUB (`grub-private.cfg`/`grub-open.cfg` selected at
  build; cross-edition contamination fails `--check`; Open carries
  no encryption params), edition baked to `/usr/share/s26/edition`
  and recorded in the manifest, LAB_MODE naming per edition with
  `s26-lab-luks-setup` following the lab ISO's edition.
- `make-stick.sh`: per edition — edition read from the stick's ISO
  label with mismatch refusal (incl. `--iso` sha256 sidecar check),
  ONE persistence partition using nearly all free space (~48 GB on
  64 GB) + 8 GB shared, persistence always recreated cleanly (old
  edition partitions removed; typed device + `ERASE` confirmations;
  unknown partitions refused), keep-shared-files asked when an
  existing `TAB-SHARED` partition is present, Private recovery
  passphrase must verify AND be typed back before setup finishes.
  Prompts/next steps follow the Dell Open-test checklist (USB-A,
  ESC boot, shutdown before removal, Works/Fails/Partly report;
  audio Steps 1–5 + USB speed check remain the user's prior steps).
- `s26-persistence-backup.sh`: edition detected by volume label;
  edition-agnostic tar restores into either edition (Open→Private
  migration is the required path; Private→Open needs explicit
  `MAKE-OPEN` confirmation); refuses running-system persistence
  overwrite; per-file manifest paired to its tar.
- First boot: `tab.version` drives per-edition notes (Open:
  test accounts only, anyone with the stick can read it, switch to
  Private before real accounts; Private: passphrase/recovery),
  shown once per edition even after migration restores; probe
  records edition + mismatch in the per-PC profile. Benchmark and
  shared mount unchanged.

## Files changed

**base/**
- `build-image.sh` — LAB_MODE/OUTPUT guards + ISO naming (`s26-universal-*`,
  `s26-lab-*`, `s26-fleex-*`); bundle fetch (`ASSET_BUNDLE` dir or
  `ASSET_BUNDLE_URL`+sha256, `S26_ASSET_BUNDLE*` fallbacks) with placement validation; universal firmware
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
   provision) at 4 GB QEMU profile; Tab per-app verdicts incl. ARM
   translation, tablet layouts at density 160, freeform/DeX-style
   window behaviour (Samsung DeX proper not expected), HOME role set
   from placement/TAB_HOME_PACKAGE.
2. `persistence-label` parameter name/behaviour in trixie live-boot; per-edition
   proofs: Private unlock + wrong-passphrase never unlocks + offline
   unreadability, Open boots with no prompt, No-persistence unlocks nothing in
   either edition, Open→Private backup/restore migration end to end; unlock
   timing on Fleex-class profile.
3. Shim ESP layout from this live-build version (`070-s26-shim-check` output);
   OVMF Secure Boot boot proof.
4. Provider authority replacement: `overlay_dir` shadowing for Samsung
   contacts/calendar providers; sharedUserId signing verdicts; saiv.jar in bundle.
5. Renderer strings: accelerated (GBM/Mesa) vs software (SwiftShader) per
   profile; hybrid `drm_device` pinning on a two-node guest if available.
6. Benchmark tiers + boot-block timing; slow-tier tuning effect.
7. TAB-SHARED visibility in Android Files/Gallery via the bind mount;
   NetworkManager connection persistence across reboot (bind perms).
8. Fleex-only items unchanged: SOF audio paths, hwdb vs keyd, suspend, panel
   native res, MAX98357A gain ceiling.
