# Dell Chromebook 3100 (Fleex) — Tab Base Image Design (Route B, Tab re-base)

Owner: Omotoso Omotayo Olawande. Phase: live-USB only. **No internal eMMC wipe in this phase.**
Nothing in this document claims hardware works on Fleex; lab proof is a separate step.

**Route A re-base (19 Dec 2026 08:35 WAT):** the Dell stick's Samsung layer is
Galaxy Tab S12 Ultra software (SM-X946B, firmware X946BXXS3AZL3, One UI 9 /
Android 17). S26 software is A56-only now. Everything already proven about the
host (Debian 13, WayDroid-ATV A16-QPR2 VANILLA, two ISO editions, universal
boot/firmware, tailored persistence, per-PC profiles, speed tiers, dual-OS
coexistence, DKMS binder, LAB_MODE guard) carries over; only the Samsung layer
and user-visible naming changed. Spec: `Tab-Universal-USB-Spec-19Dec2026.md`
(goal files), which supersedes the S26 stick spec. The Tab app set is the
coordinator's slim set (`TAB-SLIM-APP-SET.md`, lands with the firmware
harvest); this document covers the host/base side and the bundle interface.
Internal names (`s26-*` scripts and units, live user `s26`, `/var/lib/s26`,
`/usr/share/s26`, `/run/s26`, `S26_*` env vars) are retained deliberately to
avoid churn; everything user-visible says Tab.

## 1. Decision summary

| Item | Choice | Why |
|---|---|---|
| Host OS | Debian 13 "trixie", amd64, kernel 6.12 LTS (`linux-image-amd64`) | Stable, predictable kernel/firmware pairing; SOF + i915 + iwlwifi mature for Gemini Lake |
| Waydroid host pkg | `waydroid 1.6.3+ds-3~bpo13+1` from **trixie-backports** (pinned) | Meets the ≥1.6.3 requirement of the Android image; no third-party repo needed |
| Android image (primary) | **WayDroid-ATV regular build, LineageOS 23.2 / Android 16 QPR2 (SDK 36), VANILLA**, pinned `lineage-23.2-20260717` | Only ≥SDK35 option with a live OTA channel, fully-functional built-in ARM translation, and fully-functional Waydroid integration (see §3) |
| Android image (fallback track) | WayDroid-ATV Android 15 (LineageOS 22.2, SDK 35), manual zip | Kept selectable in the build script; poorer ARM translation + broken `waydroid app install` (adb only) |
| Official Waydroid images | **Rejected** | Official x86_64 channel is Android 13 / LineageOS 20 (SDK 33) — below the SDK 35 floor |
| GAPPS vs VANILLA | **VANILLA** | Tab/Samsung-style apps do not need Play services; smaller; no Play-certification friction; user may add a Google account later himself. See §3.3 |
| Build system | Debian `live-build`, hybrid ISO, built in a `debian:13` Docker container on a GitHub Actions runner | Declarative, reproducible; this VM has no docker/qemu/xorriso, so the script targets the runner and ships a local `--check` mode |
| Session | greetd autologin → cage (Wayland kiosk) → Waydroid fullscreen | Takeover-style Tab experience; VT switching kept (`cage -s`) so the user can always escape to a console |
| Fallback desktop | labwc (wlroots stacking compositor) + foot + pcmanfm-qt-free minimal set | Lightweight, same wlroots stack as cage; reachable from GRUB entry and from the kiosk escape key |
| Persistence | **Two ISO editions from one core** — `Tab-Private.iso` (LUKS2, ext4 label `tabpriv`) and `Tab-Open.iso` (plain ext4, label `tabopen`); the stick carries ONE edition at a time with one tailored persistence partition (~48 GB) plus an exFAT `TAB-SHARED` bridge (8 GB) | User pivot 19 Dec 2026 08:28 WAT (supersedes the 07:39 two-versions-on-one-stick design): install whichever edition he wants; Private passphrase at boot, Open readable by anyone holding the stick; switching = backup → write other ISO → setup → restore. Open is the first deliverable (Dell test), then Private. See §10 |
| Samsung layer | **Galaxy Tab S12 Ultra (SM-X946B, X946BXXS3AZL3)** apps via the coordinator's Tab bundle (slim set, `TAB-SLIM-APP-SET.md`); identity props SM-X946B (cosmetic only, §6) | Route A re-base 19 Dec 2026 08:35 WAT: S26 software is A56-only; the PC stick runs Tab software. Tab apps needing SDK 37 are excluded honestly (runtime is SDK 36) |
| Internal disk | **Never written.** Windows 11 stays on the internal 16 GB permanently; Tab is USB-only | User decision 19 Dec 2026 ("both OS"); internal-install phase retired. Stick tooling refuses internal devices (§10.7) |
| Universality | x86_64 UEFI (removable shim `BOOTX64.EFI`) + BIOS hybrid fallback; per-PC probe adapts GPU/display/Wi-Fi/audio; honest tiers, never "works perfectly on any PC" | Spec: `Tab-Universal-USB-Spec-19Dec2026.md` (goal files). Fleex remains the primary device and slowest tier |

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
Android 13, SDK 33. The Tab app floor is SDK 35, so official images cannot be the base.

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

