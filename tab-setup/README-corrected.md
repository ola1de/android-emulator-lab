# Galaxy Tab S12 Ultra on your laptop

> Corrected 21 Dec 2026. This page replaces the README inside the pack
> zip, which carried two stale lines from before the final test runs:
> the zip name said 19Dec (the real file is 21Dec) and the app list
> named Samsung Notes and Browser (not inside the pack — see below).
> The pack itself is unchanged and its SHA256 stands.

This pack runs a Galaxy Tab S12 Ultra on your HP ProBook. Inside is a real
Android 17 system wearing genuine Galaxy Tab S12 Ultra (SM-X946B) software taken
from the official Tab firmware (build X946BXXS3AZL3). Screenshot-verified
working: One UI Home, Samsung Settings (About tablet shows SM-X946B,
Software information shows One UI 9.0 / Android 17), Gallery, My Files,
Contacts, Phone, Calendar, Clock, Calculator, Voice Recorder, Tips and
Sketchbook, with Tab fonts, wallpapers, sounds and boot screen. Camera
opens; its live preview uses your ProBook webcam (proved on your laptop,
not in the test lab). Galaxy Store and Bixby stop at Samsung-account
screens until you sign in. Samsung Notes, Samsung Internet and OneConnect
are **not** in this pack — Samsung does not ship them inside the Tab or
S26 firmware at all (verified by firmware package scans), so their
absence is expected, not a broken install.
DeX desktop windowing is native to the Tab software: in desktop mode apps
open in real windows you can move and resize, like on the tablet itself.

It is a tablet that lives inside a window on your laptop. Your real Galaxy A56
is not touched in any way.

## Before you start — run the preflight first (2 minutes, changes nothing)

Run **0-PREFLIGHT.bat** from the Install Day-1 add-on before anything else.
It only reads your laptop — it installs nothing and changes no settings.
It checks virtualisation, Windows Hypervisor Platform, free disk space,
memory, webcam and microphone, verifies the pack download if it finds it,
and writes **Tab-Preflight-Report.txt** beside itself. Send that report
(or a photo of the window) before setup: every line ends PASS, TIGHT or
STOP with the exact fix for anything that is not PASS.

Disk space, measured from the real pack: the zip is 4.7 GB, it unzips to
about 13.5 GB, and the Tab's storage grows as you use it (two devices,
16 GB each at most). A future Samsung update also keeps the previous
image for rollback. Practical rule: **35 GB free or more is comfortable,
22–35 GB is tight but workable, under 22 GB stop and free space first.**
Install into a short path such as `C:\TabS12`.

## The two checks the preflight may ask you to fix

### Check 1: Virtualisation in the BIOS (one time only)

1. Restart the laptop and press **F10** repeatedly as it starts (HP BIOS setup).
2. Go to **Advanced → System Options** (on some models: **Security → System Security**).
3. Make sure **Virtualization Technology (VT-x)** is **Enabled**.
4. Press **F10** to save and exit. Let Windows start normally.

### Check 2: Windows Hypervisor Platform

1. Press the Windows key, type **Turn Windows features on or off**, press Enter.
2. Tick **Windows Hypervisor Platform**.
3. Click OK and restart if Windows asks.

If both are already on, skip straight to setup.

## Setup (one time only)

1. Unzip `Tab-S12-Ultra-Laptop-Pack-21Dec2026.zip` into `C:\TabS12` (see the
   disk-space rule above). Do not run anything from inside the zip.
   Before unzipping, you can verify the download: open PowerShell in the
   folder holding the zip and run the hash command in the Install Day-1
   walkthrough — it must match
   `17ffbbfac0002d76d21520964de3b3af5fc32b27b09c4da298aa7427999fec3f`.
