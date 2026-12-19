# Dell Chromebook 3100 (Fleex) — S26 Base Image Design (Route B)

Owner: Omotoso Omotayo Olawande. Phase: live-USB only. **No internal eMMC wipe in this phase.**
Nothing in this document claims hardware works on Fleex; lab proof is a separate step.

## 1. Decision summary

| Item | Choice | Why |
|---|---|---|
| Host OS | Debian 13 "trixie", amd64, kernel 6.12 LTS (`linux-image-amd64`) | Stable, predictable kernel/firmware pairing; SOF + i915 + iwlwifi mature for Gemini Lake |
| Waydroid host pkg | `waydroid 1.6.3+ds-3~bpo13+1` from **trixie-backports** (pinned) | Meets the ≥1.6.3 requirement of the Android image; no third-party repo needed |
| Android image (primary) | **WayDroid-ATV regular build, LineageOS 23.2 / Android 16 QPR2 (SDK 36), VANILLA**, pinned `lineage-23.2-20260717` | Only ≥SDK35 option with a live OTA channel, fully-functional built-in ARM translation, and fully-functional Waydroid integration (see §3) |
| Android image (fallback track) | WayDroid-ATV Android 15 (LineageOS 22.2, SDK 35), manual zip | Kept selectable in the build script; poorer ARM translation + broken `waydroid app install` (adb only) |
| Official Waydroid images | **Rejected** | Official x86_64 channel is Android 13 / LineageOS 20 (SDK 33) — below the SDK 35 floor |
| GAPPS vs VANILLA | **VANILLA** | S26/Samsung-style apps do not need Play services; smaller; no Play-certification friction; user may add a Google account later himself. See §3.3 |
| Build system | Debian `live-build`, hybrid ISO, built in a `debian:13` Docker container on a GitHub Actions runner | Declarative, reproducible; this VM has no docker/qemu/xorriso, so the script targets the runner and ships a local `--check` mode |
| Session | greetd autologin → cage (Wayland kiosk) → Waydroid fullscreen | Takeover-style S26 experience; VT switching kept (`cage -s`) so the user can always escape to a console |
| Fallback desktop | labwc (wlroots stacking compositor) + foot + pcmanfm-qt-free minimal set | Lightweight, same wlroots stack as cage; reachable from GRUB entry and from the kiosk escape key |
| Persistence | Two tailored live-boot volumes on the 64 GB stick: **S26 Private** (LUKS2, ext4 label `s26priv`) and **S26 Open** (plain ext4, label `s26open`), plus an exFAT `S26-SHARED` bridge | User decision 19 Dec 2026: one stick, two password versions with fully separate apps/accounts/files; Private passphrase at boot, Open readable by anyone holding the stick; shared area is the only bridge and is not private. See §10 |
| Internal disk | **Never written.** Windows 11 stays on the internal 16 GB permanently; S26 is USB-only | User decision 19 Dec 2026 ("both OS"); internal-install phase retired. Stick tooling refuses internal devices (§10.7) |
| Universality | x86_64 UEFI (removable shim `BOOTX64.EFI`) + BIOS hybrid fallback; per-PC probe adapts GPU/display/Wi-Fi/audio; honest tiers, never "works perfectly on any PC" | Spec: `S26-Universal-USB-Spec-19Dec2026.md` (goal files). Fleex remains the primary device and slowest tier |

## 2. Target hardware (given, not re-verified here)

- Dell Chromebook 3100 clamshell, no touchscreen, board Octopus / Fleex
- Intel Gemini Lake Celeron N4000/N4020, x86_64, UHD Graphics 600 (i915)
- 4 GB RAM, 16 GB eMMC (later install target; this phase is USB-only)
- Wi-Fi Intel AC9560 (`iwlwifi`, needs `firmware-iwlwifi`)
- Audio: Intel SOF DSP, PCI `8086:3198`, DA7219 headset codec (ACPI `DLGS7219`) + MAX98357A speaker amp (ACPI `MX98357A`); ALSA card name `sof-glkda7219max`
- Firmware: MrChromebox UEFI Full ROM, ESC boot menu, Secure Boot off
- 64 GB USB stick for the live test

## 3. Android image selection (the SDK ≥ 35 problem)

### 3.1 Official Waydroid is Android 13 — excluded

The official OTA channel `https://ota.waydro.id/system/lineage/waydroid_x86_64/VANILLA.json`
tops out at `lineage-20.0-20260927-VANILLA-waydroid_x86_64-system.zip` (847,449,341 bytes,
sha256 id `053552725bf4ae25e2d3f7e6f1947203294aa9d73dc17fe1f3abe646e5d3bd8a`) — LineageOS 20,
Android 13, SDK 33. The S26 floor is SDK 35, so official images cannot be the base.

### 3.2 WayDroid-ATV regular builds — A16-QPR2 primary, A15 fallback

WayDroid-ATV publishes regular (non-TV) builds for Android 13/14/15/16/16-qpr2 in
`WayDroid-ATV/waydroid-builds`. The two candidates at/above the floor:

**Primary — Android 16 QPR2, release 20260717 (pinned):**

- System: `lineage-23.2-20260717-VANILLA-waydroid_x86_64-system.zip`, 1,103,813,388 bytes,
  sha256 `152e0f5c01cf10cc4c7ec93723c286308a06cb1334e6eeb4a4039cb345f97ae4`, ASB 2026-07-01
- Vendor: `lineage-23.2-20260717-MAINLINE-waydroid_x86_64-vendor.zip`, 210,854,104 bytes,
  sha256 `28dfbd0e423dff6d5c7d2e34e15011fbaf4865da769d9923b84656d87e9f4d3c`