**ARM translation is the deciding factor.** Samsung Tab APKs ship `lib/arm64-v8a`
only (the coordinator's Tab slim set — tablet One UI Home, Samsung Notes, DeX
components, Gallery, My Files, Weather, Calendar, Clock, Calculator and the
rest that pass SDK + x86_64 tests; see `TAB-SLIM-APP-SET.md`). The March 2026 A16-QPR2 notes said "Poor ARM support for
x86 builds, try my Android 14 build" — but the July 2026 release explicitly fixes this
("ARM translation layer is fully functional now"). A14 (SDK 34) is below the floor anyway.
So: **A16-QPR2 20260717 is the primary; A15 stays as a script-selectable fallback** in case
a specific Tab APK misbehaves on SDK 36. The coordinator lab-tests A16-QPR2 first; this
design follows that order.

### 3.3 VANILLA, not GAPPS

- Tab system apps (launcher, Gallery, keyboard, clock, etc.) do not depend on Google Play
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

Contingency (documented, not default): if lab testing shows a Tab APK still failing, the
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
| Tab assets | wallpapers/sounds/fonts/boot animation from the Tab bundle media (copied read-only at build) | ~50–150 MB |

**Universal delta (19 Dec 2026):** universal firmware set (AMD graphics, Atheros,
Realtek, Broadcom, `firmware-linux-nonfree`, `amd64-microcode`) ≈ +120–180 MB installed
(~+60–90 MB in squashfs); the Tab bundle (slim set; final size lands with the
coordinator's harvest — the retired S26 bundle measured 21 APKs, 741.85 MB, +
~110 MB media/jars) ≈ +850 MB installed as a planning figure, mostly
incompressible APK payload. **Revised estimate: installed system
~5.8–6.3 GB, squashfs ISO ~2.9–3.3 GB.** The old ≤6 GB internal-fit target is retired
(Windows keeps the internal disk; Tab is USB-only). `FLEEX_ONLY=1` remains only as a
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

GRUB entries (per edition: `config/boot/grub/grub-private.cfg` /
`grub-open.cfg`, selected at build time by `EDITION=private|open` and
installed into the ISO as `boot/grub/grub.cfg`; full design in §10.3).
Each ISO contains ONLY its own edition's entries:

| Entry | Private ISO | Open ISO |
|---|---|---|
| Default kiosk | **Tab Private (kiosk)** — `persistence persistence-encryption=luks persistence-label=tabpriv persistence-media=removable-usb`, passphrase prompt at boot | **Tab Open (kiosk, no password)** — `persistence persistence-label=tabopen persistence-media=removable-usb`, no encryption params anywhere |
| Safe graphics | Tab Private (safe graphics) — `nomodeset` + `s26.graphics=safe` | Tab Open (safe graphics) — same, Open params |
| Fallback desktop | Tab Fallback desktop (Private) — `s26.session=desktop`, labwc | Tab Fallback desktop (Open) — same, Open params |
| Fresh | Tab No-persistence (fresh, unlocks nothing) — no persistence params, `s26.fresh=1` | same |