2. Open the folder and double-click **1-SETUP.bat**.
3. A Tab window opens. Setup runs five stages and boots the Tab twice
   (desktop mode, then tablet mode). The first starts take a few minutes
   each — leave every window open and wait until the setup window says
   **"Setup complete"**. If one stage shows no progress for more than
   about 12 minutes, do not keep waiting: take a photo of both windows
   and send it — that state is diagnosable, and re-running setup after a
   fix is safe.
4. Close the Tab window.

That is all. Setup only ever needs to run once.

## Daily use

- **Tab-Tablet.bat** — opens the Tab as a tablet (2560x1600, landscape).
- **Tab-Desktop.bat** — opens it as a wide desktop (DeX, 1920x1080 — your
  ProBook's screen). Apps open in
  windows you can move and resize; use the taskbar at the bottom to switch.
- To switch the phone off, just close its window. Everything you did is saved
  and will still be there next time (your apps and files live in the `avd`
  folder inside this pack — keep the folder and your Tab keeps its memory).
- **RESET.bat** — wipes the laptop Tab desktop back to a clean first boot. Use it only
  if something gets stuck. It never affects your real phone.

## Takeover mode — the Tab takes the whole screen

**Tab-Takeover.bat** (tablet shape) and **Tab-Desktop-Takeover.bat** (wide
desktop) hand the entire laptop screen to the Tab until you exit: the Tab
runs fullscreen, the Windows taskbar hides, and the laptop stays awake.
When you exit, the taskbar and your power settings are restored exactly as
they were — nothing is changed permanently.

In takeover, the Windows key belongs to the Tab, not to Windows:

| Key | In takeover |
|---|---|
| Windows key | Tab app drawer / search |
| Windows + Tab | Tab recent apps |
| Windows + D | Tab home screen |
| Windows + E | Tab My Files |
| Alt + Tab | Tab recent apps |
| **Ctrl + Alt + Q** | **Exit takeover** — back to Windows, everything restored |
| Alt + F4, or the emulator toolbar close button | Also exits |
| Ctrl + Alt + Del | Windows always keeps this one — it opens Task Manager. It is the ultimate escape hatch and cannot be blocked by any app. |

The takeover keyboard helper (`takeover-helper.ps1`) runs only while the
Tab is in takeover and stops when the Tab closes. If anything ever looks
stuck, Ctrl+Alt+Del → Task Manager → end the emulator task; then run the
takeover launcher once more and exit normally so settings restore cleanly.

## Your laptop hardware — what works and how

| Laptop hardware | In the Tab window |
|---|---|
| Keyboard, mouse, trackpad | Full host input — type, click, scroll and drag exactly as on the laptop. Your keyboard also types into Samsung Keyboard fields. |
| Speakers + microphone | Host passthrough — Tab sounds, ringtones and app audio play through your laptop speakers; the microphone feeds voice input and recording apps. |
| Webcam | The Tab's **back (main) camera**. Open the Camera app and it shows your webcam. The front camera is a simulated test image. |
| WiFi / internet | Internet works through your laptop's connection. Android shows WiFi as connected; it cannot scan for real networks or run a hotspot. |
| Bluetooth | Pair headphones/keyboards in **Windows** first — they then work for the whole laptop, including the Tab window. Pairing new devices from inside Android is not supported. |
| Brightness | The Android brightness slider dims the Tab window only. Your laptop's brightness keys control the real screen. |
| Battery | Virtual — Android shows a simulated battery level. |
| GPS / location | Simulated locations (maps apps work; the position is not your real one). |
| Fingerprint | Emulated — where an app asks for a fingerprint, the emulator can simulate a touch. There is no real fingerprint reader behind it. |
| Moving files in | Drag and drop files onto the Tab window, or copy with: `platform-tools\adb.exe push "C:\path\to\file" /sdcard/Download/` |

**If the Camera app shows a black screen:** another app (Zoom, Teams, Camera
in Windows) is probably holding the webcam. Close that app and reopen the
Camera. If it still fails, open `avd\TabDesktop.avd\config.ini`, change
`hw.camera.back=webcam0` to `hw.camera.back=virtualscene`, and restart the
Tab — the camera then shows a simulated room instead of your webcam.

**Graphics note (Intel UHD 620):** the launchers use `-gpu host` with
Windows Hypervisor Platform acceleration, which is the right path for your
ProBook. If the window ever renders wrongly (flicker, black patches), edit
the `.bat` file and change `-gpu host` to `-gpu swiftshader_indirect` —
slower, but always correct.

## Getting Samsung updates

Your laptop Tab keeps receiving Samsung's updates — not through Samsung's own
OTA servers (those only talk to real Tab hardware), but through an automatic
pipeline on Muse's side:

1. **Every Monday**, Muse checks Samsung's update servers for a new Galaxy Tab
   S12 Ultra (SM-X946B) build.
2. When Samsung releases one, Muse downloads the new firmware, rebuilds this
   laptop image from it, test-boots it and screenshots it to prove it works,
   then publishes the update.
3. **Your side is one step:** close the Tab window and run **UPDATE.bat**.
   It checks for a published update, downloads it, verifies it, and swaps it
   in. Your apps, accounts and files are preserved — only the system image
   changes, exactly like a phone OTA.
4. If an update ever misbehaves, run **ROLLBACK.bat** to return to the
   previous version in one click. Your data is untouched either way.

Honest timing: updates land **days after** Samsung's release, not the same
day — the rebuild has to pass its test-boot proof first. If UPDATE.bat says
"Your Tab is up to date", that means no newer Samsung build has been
published yet. The update check reads this manifest:
`https://raw.githubusercontent.com/ola1de/android-emulator-lab/main/s26/update/manifest.json`
Your installed version is recorded in `tab-version.json` in this folder.

## Honest limits — read this once

This is Tab software running on laptop hardware, so a few tablet things cannot
exist here:

- **No SIM, no real calls or SMS.** The Dialer opens and works as an app, but
  there is no mobile network behind it. Calls are simulated only.
- **No Samsung Wallet / Samsung Pay, no Secure Folder, no Knox.** Those need
  Samsung's secure hardware, which a laptop does not have.
- **Galaxy AI features that need the Tab's chip** (on-device AI processing)
  will be missing or limited. Everyday One UI features work.
- **Camera** uses your laptop webcam as the main camera (see the hardware table above). Samsung camera effects that need the Tab's image chip will be limited.
- **WhatsApp:** use WhatsApp on your real phone and link this as a companion
  device if you want it here — do not move your main WhatsApp number onto the
  emulator.
- **Never sign your main Google/Samsung accounts in anywhere you do not
  trust.** This pack is yours and runs only on your laptop, but treat the
  emulator like a second phone: sign in only with accounts you are happy to
  have on a second device.

## If something goes wrong

- **Tab window says virtualisation/acceleration error:** re-check the two
  checks at the top (BIOS VT-x + Windows Hypervisor Platform), restart, try again.
  To confirm acceleration is working, open a terminal in this folder and run:
  `emulator\emulator.exe -accel-check` — it should report WHPX as usable.
- **No sound or microphone:** check Windows sound settings (output/input
  device), then restart the Tab window. Audio is passed through from Windows.
- **Black screen for a long time on first boot:** first boot can take up to
  5 minutes. Give it time before closing it.
- **An app closes immediately:** some Tab apps need Samsung hardware services
  and cannot run on a laptop. The ones confirmed working are listed in the
  build report that came with this pack.
- **Start completely fresh:** run **RESET.bat**, then **Tab-Desktop.bat**.

## What is inside (for the record)

- Android 17 (API 37.0) x86_64 system image, customised with genuine
  SM-X946B (X946BXXS3AZL3) components.
- Windows emulator + platform-tools from Google.
- Two ready-made devices: **Tab** (2560x1600 tablet) and **TabDesktop**
  (1920×1080 desktop).