- OTA channels: `https://waydroid-atv.github.io/ota/a16-qpr2/system` and `.../a16-qpr2/vendor`
- Release notes (20260717): "ARM translation layer is fully functional now";
  "Waydroid integration is now fully functional (requires Waydroid version 1.6.3 or later)";
  network fixed without workaround; Mesa 26.1.5; clipboard sync; two-finger touchpad gestures
  mapped to screen swipes (directly useful on this clamshell's touchpad).
- No ARM64 images in this release — irrelevant, Fleex is x86_64.

**Fallback — Android 15 (LineageOS 22.2, SDK 35):**

- Manual download only: `lineage-22.2-*-UNOFFICIAL-waydroid_x86_64.zip` from the
  `waydroid-builds` releases page. **There is no `a15` OTA channel** — the
  `WayDroid-ATV/ota` repo contains only `a13-tv`, `a16-qpr0`, `a16-qpr2`, `a16-tv`,
  `a17-qpr0` (verified 19 Dec 2026; `.../ota/a15/...` returns 404).
- Known issues from its release notes: Waydroid integration broken (`waydroid app install`
  does not work — use `adb install`); the project's feature table marks A15 ARM translation
  "available but with poor compatibility".

**ARM translation is the deciding factor.** Every S26 APK ships `lib/arm64-v8a` only
(coordinator spot-check: launcher, Gallery, HoneyBoard, Weather, Contacts, Calendar, Clock,
Calculator, VoiceNote, Reminder). The March 2026 A16-QPR2 notes said "Poor ARM support for
x86 builds, try my Android 14 build" — but the July 2026 release explicitly fixes this
("ARM translation layer is fully functional now"). A14 (SDK 34) is below the floor anyway.
So: **A16-QPR2 20260717 is the primary; A15 stays as a script-selectable fallback** in case
a specific S26 APK misbehaves on SDK 36. The coordinator lab-tests A16-QPR2 first; this
design follows that order.

### 3.3 VANILLA, not GAPPS

- S26 system apps (launcher, Gallery, keyboard, clock, etc.) do not depend on Google Play
  services; they are installed as APKs by our own provisioning.
- GAPPS adds ~300 MB and Play Protect certification friction: an uncertified Waydroid device
  must register its `android_id` at `google.com/android/uncertified` per Google account
  before Play works. That registration is the user's to do with his own account, later, only
  if he chooses — we never sign in for him.
- VANILLA keeps the image smaller (matters for the ≤6 GB installed target) and avoids shipping
  Google proprietary blobs in a redistributable ISO.
- The build script keeps `-s GAPPS` as a one-variable switch (`WAYDROID_SYSTEM_TYPE`) if the
  user later wants Play; switching VANILLA→GAPPS requires a Waydroid data wipe (documented
  in the first-boot script output).

### 3.4 ARM translation: built-in, no waydroid_script needed on the primary track

WayDroid-ATV builds bundle an ARM translation layer (the TV builds state "Built-in libhoudini
ARM translation layer"; the regular-build feature table lists ARM translation support ✅ for
A13–A17, with A15 asterisked as poor). The July 2026 changelog's "fully functional now"
refers to this bundled layer. Therefore the primary track does **not** run `waydroid_script`.

Contingency (documented, not default): if lab testing shows an S26 APK still failing, the
fallback is `casualsnek/waydroid_script` (or its maintained fork) installing **libndk**
(Google's translation from guybrush firmware). Notes:

- Classic libhoudini builds from WSA carry a compiled-in expiry (2026-08-31) and now hang/crash
  ARM apps; the maintained fork directs everyone to libndk. WayDroid-ATV's bundled libhoudini
  was updated to `14.0.0_z.GoogleGame_com1.2` specifically to fix that time bomb — one more
  reason to prefer the bundled layer.
- Licensing: libhoudini is proprietary Intel code redistributed via Microsoft WSA images;
  libndk is Google code extracted from Chromebook firmware. Both are non-free; personal-use
  installation on the user's own machine is the intended scope. The build manifest records
  exactly which layer is present (`ro.dalvik.vm.native.bridge` value) so this is auditable.
- Lab check: `waydroid shell getprop ro.dalvik.vm.native.bridge` and
  `getprop ro.product.cpu.abilist` must include `arm64-v8a`.

### 3.5 No mirroring

WayDroid-ATV asks users not to mirror their builds. The build script therefore **downloads
the pinned zips from their SourceForge URLs at build time** (URLs + sha256 taken from their
OTA JSON) and does not commit or redistribute the zips. The resulting ISO contains the
extracted `system.img`/`vendor.img` because a live system needs them offline — this is
personal use on the user's own hardware; the ISO should not be publicly redistributed.
This constraint is recorded in `NOTES.md` and in the build manifest.

## 4. Host stack

### 4.1 Kernel and binder

Debian trixie's 6.12 kernel compiles the Android binder driver as a module
(`CONFIG_ANDROID_BINDER_IPC=m`, `CONFIG_ANDROID_BINDERFS=m`, module `binder_linux`) —
Debian/Ubuntu have shipped binder this way for years, and Waydroid's container service
handles binderfs device creation (`/dev/binderfs`, anbox-binder/hwbinder/vndbinder naming).
Requirements checklist wired into the image:

- `psi=1` on the kernel command line (PSI is required; some kernels default it off)
- `/etc/modules-load.d/s26-waydroid.conf` loads `binder_linux` early (harmless if built-in)
- IPv6 left enabled (Waydroid needs it for IPv4 connectivity inside the container)
- Loop devices + namespaces: stock Debian kernel, nothing to change
- Build-time assertion: the chroot hook greps `/boot/config-*` for
  `CONFIG_ANDROID_BINDER_IPC=[ym]` and `CONFIG_PSI=y` and **fails the build** if absent,
  so a future kernel change cannot silently break Waydroid

Ashmem is not required: modern Android userspace translates ashmem calls to memfd, which
Debian supports. No custom kernel, no DKMS — this keeps the image maintainable with stock
Debian security updates.

### 4.2 Packages (installed-size estimates, amd64)

Estimates are planning figures from Debian package metadata; the build manifest records the
real numbers after the first runner build.

| Group | Packages | Est. installed |
|---|---|---|
| Base + live | `live-boot`, `live-config`, `systemd`, `dbus`, `udev`, `kmod`, `busybox` (initramfs), locales, `console-setup` | ~450 MB |
| Kernel + firmware | `linux-image-amd64` (6.12), `firmware-linux-free`, `firmware-iwlwifi` (AC9560), `firmware-sof-signed` (SOF DSP fw + topologies), `firmware-misc-nonfree`, `intel-microcode`, `firmware-realtek` (USB NICs, optional) | ~650 MB |
| Graphics | `mesa` stack: `libgl1-mesa-dri`, `libegl-mesa0`, `libgbm1`, `mesa-vulkan-drivers`, `libva2` + `intel-media-va-driver` (VA-API for UHD600), `vainfo` (debug) | ~350 MB |
| Wayland session | `cage` (0.2.0 in trixie), `labwc` (0.8.3-1), `greetd` (0.10.3-4), `foot`, `seatd`/`libseat`, `xwayland` (fallback desktop only), `wl-clipboard`, `brightnessctl`, `wlr-randr` | ~180 MB |
| Audio | `pipewire`, `pipewire-pulse`, `pipewire-alsa`, `wireplumber`, `alsa-utils`, `alsa-ucm-conf` + vendored ChromeOS UCM overlay (see §5.2) | ~120 MB |
| Networking | `network-manager`, `wpasupplicant`, `iw`, `bluez` (AC9560 Bluetooth), `openssh-client` | ~150 MB |
| Waydroid | `waydroid` 1.6.3+ds-3~bpo13+1 (backports), `lxc`, `python3-gbinder`, `python3-trio`, `nftables`/`iptables`, `dnsmasq-base` | ~200 MB |
| Android images | `system.img` (from 1.10 GB zip) + `vendor.img` (from 211 MB zip), stored under `/etc/waydroid-extra/images/` in the squashfs | ~2.6 GB (sparse ext4; compresses well) |
| Tools/debug | `htop`, `evtest`, `usbutils`, `pciutils`, `nano`, `curl`, `ca-certificates`, `adb` (`android-tools-adb`, needed for A15 fallback + provisioning) | ~120 MB |
| S26 assets | wallpapers/sounds/fonts/bootanim substitute from `S26_ASSETS_DIR` (copied read-only at build) | ~50–150 MB |

**Universal delta (19 Dec 2026):** universal firmware set (AMD graphics, Atheros,
Realtek, Broadcom, `firmware-linux-nonfree`, `amd64-microcode`) ≈ +120–180 MB installed
(~+60–90 MB in squashfs); S26 bundle (21 APKs, 741.85 MB, + ~110 MB media/jars) ≈ +850 MB
installed, mostly incompressible APK payload. **Revised estimate: installed system
~5.8–6.3 GB, squashfs ISO ~2.9–3.3 GB.** The old ≤6 GB internal-fit target is retired
(Windows keeps the internal disk; S26 is USB-only). `FLEEX_ONLY=1` remains only as a
size-reduction variant that drops the universal firmware set (~150 MB); it is no longer
an internal-install route.
4 GB RAM budget: host (kernel+cage+PipeWire+NetworkManager) ~700 MB; Android 16 container
idle ~1.2–1.6 GB; leaves ~1.5 GB for apps. Tight but workable; zram swap (1 GB) is enabled
by default in the image to absorb spikes. This is an estimate — lab proof decides.

### 4.3 Boot flow

```
MrChromebox UEFI (ESC → USB)
  → GRUB (UEFI, from hybrid ISO ESP)
    → kernel 6.12 + initramfs (live-boot)
      → squashfs root (read-only) + persistence overlay (ext4 partition, if present)
        → systemd → greetd (autologin user `s26`)
          → cage -s -- s26-session
            → s26-session: start PipeWire session, ensure waydroid-container,
              waydroid session start, waydroid show-full-ui (fullscreen takeover)
```

GRUB entries (see `config/boot/grub/grub.cfg`; full universal design in §10):

1. **S26 Private (kiosk)** — default; LUKS persistence (`persistence-label=persistence
   persistence-encryption=luks`), passphrase prompt at boot
2. **S26 Open (kiosk, no password)** — plain persistence (`persistence-label=s26open`);
   never prompts, never unlocks Private
3. **S26 Private / Open (safe graphics)** — `nomodeset` + `s26.graphics=safe`
   (software rendering forced for Waydroid)
4. **S26 Fallback desktop (Private)** — `s26.session=desktop`, labwc
5. **S26 No-persistence (fresh, unlocks nothing)** — boots without touching either volume

All entries carry `psi=1` and `console=tty0 console=ttyS0,115200` (lab serial contract).
There is no Fleex-specific entry: `s26-probe` applies the Fleex profile automatically on
DMI match, so a separate entry would boot the identical system.

Escape hatches inside the kiosk: cage runs with `-s` (VT switching enabled), so
Ctrl+Alt+F2 reaches a text console; `s26-session` also binds a documented exit chord
(Super+Escape is not available under cage — instead, holding the power button briefly or
switching VT and running `s26-fallback` starts labwc). The fallback desktop is a full
labwc session with foot terminal, file manager and NetworkManager applet equivalents
(`nm-connection-editor` is X11/GTK — we use `nmtui` in foot instead to stay light).

### 4.4 Persistence design (64 GB stick) — superseded by §10.3

The original single `/ union` persistence design is replaced by the two-version
tailored design in §10.3 (Private LUKS + Open plain + exFAT bridge, tailored
`persistence.conf`, volatile journal, zram-only swap). Stick setup is
`build/universal/make-stick.sh`; backup/restore is
`build/universal/s26-persistence-backup.sh`.

### 4.5 Image layout

ISO (hybrid, BIOS+UEFI):

```
/boot/grub/grub.cfg, grub modules, EFI/BOOT/BOOTX64.EFI
/live/vmlinuz, /live/initrd.img, /live/filesystem.squashfs
```

Squashfs root highlights:

```
/etc/waydroid-extra/images/system.img, vendor.img   (pre-seeded, offline init)
/var/lib/waydroid/                                   (initialised at build time)
/usr/share/s26/                                      (assets, props, build manifest)
/usr/local/bin/s26-session, s26-firstboot, s26-fallback, s26-sof-runtime-pm
/etc/greetd/config.toml                              (autologin → cage)
/etc/wireplumber/wireplumber.conf.d/51-s26-headroom.conf
/etc/systemd/system/s26-sof-runtime-pm.service, s26-firstboot.service
/etc/udev/hwdb.d/61-keyboard-chromebook.hwdb
/usr/share/alsa/ucm2/conf.d/sof-glkda7219max/        (vendored ChromeOS UCM, §5.2)
```

Waydroid is initialised **at build time** inside the chroot (`waydroid init -f` with the
pre-seeded images in `/etc/waydroid-extra/images/`), so first boot on Fleex needs no network
and no download. S26 props are applied to `/var/lib/waydroid/waydroid.cfg` `[properties]`
and `waydroid_base.prop` at build time, then re-asserted by `s26-firstboot` (idempotent).

## 5. Fleex hardware configuration

All of this is configuration to be lab-proven, not a claim that it works.

### 5.1 Graphics / display

- i915 with stock Mesa; UHD600 is well supported. `intel-media-va-driver` gives VA-API
  decode (WayDroid-ATV builds support VA-API video acceleration on Intel).
- Backlight: `intel_backlight` via `/sys/class/backlight`; `brightnessctl` + udev rule
  granting the `video` group write access; top-row brightness keys mapped via hwdb (§5.3)
  and handled in labwc; inside Android, brightness is Android's own slider (Waydroid passes
  through host backlight control on supported builds — lab-check item).
- No touchscreen: Waydroid pointer input is mouse/touchpad; A16-QPR2 maps two-finger
  touchpad gestures to swipes. `persist.waydroid.cursor_on_subsurface` left default;
  document in lab checklist.

### 5.2 Audio — SOF + ChromeOS UCM, vendored statically

The known-good community route for Octopus/Fleex audio is WeirdTreeThing's
`chromebook-linux-audio` (`./setup-audio`), which for Gemini Lake SOF boards:

1. installs SOF firmware/topologies (we get these from Debian's `firmware-sof-signed`),
2. clones `WeirdTreeThing/alsa-ucm-conf-cros` (branch `standalone`) and copies its `ucm2/`
   tree into `/usr/share/alsa/ucm2/` plus `overrides/` into `conf.d/`,
3. adds a WirePlumber rule setting `api.alsa.headroom = 2048` on ALSA nodes
   ("fixes instability and crashes on these DSPs"),
4. runs `alsactl init`.

**We vendor steps 2–3 statically at build time instead of running the script on the device:**
the build script clones `alsa-ucm-conf-cros` at a recorded commit, copies only the
`sof-glkda7219max` UCM profile (+ shared includes it references) into the image, applies the
`Syntax 7 → Syntax 6` downgrade if the target alsa-lib requires it (trixie's alsa-lib 1.2.14+
accepts Syntax 7 — the build checks and only downgrades when needed), and installs our own
headroom config. Rationale: reproducible, offline, auditable; the runtime script also warns
"Live USB sessions will not work" for its own flow — vendoring is the correct approach for a
live image. Debian trixie is on the script's officially-supported list, which is reassuring
for the UCM content itself.

Two more Octopus-specific fixes are baked in:

- **SOF runtime-PM freeze**: on BOBBA-class (same GLK DA7219+MAX98357A combo) machines,
  audio freezes after idle because SOF re-enables codec runtime PM during late component
  probe; an early udev rule is not enough. Our `s26-sof-runtime-pm.service` (oneshot,
  ordered before greetd) waits for the `sofglkda7219max` card to register, then writes `on`
  to `power/control` for the PCI audio controller (`0000:00:0e.0`) and the HDA codec device.
- **MAX98357A speaker safety**: this amp has no hardware volume limiter; excessive gain can
  damage speakers. The vendored UCM sets sane amp gains; additionally the image ships an
  `alsactl` state with Speaker at a conservative level and WirePlumber default sink volume
  capped via `api.alsa.headroom` config companion rule. Lab step: raise volume gradually
  and listen for distortion before trusting full range. Headphones (DA7219) are unaffected
  by the amp concern.

Driver selection: `snd-intel-dspcfg` must pick SOF (not legacy HDA) for `8086:3198`.
Debian's default for GLK is SOF; we pin it explicitly in
`/etc/modprobe.d/s26-audio.conf` (`options snd-intel-dspcfg dsp_driver=3`) so a future
default change cannot silently break audio. (AVS/`dsp_driver=4` is for Skylake/Kabylake/
Apollolake boards like chell — **not** Fleex; do not copy that.)

### 5.3 Keyboard — top row via hwdb

Chromebook top rows send F1–F10 scancodes; ChromeOS translates them in software. Under
Linux the fix is a udev hwdb entry mapping them to the printed actions (Back, Forward,
Refresh, Fullscreen, Overview, Brightness−/+, Mute, Volume−/+). The image vendors
`61-keyboard-chromebook.hwdb` (from the `chromebook-keyboard-hwdb` project, which extends
systemd's `60-keyboard.hwdb` following ChromeOS's own layouts; Octopus/Fleex uses layout 1).
Caveat recorded for the lab: the hwdb matching for built-in keyboards relies on the DMI
product-family (`pfa`) modalias added in Linux 7.0; on kernel 6.12 the match may need the
project's fallback entries. The build script therefore also installs a **keyd-style fallback
plan**: if `evtest` shows F-keys instead of actions on Fleex, `s26-firstboot` can enable a
`keyd` remap (Search+top-row = F1–F10, top-row = actions, Search+Backspace = Delete,
Search+arrows = Home/End/PgUp/PgDn). keyd is included in the image but disabled by default;
the lab decides which path Fleex needs. Search key maps to Super/Meta.

### 5.4 EC, battery, suspend, misc

- `cros_ec` family: Debian kernels ship `cros_ec`, `cros_ec_lpcs`, `cros_ec_keyb`,
  `cros_ec_typec`, `typec_displayport` as modules. `/etc/modules-load.d/s26-cros.conf`
  loads `cros_ec_typec` + `typec_displayport` (USB-C DisplayPort alt-mode does not always
  autoload) — harmless if absent.
- Battery: ACPI battery via `acpi`/`upower` (upower included for labwc battery display;
  Android reads host battery through Waydroid's power HAL passthrough — lab-check).
- Suspend: Gemini Lake Chromebooks under MrChromebox generally suspend to s2idle/S3
  depending on firmware tables; known quirk class is wake-on-lid and audio-after-resume.
  The image sets `HandleLidSwitch=suspend` and ships a resume hook that re-runs the SOF
  runtime-PM fix (`s26-sof-runtime-pm` also hooked to `post-resume` via systemd sleep hook).
  If suspend proves broken on Fleex, the documented fallback is `HandleLidSwitch=ignore`
  + screen blank — decided by lab results, not assumed.
- Touchpad: libinput defaults; if the Fleex touchpad needs a pressure quirk, the lab adds
  `/etc/libinput/local-overrides.quirks` (pattern documented in NOTES.md).
- Wi-Fi: AC9560 + `firmware-iwlwifi` + NetworkManager; regulatory domain left default
  (user sets country in fallback desktop if needed). Bluetooth via `bluez` (same card).

## 6. S26 identity props — safest subset

Applied via Waydroid's supported property mechanism (`/var/lib/waydroid/waydroid.cfg`
`[properties]` + `waydroid_base.prop`, applied with `waydroid upgrade --offline`), **not**
by editing `system.img` build.prop directly.

**Set (cosmetic identity, low risk):**

```
ro.product.brand=samsung
ro.product.manufacturer=samsung
ro.product.model=SM-S942B
ro.product.name=s26x
ro.product.device=s26x
ro.build.product=s26x
persist.waydroid.multi_windows=false
persist.waydroid.width=1920   (lab-tune to panel native; Fleex panels are typically 1366x768 or 1920x1080 — firstboot detects via wlr-randr and sets)
persist.waydroid.height=1080
```

**Deliberately NOT spoofed:**

- `ro.build.fingerprint` and the `ro.*.build.fingerprint` family, `ro.build.id`,
  security-patch levels, `ro.boot.*` verified-boot props. WayDroid-ATV already spoofs a
  Pixel Tablet fingerprint so Google sign-in does not demand Play certification; overriding
  it with a Samsung fingerprint would break that and gains nothing for S26 apps.
- Play Integrity cannot be passed by prop spoofing on modern Android: `MEETS_DEVICE_INTEGRITY`
  requires hardware-backed attestation with a locked bootloader and certified manufacturer
  image; a container on a Chromebook has neither. Any fingerprint spoof is at best cosmetic
  and at worst gets the fingerprint banned for spoofing. Banking/Wallet-grade apps will not
  work in Waydroid regardless — documented for the user, not worked around.
- Risks of even the cosmetic subset: a few apps gate features on `ro.product.model`
  (usually beneficial here — S26 apps expect a Samsung model); Play Store device filtering
  uses more than the model string, so VANILLA + direct APK install remains the reliable
  path. If an app misbehaves, `s26-firstboot --reset-props` restores WayDroid-ATV defaults.

The S26 media (wallpapers, sounds, fonts, bootanimation substitute) is copied read-only
from `S26_ASSETS_DIR` at build time into `/usr/share/s26/assets/` and pushed into Android
by firstboot (wallpaper via `cmd wallpaper` / settings, sounds to `/data/media` ringtone
dirs, fonts via overlay only if the S26 app pack requires it — font overlay into
`/system/fonts` via Waydroid overlay dir, never by remounting system.img rw).

## 7. Fallback routes assessed (brief)

- **BlissOS v20.2 DesktopAlpha** (bare-metal Android-x86, ~3.4 GB ISO, Android version
  unstated, public images paused): would own Fleex HALs directly, but SOF DA7219/MAX98357A
  audio in the Android-x86 kernel is unproven, and paused public images make it
  unmaintainable. Rejected as primary; noted as a curiosity if Waydroid fails lab.
- **CapivaOS** (LineageOS 24 bare-metal): same HAL-ownership argument, same unproven
  Fleex audio, plus a much smaller community. Rejected as primary.
- Route B (Linux host + Waydroid) keeps the proven Linux audio/graphics stack and confines
  Android risk to the container. **Route B stays primary.**

## 8. Known unknowns (lab must answer)

1. Does the A16-QPR2 bundled ARM translation run all ten spot-checked S26 APKs on UHD600
   at acceptable speed? (Coordinator lab-tests this first.)
2. Fleex panel native resolution + Waydroid display scaling at that resolution.
3. `sof-glkda7219max` UCM from `alsa-ucm-conf-cros` on trixie alsa-lib: speakers, headset
   jack detect, internal mic, HDMI audio — each separately.
4. MAX98357A safe gain ceiling on the 3100's speakers.
5. hwdb top-row matching on kernel 6.12 (DMI `pfa` modalias is a 7.0 feature) — keyd
   fallback may be needed.
6. Suspend/resume reliability + audio-after-resume on Fleex under MrChromebox.
7. Waydroid battery/backlight passthrough behaviour on this EC.
8. Real RAM headroom with Android 16 + S26 launcher on 4 GB; whether zram sizing needs
   tuning or the A15 fallback (lighter) is required.
9. Touchpad quirks (pressure range) under libinput.
10. Whether `waydroid init` at build time inside live-build's chroot completes cleanly
    (binder not available in chroot — init only writes config/images, container start is
    deferred to first boot; the build asserts the resulting `waydroid.cfg`).

## 9. Deliverables map

- `build-image.sh` — GH-runner build (Docker `debian:13`, live-build), `--check` static mode
- `config/` — every file the script installs, mirroring target paths
- `NOTES.md` — research findings with source URLs, decisions, blockers

## 10. Universal USB + dual-OS design (19 Dec 2026)

Requirements source: `S26-Universal-USB-Spec-19Dec2026.md` plus the user's locked
decisions of 19 Dec 07:39–07:40 WAT: LUKS-encrypted data by default; **two versions on
one stick** (S26 Private + S26 Open, separate apps/accounts/files, exFAT bridge only);
**Windows 11 stays internal permanently** (no internal-install phase). Honest tiers
apply throughout: Tier 1 Intel/AMD GPU + USB 3 + 8 GB+; Tier 2 hybrid/NVIDIA-software/
4 GB/USB 2; Tier 3 ARM/32-bit/USB-locked will not boot. Nothing here claims hardware
works; the lab proves live-mode Waydroid start, per-PC profiles and timings.

### 10.1 Universal boot

- Hybrid ISO: BIOS (`grub-pc`) + UEFI removable path. Secure Boot chain:
  `shim-signed` (Microsoft-signed shim) as `EFI/BOOT/BOOTX64.EFI`, Debian-signed
  `grub-efi-amd64-signed` GRUB alongside, Debian-signed kernel. live-build is invoked
  with `--uefi-secure-boot enable` and a binary package list guarantees the signed
  binaries; binary hook `070-s26-shim-check` verifies the ESP payload layout in the
  build log (lab boot proof is decisive).
- GRUB lives only on the stick and depends on no NVRAM entries (removable fallback
  path), so it survives Windows updates that rewrite NVRAM.
- Generic initramfs: `MODULES=most` (`/etc/initramfs-tools/conf.d/s26-generic.conf`)
  embeds storage/USB controller drivers for varied PCs. `cryptsetup` +
  `cryptsetup-initramfs` are installed so live-boot can unlock LUKS persistence in
  the initramfs; the services hook rebuilds the initramfs and warns if cryptsetup
  is absent from it.
- Kernel line keeps `psi=1` (Waydroid) and `console=ttyS0,115200` (lab serial).

### 10.2 Broad firmware

Universal set (dropped only under `FLEEX_ONLY=1`): `firmware-amd-graphics`,
`firmware-atheros`, `firmware-realtek`, `firmware-brcm80211`, `firmware-linux-nonfree`,
`amd64-microcode`, alongside `firmware-iwlwifi`, `firmware-sof-signed`,
`firmware-misc-nonfree`, `intel-microcode`. Graphics: Mesa Vulkan Intel+AMD via
`mesa-vulkan-drivers`; NVIDIA cards bind in-kernel `nouveau` and fall back to Mesa
llvmpipe / Waydroid SwiftShader software rendering (no `xserver-xorg-video-nouveau` —
irrelevant under Wayland; proprietary NVIDIA driver is not shipped). Audio: stock
kernel HDA/USB audio for generic PCs alongside the Fleex SOF/UCM setup (§5.2); the
SOF runtime-PM fix now exits immediately when the GLK controller (`8086:3198`) is
absent. Size delta and the retired internal-fit target: §4.2.

### 10.3 Two-version tailored persistence

Stick layout (default split, adjustable in `make-stick.sh`): ESP ~0.5 GB + core
ISO ~3 GB (as built), then **Private 28 GB** (LUKS2 → ext4 label `s26priv`),
**Open 20 GB** (ext4 label `s26open`), **Shared 8 GB** (exFAT label `S26-SHARED`).
Leftover space goes to Private. Setup confirms sizes, asks which version boots by
default (Private unless changed) and writes a `grubenv` (`s26_default`) onto
S26-SHARED; `grub.cfg` loads it via the exfat module and falls back to Private on
any failure (lab verifies the load_env path).

- Selection: live-boot `persistence-label=s26priv|s26open` picks the volume
  (supported in trixie live-boot, man live-boot(7)); both entries carry
  `persistence-media=removable-usb`; Private adds `persistence-encryption=luks`,
  Open omits it (never prompts, never unlocks Private). No-persistence entry
  unlocks nothing. Wrong-passphrase behaviour: cryptsetup re-prompts in the
  initramfs; abandoning the prompt leaves Private locked (boot without
  persistence or pick Open) — the stick is never bricked, and a wrong passphrase
  must never fall back to Open's data (lab isolation test).
- **Pivot rule:** if `persistence-label` selection proves unreliable in the lab
  (wrong volume mounted, cross-contamination, LUKS prompt on Open), do not ship
  it. Pivot to separate system partitions per version (two squashfs roots, one
  per version, selected by GRUB `live-media` path) or a full-install-to-USB
  two-root layout. Cross-contaminating profiles are never acceptable; the
  pivot keeps the same partition sizes and setup flow, only the boot selection
  mechanism changes.
- Tailored `persistence.conf` (both volumes): `/home union`, `/var/lib/waydroid union`,
  `/var/lib/s26 bind`, `/var/lib/bluetooth bind`,
  `/etc/NetworkManager/system-connections bind`. Deliberately NOT persisted:
  `/var/log` (journald `Storage=volatile` + caps), `/var/cache`, `/tmp`, `~/.cache`
  (tmpfs symlink via tmpfiles.d), apt state. Persistence volumes are remounted
  `noatime` by `s26-probe`. Swap is zram-only (`systemd-zram-generator`, zstd,
  `min(ram/2, 4096)` MB); no swap file/partition ever touches the stick.
- LUKS2 parameters (Private): AES-XTS 512-bit, SHA-512, argon2id
  `--iter-time 2000 --pbkdf-memory 262144 --pbkdf-parallel 2` — targets ~2–3 s unlock
  on Celeron-class CPUs with a 256 MB memory cap safe on 4 GB machines. The user sets
  the passphrase in the setup terminal (never via chat, never logged); setup generates
  a 24-character letters+digits recovery passphrase, adds it as a second slot, shows
  it once for offline storage, verifies both slots unlock (`--test-passphrase` +
  `luksDump` slot count ≥ 2) and refuses to finish otherwise.
- Isolation argument (lab must prove): Private and Open are separate filesystems;
  each boot mounts exactly one persistence volume; homes, Waydroid data, S26 state
  and NetworkManager connections are per-volume. P/S system apps exist in both
  (they ship in the read-only squashfs overlay) but their data, accounts and
  U-installed apps are fully separate. The only shared writable area is
  `S26-SHARED`. Lab isolation tests: plant marker files/accounts in Private, boot
  Open, prove absence + no passphrase prompt; and vice versa.
- Backup/restore: `s26-persistence-backup.sh`, per version (tar filename carries
  the volume label; restore refuses cross-version restores, unlocks Private first,
  verifies checksums, refuses non-S26 volumes). Private backups only while unlocked.

### 10.4 Per-PC adaptation (`s26-probe`)

Root oneshot before greetd, every boot. Fast path (seconds): render nodes + drivers
(`/dev/dri/renderD*`, sysfs `DRIVER`), Wi-Fi/BT/audio inventory (`lspci`/`lsusb`),
panel native mode (DRM sysfs preferred mode), RAM, boot-stick USB link speed
(sysfs `speed` / `lsusb -t`), internal NTFS detection (blkid only, no mount),
S26-SHARED bind into Android media. Writes `/var/lib/s26/profiles/<key>.json`
(key = SHA-256 of DMI vendor|product|board|serial, truncated; raw serial never
stored) and `/run/s26/env` for the kiosk/provisioning.

- Waydroid size from panel (`persist.waydroid.width/height`, refined by `wlr-randr`
  in-session). Hybrid laptops: integrated GPU pinned via `waydroid.cfg`
  `[waydroid] drm_device` (Waydroid's `getDriNode()` override; its auto-scan already
  skips the proprietary nvidia driver) and compositor pinned via `WLR_DRM_DEVICES`.
- NVIDIA-only / no accelerated node / safe-graphics entry: software-rendering
  profile — `[properties] ro.hardware.gralloc=default`, `ro.hardware.egl=swiftshader`;
  host compositor `WLR_RENDERER=pixman` + `LIBGL_ALWAYS_SOFTWARE=1`; console banner
  plus `Download/S26-SAFE-GRAPHICS.txt` inside Android.
- Fleex detection (DMI Dell/3100/Fleex/Octopus): Fleex profile — SOF runtime-PM
  service active, 1366×768 default when EDID is missing, top-row hwdb/keyd path
  unchanged (§5.3; keyd enable remains a lab decision).
- RTC: image treats RTC as UTC (`/etc/adjtime` UTC + `set-local-rtc 0`). Probe
  records `rtc_mode=utc-expected` and, on Windows-dual PCs, the note that Windows
  needs `RealTimeIsUniversal=1` via `DUALOS-WINDOWS-PREP.ps1` (S26 cannot read the
  Windows registry to verify). On non-dual PCs UTC RTC is standard Linux behaviour
  and does not shift the host clock beyond normal Linux semantics.

### 10.5 Stick speed classification

First boot per PC profile (skippable via `s26.nobench` kernel param or
`/var/lib/s26/skip-bench`): sequential write (256 MB `dd`, fsync) + small-file write
(200 × 4 KiB, fsync each) into a temp dir on the persistence volume, cleaned up
after. Hard caps (30 s + 20 s; service timeout 55 s) keep boot block < 60 s. Tier by
small-file MB/s: fast ≥ 10, medium 3–10, slow < 3 (typical flash drives: 0.5–2).
Stored in the profile; slow tier sets Android animation scales to 0.5, skips
aggressive pre-compile (dexopt stays on-demand; Android caches remain in `/data` on
persistence — unavoidable, hence the warning), and pushes
`Download/S26-SLOW-STICK.txt` once. No-persistence boots skip the benchmark
(tier `unknown-nopersist`) rather than measuring tmpfs.

### 10.6 S26 provisioning (bundle-driven)

Bundle contract (`S26_ASSET_BUNDLE` dir, or `S26_ASSET_BUNDLE_URL` +
`S26_ASSET_BUNDLE_SHA256` zip): `placement.json` (apps: package/apk/placement P|S|U,
optional `overlay_dir`), `apks/`, `framework/` (saiv.jar, samsungkeystoreutils.jar),
`permissions/` (privapp-permissions + feature + library XMLs), `media/audio/`,
`media/fonts/`, `media/bootanimation.zip` (landscape), `media/wallpapers/`.

- Build time: bundle copied to `/usr/share/s26/bundle`; `s26-stage-overlay` stages
  P → `overlay/system/priv-app/<dir>/`, S → `overlay/system/app/<dir>/`, jars →
  `overlay/system/framework/`, XMLs → `overlay/system/etc/permissions/`, sounds →
  `overlay/system/media/audio/`, fonts → `overlay/system/fonts/`, bootanimation →
  `overlay/system/media/bootanimation.zip` — all before first container start.
- Provider authority replacement: Samsung contacts/calendar providers must own the
  AOSP authorities (`com.android.contacts`, calendar) exactly once. Provider rows
  in `placement.json` must set `overlay_dir` to the AOSP priv-app directory
  (e.g. `ContactsProvider`, `CalendarProvider`) **and** `overlay_subdir:
  "priv-app"`, so overlayfs shadows the AOSP provider at its exact path instead
  of duplicating the authority from `system/app`. Lab verifies: no duplicate-provider
  crash in logcat, `dumpsys package` shows the Samsung provider owning the authority,
  Contacts/Calendar open. sharedUserId signing behaviour (Samsung cert vs platform
  shared uids) is a lab verdict, not assumed.
- Runtime (`s26-firstboot` → `s26-provision`): overlay re-staged if needed (covers
  first-boot init), props applied, session started, U rows installed via
  `waydroid app install` with `adb install -r -g` fallback; per-app
  `INSTALL OK/FAIL` in `/var/log/s26-provision.log` copied to persisted
  `/var/lib/s26/provision.log`. One UI Home set as HOME activity; wallpaper +
  ringtone best-effort. Each version provisions independently on its first boot.
- `FLEEX_ONLY=1` is retained only as a firmware-size variant; the internal-fit
  target it served is retired (§4.2).

### 10.7 Dual-OS coexistence (Windows internal, S26 USB)

- S26 and its tooling never write to internal disks: `make-stick.sh` refuses
  non-removable/non-USB devices, the running system's disk, and any device without
  the `S26LIVE` label; explicit device argument + typed confirmation required.
  GRUB installs only to the stick ESP (removable path).
- Shared bridge: `S26-SHARED` exFAT (default 8 GB) automounted at `/mnt/s26-shared`
  (systemd automount by label) and bind-mounted by `s26-probe` into
  `~/.local/share/waydroid/data/media/0/S26-Shared` so Android Files/Gallery see
  it; Windows sees a normal drive. Labelled not-private in setup output, the
  partition README, and the first-boot note.
- Windows NTFS: read-only, explicit action only — `s26-mount-windows-ro` (fallback
  desktop) lists NTFS partitions, refuses hibernated volumes (`ntfsfix -n`
  detection; Fast Startup danger documented in the first-boot note), mounts `ro`
  at `/mnt/windows-ro`. Never auto-mounted, never written.
- Boot styles (user pack carries steps): (a) ESC at the hare splash → Boot Menu →
  USB; (b) optional USB-first NVRAM order via MrChromebox Boot Manager (stick in =
  S26, out = Windows fallthrough; re-add entries there after Windows updates).
  The stick boots via the removable fallback path regardless of NVRAM.
- Windows-side prep is the main agent's `DUALOS-WINDOWS-PREP.ps1` (goal files):
  Fast Startup off, optional hibernation off, RTC UTC; run after the audio fix.
  Referenced here, not duplicated.

### 10.8 LAB_MODE contract

`LAB_MODE=1 OUTPUT=lab` only (build refuses any other combination; ISO named
`s26-lab-*`). Adds: `lab`/`lab` account with passwordless sudo, `openssh-server`,
`socat`, `/etc/s26-lab-mode`, `s26-lab-ready.service` (waits for kiosk + Android
`boot_completed`, forwards guest 5555 → container adb via socat, prints
`CB3100_READY` to `/dev/ttyS0`), adb TCP props (`persist.adb.tcp.port=5555`) applied
by firstboot in lab images, and `s26-lab-luks-setup` (ephemeral test volumes:
Private LUKS with documented lab-only passphrase `lab-test-only`, Open plain).
User images contain no lab account, no sshd, no passphrase. Lab contract
(`build/lab/LAB-PLAN.md`): UEFI boot, `console=ttyS0,115200`, `CB3100_READY`,
sshd 22 lab/lab, Waydroid ≥ 1.6.3, binder, kiosk 1366×768 default (QEMU profile;
probe falls back to 1366×768 when no EDID is present). Lab LUKS tests: correct
unlock, wrong-passphrase retry, Open/No-persistence boot without unlock, Private↔Open
isolation, reboot survival, unlock timing on the Fleex-class QEMU profile.

### 10.9 Size budget (planning estimates)

| Item | Installed | In ISO (squashfs) |
|---|---:|---:|
| Base system (pre-universal estimate) | ~4.9–5.4 GB | ~2.0–2.4 GB |
| Universal firmware delta | +120–180 MB | +60–90 MB |
| S26 bundle (741.85 MB APKs + ~110 MB media/jars) | +~850 MB | +~800 MB |
| **Universal total** | **~5.8–6.3 GB** | **~2.9–3.3 GB** |

Stick space after ISO (~3.3 GB): Private 28 + Open 20 + Shared 8 = 56 GB of the
64 GB stick, remainder to Private. Real numbers land in the build manifest after
the first runner build.