All entries carry `psi=1`, `console=tty0 console=ttyS0,115200` (lab
serial contract), `username=s26` (internal live user, retained),
`hostname=tab-universal`, `s26.session=kiosk|desktop` and
`tab.version=private|open` (readers still accept legacy
`s26.version`). GRUB searches for its edition's ISO volume
label (`TAB-PRIVATE` / `TAB-OPEN`); the default entry is always the
edition's kiosk entry (no cross-edition default selection).
There is no Fleex-specific entry: `s26-probe` applies the Fleex profile automatically on
DMI match, so a separate entry would boot the identical system.

Escape hatches inside the kiosk: cage runs with `-s` (VT switching enabled), so
Ctrl+Alt+F2 reaches a text console; `s26-session` also binds a documented exit chord
(Super+Escape is not available under cage — instead, holding the power button briefly or
switching VT and running `s26-fallback` starts labwc). The fallback desktop is a full
labwc session with foot terminal, file manager and NetworkManager applet equivalents
(`nm-connection-editor` is X11/GTK — we use `nmtui` in foot instead to stay light).

### 4.4 Persistence design (64 GB stick) — superseded by §10.3

The original single `/ union` persistence design is replaced by the
two-edition tailored design in §10.3 (one persistence partition per
edition — Private LUKS or Open plain — plus exFAT bridge, tailored
`persistence.conf`, volatile journal, zram-only swap). Stick setup is
`build/universal/make-stick.sh`; backup/restore (including
cross-edition migration) is `build/universal/s26-persistence-backup.sh`.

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
and no download. Tab props (`tab.props`) are applied to
`/var/lib/waydroid/waydroid.cfg` `[properties]` and `waydroid_base.prop` at
build time, then re-asserted by `s26-firstboot` (idempotent).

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

## 6. Tab identity props — safest subset

Applied via Waydroid's supported property mechanism (`/var/lib/waydroid/waydroid.cfg`
`[properties]` + `waydroid_base.prop`, applied with `waydroid upgrade --offline`), **not**
by editing `system.img` build.prop directly. The props live in
`config/usr/share/s26/tab.props` (internal `s26` directory name retained).

**Set (cosmetic identity, low risk) — Galaxy Tab S12 Ultra:**

```
ro.product.brand=samsung
ro.product.manufacturer=samsung
ro.product.model=SM-X946B
ro.product.name=x946b        # TODO(coordinator): confirm Tab device codename
ro.product.device=x946b      # from harvested build.prop; tab.props is the
ro.build.product=x946b       # single place that carries the placeholder
ro.sf.lcd_density=160        # tablet smallest-width at 1366x768 (see below)
persist.waydroid.multi_windows=false
persist.waydroid.width=1920   (lab-tune to panel native; Fleex panels are typically 1366x768 or 1920x1080 — firstboot detects via wlr-randr and sets)
persist.waydroid.height=1080
```

**Tablet layout + DeX honesty:**

- Density 160 dpi puts the 1366×768 panel at smallest-width 768dp
  (≥ 600dp = tablet UI); at 240 dpi it would be 512dp and Tab apps would
  fall back to phone layouts. `tab.props` sets `ro.sf.lcd_density=160`;
  `s26-provision` re-asserts `wm density 160` best-effort. Lab verifies
  per-app tablet behaviour.
- Host multi-window stays off (`persist.waydroid.multi_windows=false`):
  cage is a single-client kiosk compositor, and `show-full-ui` is the
  takeover path. DeX-style resizable windows are enabled **inside
  Android** instead: `s26-provision` sets `enable_freeform_support`,
  `force_resizable_activities` and `enable_non_resizable_multi_window`
  (all best-effort, logged). Real Samsung DeX depends on Samsung
  framework services that do not exist in WayDroid-ATV; it is **not
  faked** — freeform behaviour is lab-verified-or-not, and the first-boot
  notes say so plainly.
- S Pen: no S Pen hardware exists on this PC class. Samsung Notes and
  other Tab apps receive mouse/touchpad input only; pen-only features
  stay unavailable and are not emulated (stated in the edition notes).
- No phone dialer/SMS: the Tab has none; calls and texts stay on the
  user's A56. Knox, Secure Folder, Samsung Pay and Galaxy AI silicon
  features cannot work on Intel hardware — same honest list as before.

**Deliberately NOT spoofed:**

- `ro.build.fingerprint` and the `ro.*.build.fingerprint` family, `ro.build.id`,
  security-patch levels, `ro.boot.*` verified-boot props. WayDroid-ATV already spoofs a
  Pixel Tablet fingerprint so Google sign-in does not demand Play certification; overriding
  it with a Samsung fingerprint would break that and gains nothing for Tab apps.
- Play Integrity cannot be passed by prop spoofing on modern Android: `MEETS_DEVICE_INTEGRITY`
  requires hardware-backed attestation with a locked bootloader and certified manufacturer
  image; a container on a Chromebook has neither. Any fingerprint spoof is at best cosmetic
  and at worst gets the fingerprint banned for spoofing. Banking/Wallet-grade apps will not
  work in Waydroid regardless — documented for the user, not worked around.
- Risks of even the cosmetic subset: a few apps gate features on `ro.product.model`
  (usually beneficial here — Tab apps expect a Samsung tablet model); Play Store device filtering
  uses more than the model string, so VANILLA + direct APK install remains the reliable
  path. If an app misbehaves, `s26-firstboot --reset-props` restores WayDroid-ATV defaults.

The Tab media (wallpapers, sounds, fonts, and the 1366×768 landscape
boot animation generated from Tab wallpaper) arrives in the Tab bundle's
`media/` and is staged by `s26-stage-overlay` — bootanimation to
`overlay/system/media/bootanimation.zip`, sounds to
`overlay/system/media/audio/`, fonts to `overlay/system/fonts/` — never by
remounting system.img rw. Wallpaper is also pushed by provisioning
(`cmd wallpaper`, best-effort).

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

1. Does the A16-QPR2 bundled ARM translation run the Tab slim set on UHD600
   at acceptable speed? (Coordinator lab-tests this first.) Which Tab apps
   need SDK 37 and are therefore excluded from the slim set?
1b. DeX/freeform: do the freeform settings produce usable resizable windows
   in the Tab launcher/apps at 1366×768, and do Tab apps pick tablet
   layouts at density 160? (Samsung DeX proper is not expected — §6.)
2. Fleex panel native resolution + Waydroid display scaling at that resolution.
3. `sof-glkda7219max` UCM from `alsa-ucm-conf-cros` on trixie alsa-lib: speakers, headset
   jack detect, internal mic, HDMI audio — each separately.
4. MAX98357A safe gain ceiling on the 3100's speakers.
5. hwdb top-row matching on kernel 6.12 (DMI `pfa` modalias is a 7.0 feature) — keyd
   fallback may be needed.
6. Suspend/resume reliability + audio-after-resume on Fleex under MrChromebox.
7. Waydroid battery/backlight passthrough behaviour on this EC.
8. Real RAM headroom with Android 16 + Tab launcher on 4 GB; whether zram sizing needs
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

Requirements source: `Tab-Universal-USB-Spec-19Dec2026.md` (which
supersedes the S26 stick spec) plus the user's decisions of 19 Dec 2026:
**two ISO editions from one core** — `Tab-Private.iso` (LUKS,
passphrase at boot) and `Tab-Open.iso` (no password) — install
whichever he wants, one edition on the stick at a time;
**Windows 11 stays internal permanently** (no internal-install
phase). **Pivot history:** the 07:39 design put two persistence
partitions (Private 28 GB + Open 20 GB) on one stick behind one
dual-entry GRUB menu; the user corrected this at 08:28 — "both"
means two different ISO versions he can install whichever he wants —
and at 08:29 chose **Open as the first deliverable** (Dell hardware
test with test accounts only, then switch to Private). The
two-partition design is retired; §10.3 describes the edition design
that replaced it. **S26→Tab history:** at 08:35 WAT the user split the
software targets — S26 software for the A56, Tab software for his PCs
(Route A) — so the stick was re-based to SM-X946B: editions renamed
(`Tab-Private.iso`/`Tab-Open.iso`, labels `tabpriv`/`tabopen`, volumes
`TAB-PRIVATE`/`TAB-OPEN`), `s26.version` became `tab.version` (legacy
param still accepted by readers), hostname became `tab-universal`,
identity became SM-X946B (`tab.props`), and the shared bridge became
`TAB-SHARED`. Tooling recognises legacy S26 labels only to refuse old
S26 ISOs with rewrite guidance and to migrate old data forward. Honest tiers apply throughout: Tier 1 Intel/AMD
GPU + USB 3 + 8 GB+; Tier 2 hybrid/NVIDIA-software/4 GB/USB 2;
Tier 3 ARM/32-bit/USB-locked will not boot. Nothing here claims
hardware works; the lab proves live-mode Waydroid start, per-PC
profiles, per-edition persistence behaviour and timings. The user's
sequence (Windows audio Steps 1–5, USB speed check, then the Open
live test) is external to this build; nothing in the build assumes
those steps are skipped.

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

### 10.3 Two ISO editions, one tailored persistence partition each

The build produces two ISOs from the same core, selected by the
required `EDITION=private|open` build variable (no silent default —
the editions differ in whether user data is encrypted, so guessing
would be a safety bug; `--check` refuses a missing/invalid edition):

| | `Tab-Private.iso` | `Tab-Open.iso` |
|---|---|---|
| ISO volume label | `TAB-PRIVATE` | `TAB-OPEN` |
| Lab build name | `Tab-Private-lab.iso` | `Tab-Open-lab.iso` |
| GRUB source | `config/boot/grub/grub-private.cfg` | `config/boot/grub/grub-open.cfg` |
| Default entry | Tab Private (kiosk) | Tab Open (kiosk, no password) |
| Persistence params | `persistence persistence-encryption=luks persistence-label=tabpriv persistence-media=removable-usb` | `persistence persistence-label=tabopen persistence-media=removable-usb` (no encryption params anywhere) |
| Persistence partition | LUKS2 → ext4 label `tabpriv` | plain ext4 label `tabopen` |
| First-boot note | passphrase + recovery passphrase | test accounts only; anyone with the stick can read Open |
| Role | daily use, real accounts | first deliverable: Dell hardware/app test |

Both ISOs share the core system, apps, universal drivers, safe-
graphics entry, fallback desktop and a no-persistence fresh entry
(unlocks nothing; carries `tab.version=<edition> s26.fresh=1` so the
edition is still known). The edition is also baked into the image
(`/usr/share/s26/edition`, `TAB_EDITION`/`S26_EDITION` in
`/etc/default/s26`) and recorded in the build manifest; `s26-probe`
cross-checks the baked edition against `tab.version` on the command
line (legacy `s26.version` still accepted) and records any
mismatch in the per-PC profile. live-build's `--bootappend-live` is
generated from the same edition variables as the GRUB file, so the
BIOS path cannot drift from the UEFI menu.

Stick layout per edition (64 GB stick): ESP ~0.5 GB + core ISO ~3 GB
(as built), then **one persistence partition using nearly all free
space (~48 GB)** and **Shared 8 GB** (exFAT label `TAB-SHARED`,
`--shared-gb` adjustable 0/4–16). No split decision: the installed
edition gets the space. `make-stick.sh` reads the edition from the
stick's ISO label and refuses any mismatch with `--edition`/`--iso`
(including verifying `--iso` against its `.sha256` sidecar when
present), refuses internal/non-removable devices and unknown
partitions, and requires typed device-name + `ERASE` confirmations.

- **Switching editions:** back up (`s26-persistence-backup.sh`) →
  write the other ISO → run its `make-stick.sh` → restore. Setup
  ALWAYS recreates persistence cleanly: any existing `tabpriv`/
  `tabopen`/LUKS partition (or a legacy `s26priv`/`s26open` one from
  a pre-Tab stick) is removed (explicit warning + typed
  confirmation), and final verification requires exactly one
  persistence partition of the target edition and no orphan from the
  other or from the legacy labels. If an existing `TAB-SHARED`
  partition is still present (a legacy `S26-SHARED` is recognised and
  its label updated to `TAB-SHARED` when kept),
  setup asks keep-shared-files (preserve partition content; only its
  README is refreshed and any stale `grubenv` from the retired
  design is removed) vs recreate. Writing an ISO with dd/Rufus
  replaces the partition table, so shared files survive a switch
  only when the partition is still present or were copied off first
  — setup wording states this plainly.
- **Wrong-passphrase behaviour (Private):** cryptsetup re-prompts in
  the initramfs; abandoning the prompt leaves Private locked (boot
  the fresh entry instead) — the stick is never bricked, and a wrong
  passphrase must never fall back to readable data (lab proof).
  Open has no prompt and no LUKS params, so it cannot unlock a
  Private volume even if one were present — and setup guarantees
  none is.
- **Isolation argument (lab must prove):** isolation is now
  structural — a Private ISO contains no Open entries or params and
  vice versa (`--check` fails on any cross-edition contamination),
  and setup leaves exactly one persistence partition. Lab proofs per
  edition: Private unlocks with the correct passphrase, wrong
  passphrases never unlock, data unreadable offline without the
  passphrase; Open boots with no prompt; both pass the same Tab app
  matrix and persistence-across-reboot tests; the Open→Private
  backup/restore migration is a required proof (it is the user's
  planned path after the Dell test).
- Tailored `persistence.conf` (both editions): `/home union`,
  `/var/lib/waydroid union`, `/var/lib/s26 bind`,
  `/var/lib/bluetooth bind`,
  `/etc/NetworkManager/system-connections bind`. Deliberately NOT
  persisted: `/var/log` (journald `Storage=volatile` + caps),
  `/var/cache`, `/tmp`, `~/.cache` (tmpfs symlink via tmpfiles.d),
  apt state. Persistence volumes are remounted `noatime` by
  `s26-probe`. Swap is zram-only (`systemd-zram-generator`, zstd,
  `min(ram/2, 4096)` MB); no swap file/partition ever touches the
  stick.
- LUKS2 parameters (Private): AES-XTS 512-bit, SHA-512, argon2id
  `--iter-time 2000 --pbkdf-memory 262144 --pbkdf-parallel 2` —
  targets ~2–3 s unlock on Celeron-class CPUs with a 256 MB memory
  cap safe on 4 GB machines. The user sets the passphrase in the
  setup terminal (never via chat, never logged); setup generates a
  24-character letters+digits recovery passphrase, adds it as a
  second slot, shows it once for offline storage, verifies both
  slots unlock (`--test-passphrase` + `luksDump` slot count ≥ 2),
  and refuses to finish until the user types the recovery
  passphrase back correctly.
- Backup/restore: `s26-persistence-backup.sh` detects the edition by
  volume label (`tabpriv`/`tabopen`; legacy `s26priv`/`s26open`
  volumes can still be backed up so their data migrates into Tab, but
  restore targets must be Tab volumes). Private backups only while
  unlocked. The backup format (`tab-persistence-*.tar` + sha256
  manifests + edition metadata; legacy `s26-persistence-*.tar`
  backups restore too) is edition-agnostic, so restore works into
  either edition:
  Open→Private migration encrypts at rest; Private→Open requires an
  extra explicit `MAKE-OPEN` confirmation that the data becomes
  readable. Restore refuses non-Tab volumes, checksum failures, and
  overwriting the running system's persistence volume (restore from
  the fresh entry). After a migration restore, the target edition's
  first-boot note is shown once even though provisioning markers
  carried over (per-edition note markers in `s26-firstboot`/
  `s26-provision`).

### 10.4 Per-PC adaptation (`s26-probe`)

Root oneshot before greetd, every boot. Fast path (seconds): render nodes + drivers
(`/dev/dri/renderD*`, sysfs `DRIVER`), Wi-Fi/BT/audio inventory (`lspci`/`lsusb`),
panel native mode (DRM sysfs preferred mode), RAM, boot-stick USB link speed
(sysfs `speed` / `lsusb -t`), internal NTFS detection (blkid only, no mount),
TAB-SHARED bind into Android media (legacy `S26-SHARED` mounted via
fallback). Writes `/var/lib/s26/profiles/<key>.json`
(key = SHA-256 of DMI vendor|product|board|serial, truncated; raw serial never
stored) and `/run/s26/env` for the kiosk/provisioning.

- Waydroid size from panel (`persist.waydroid.width/height`, refined by `wlr-randr`
  in-session). Hybrid laptops: integrated GPU pinned via `waydroid.cfg`
  `[waydroid] drm_device` (Waydroid's `getDriNode()` override; its auto-scan already
  skips the proprietary nvidia driver) and compositor pinned via `WLR_DRM_DEVICES`.
- NVIDIA-only / no accelerated node / safe-graphics entry: software-rendering
  profile — `[properties] ro.hardware.gralloc=default`, `ro.hardware.egl=swiftshader`;
  host compositor `WLR_RENDERER=pixman` + `LIBGL_ALWAYS_SOFTWARE=1`; console banner
  plus `Download/TAB-SAFE-GRAPHICS.txt` inside Android.
- Fleex detection (DMI Dell/3100/Fleex/Octopus): Fleex profile — SOF runtime-PM
  service active, 1366×768 default when EDID is missing, top-row hwdb/keyd path
  unchanged (§5.3; keyd enable remains a lab decision).
- RTC: image treats RTC as UTC (`/etc/adjtime` UTC + `set-local-rtc 0`). Probe
  records `rtc_mode=utc-expected` and, on Windows-dual PCs, the note that Windows
  needs `RealTimeIsUniversal=1` via `DUALOS-WINDOWS-PREP.ps1` (Tab cannot read the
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
`Download/TAB-SLOW-STICK.txt` once. No-persistence boots skip the benchmark
(tier `unknown-nopersist`) rather than measuring tmpfs.

### 10.6 Tab provisioning (bundle-driven)

Bundle contract (`ASSET_BUNDLE` dir, or `ASSET_BUNDLE_URL` +
`ASSET_BUNDLE_SHA256` zip; `S26_ASSET_BUNDLE*` still accepted as
fallbacks): `placement.json` (apps: package/apk/placement P|S|U,
optional `overlay_dir`, optional `"home": true` on the launcher row),
`apks/`, `framework/` (saiv.jar, samsungkeystoreutils.jar),
`permissions/` (privapp-permissions + feature + library XMLs), `media/audio/`,
`media/fonts/`, `media/bootanimation.zip` (Tab 1366×768 landscape,
generated by the coordinator from Tab wallpaper), `media/wallpapers/`.
The bundle layout is unchanged from the S26 era — `placement.json`
drives P/S/U — so the Tab harvest drops into the same interface.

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
  `/var/lib/s26/provision.log`. HOME is set without hardcoding a
  launcher: a `placement.json` row flagged `"home": true` wins, else
  `TAB_HOME_PACKAGE` (`/etc/default/s26`, default
  `com.sec.android.app.launcher` — coordinator confirms the Tab One UI
  Home package from the harvest; that one line is the place to change
  it), applied via the HOME role manager with a resolved-component
  fallback. Tablet density 160 and the freeform settings (§6) are
  applied here, best-effort and logged. Wallpaper + ringtone
  best-effort. Each edition provisions independently on its
  first boot; `tab.version` from the command line drives the
  edition note (Private: passphrase/recovery; Open: test accounts
  only, anyone with the stick can read it, switch to Private before
  real accounts), shown once per edition even after a cross-edition
  restore. Per-PC profile and benchmark behaviour are unchanged by
  edition.
- `FLEEX_ONLY=1` is retained only as a firmware-size variant; the internal-fit
  target it served is retired (§4.2).

### 10.7 Dual-OS coexistence (Windows internal, Tab USB)

- Tab and its tooling never write to internal disks: `make-stick.sh` refuses
  non-removable/non-USB devices, the running system's disk, any device without
  exactly one edition label (`TAB-PRIVATE` / `TAB-OPEN`; the retired `S26LIVE`
  combined image and old S26 edition ISOs are refused with rewrite
  guidance), edition mismatches, and
  unknown partitions; explicit device argument + typed device-name and `ERASE`
  confirmations required. GRUB installs only to the stick ESP (removable path).
  Setup prompts and next-steps text follow the user's Dell test checklist
  (stick in USB-A, ESC at the rabbit splash, shutdown before removal,
  Works/Fails/Partly report) and his chosen order (audio Steps 1–5 and USB
  speed check before judging sound/speed) without assuming those external
  steps are skipped.
- Shared bridge: `TAB-SHARED` exFAT (default 8 GB) automounted at `/mnt/s26-shared`
  (systemd automount by label; legacy `S26-SHARED` mounted via probe
  fallback) and bind-mounted by `s26-probe` into
  `~/.local/share/waydroid/data/media/0/Tab-Shared` so Android Files/Gallery see
  it; Windows sees a normal drive. Labelled not-private in setup output, the
  partition README, and the first-boot note.
- Windows NTFS: read-only, explicit action only — `s26-mount-windows-ro` (fallback
  desktop) lists NTFS partitions, refuses hibernated volumes (`ntfsfix -n`
  detection; Fast Startup danger documented in the first-boot note), mounts `ro`
  at `/mnt/windows-ro`. Never auto-mounted, never written.
- Boot styles (user pack carries steps): (a) ESC at the hare splash → Boot Menu →
  USB; (b) optional USB-first NVRAM order via MrChromebox Boot Manager (stick in =
  Tab, out = Windows fallthrough; re-add entries there after Windows updates).
  The stick boots via the removable fallback path regardless of NVRAM.
- Windows-side prep is the main agent's `DUALOS-WINDOWS-PREP.ps1` (goal files):
  Fast Startup off, optional hibernation off, RTC UTC; run after the audio fix.
  Referenced here, not duplicated.

### 10.8 LAB_MODE contract

`LAB_MODE=1 OUTPUT=lab` only, with `EDITION=private|open` still
required (build refuses any other combination; ISOs named
`Tab-Private-lab.iso` / `Tab-Open-lab.iso`). The LAB_MODE contract is
otherwise unchanged. Adds: `lab`/`lab` account with passwordless
sudo, `openssh-server`, `socat`, `/etc/s26-lab-mode`,
`s26-lab-ready.service` (waits for kiosk + Android `boot_completed`,
forwards guest 5555 → container adb via socat, prints
`CB3100_READY` to `/dev/ttyS0`), adb TCP props
(`persist.adb.tcp.port=5555`) applied by firstboot in lab images,
and `s26-lab-luks-setup` adapted per edition: on a Private lab ISO
it creates the LUKS test volume (documented lab-only passphrase
`lab-test-only`); on an Open lab ISO it creates the plain test
volume; the other edition's mode is refused, mirroring the user
ISOs. User images contain no lab account, no sshd, no passphrase.
Lab contract (`build/lab/LAB-PLAN.md`): UEFI boot,
`console=ttyS0,115200`, `CB3100_READY`, sshd 22 lab/lab, Waydroid
≥ 1.6.3, binder, kiosk 1366×768 default (QEMU profile; probe falls
back to 1366×768 when no EDID is present). Per-edition lab proofs:
Private correct unlock, wrong-passphrase never unlocks / no readable
fallback, offline unreadability, reboot survival, unlock timing on
the Fleex-class QEMU profile; Open boots with no prompt; both
editions pass the same app matrix; Open→Private backup/restore
migration (and Private→Open with its warning) proven end to end.

### 10.9 Size budget (planning estimates)

| Item | Installed | In ISO (squashfs) |
|---|---:|---:|
| Base system (pre-universal estimate) | ~4.9–5.4 GB | ~2.0–2.4 GB |
| Universal firmware delta | +120–180 MB | +60–90 MB |
| Tab bundle (slim set; size lands with harvest — planning figure) | +~850 MB | +~800 MB |
| **Universal total** | **~5.8–6.3 GB** | **~2.9–3.3 GB** |

Stick space per edition (64 GB stick): ESP ~0.5 GB + core ISO ~3 GB
+ persistence ~48 GB (nearly all free space) + Shared 8 GB. Both
editions have the same core size; only stick setup differs. Real
numbers land in the build manifest after the first runner build.

### 10.10 Update watch (Tab firmware)

- Update source: Galaxy Tab S12 Ultra firmware builds `X946BXXS*`
  (SM-X946B). Base build for this re-base: `X946BXXS3AZL3`.
- Samsung OTA cannot reach Intel hardware directly — there is no
  on-device Samsung update path on this stick. Updates are a
  **Muse-maintained rebuild watch (weekly)**: watch for new
  `X946BXXS*` builds, re-harvest the slim set, re-run the lab app
  matrix and per-edition proofs, and only then deliver a rebuilt ISO
  pair. The build manifest records `samsung_layer` and
  `update_watch` lines so any ISO states its base build.
- Host updates stay on the Debian/WayDroid-ATV channels already in
  the design (Waydroid OTA for the Android images; Debian security
  updates via rebuilt ISOs — the live system does not self-update
  its squashfs).
- Open TODOs from the re-base, each with a single place to change:
  Tab device codename (`tab.props`, placeholder `x946b`) and Tab
  launcher package (`TAB_HOME_PACKAGE` in `/etc/default/s26`) —
  both confirmed by the coordinator from the harvested firmware.
