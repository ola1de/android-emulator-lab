# Dell 3100 Tab stick — lab proof record

Updated 22 Dec 2026. Evidence under lab/runs/<run>/extracted/; verdicts
only from runs named here. Nothing below is claimed beyond its run.

## Proven
- Core USB boot: smoke PASS 50456186471 (QEMU USB -> GRUB -> Debian 13
  live, boot_to_ready_s=136, simulated Fleex). Shared core only.
- Android headless (runs 50954093477, 50973396462, bundle cc14920f):
  OA+PA waydroid_ok=1, home_role=com.sec.android.app.launcher,
  current_user=0, provision DONE, crash-other 0 (iteration-8 stubs).
  Model SM-X946B SDK36, native bridge libndk_translation.
- Installer mechanics (run 50619052389): replace/alongside/private
  rc=0, refusals boot-disk + wrong-confirm, NTFS hashes unchanged,
  stub chainload. Installed home/marker/dualboot_windows_entry/
  Private prompt unlock were NOT proven in that run.

## Not proven / known limits (honest)
- UI connect: ui_connect=0 both editions (50973396462). Lab tier is
  gralloc=gbm egl=mesa (virgl/llvmpipe), NOT swiftshader. Primary
  crash: hwcomposer SIGSEGV null in get_buffer_metadata_cros ->
  presentDisplay on show-full-ui connect; 'Binder threadpool cannot
  be shrunk' is secondary on composer restart. Home screencap blank
  white 4078B; Samsung home visually UNPROVEN in lab. Launcher also
  FATAL'd on SemWindowManager.getUserDensity (stub added iter. 9).
- Apps (50973396462, per edition 31): no-launcher 13, apk-missing 12,
  no-window 5/4 (pids alive), crash-native GOS/DynamicLock
  libipmd.so absent, runs 0. apk-missing taxonomy unreliable that
  run (harness apk-map 0 entries); fixed iter. 9, re-proof pending.
- Full matrix run 50987886525 cancelled (~7GB results upload);
  evidence unrecovered. Persistence reboot, Private wrong-pass x2,
  no-persist, migration, second-PC, safe-graphics/fallback,
  DeX/freeform 1366x768: NOT proven yet. Split dispatches added.
- Fleex hardware unproven: SOF audio/UCM, Wi-Fi, Bluetooth,
  sleep/wake, brightness keys, touchpad, webcam, USB-C DP/PD.
  Only the user's Dell test proves these. Lab timings = runner CPU
  + software rendering, not Fleex numbers.
- Galaxy AI / Knox / Secure Folder / Samsung Pay cannot work on
  Intel hardware; excluded, never faked. Samsung Notes absent from
  Tab firmware image (Galaxy Store on real stick, user's sign-in).
- Stub limits: sem-stub classes are behavioural shims (fold=false,
  density=240, feature flags); apps depending on real Samsung
  services may degrade silently. libipmd.so absent => GOS/
  DynamicLock unavailable, marked honestly, not faked.

## Iteration 9 result (run 51049206325, bundle a71bcace)
- OA software cfg (default/swiftshader): ui_connect=1 FIRST TIME,
  services survive show-full-ui; screencap 51519B inspected =
  LineageOS setup wizard (launcher crash-looping on
  DeviceStateManager <init>), NOT Samsung home; kiosk frame black.
- PA cros cfg: ui_connect=0, hwcomposer cros crash x7. Vendor has
  no gralloc.cros/gbm (default/minigbm/minigbm_gbm_mesa only).
- Apps OA: runs 4, service-present 14, install-fail 12 (U false-OK),
  crash-other 1 (launcher). Results artifact 17552099046.
- Iteration 10: ctor patch, software props default, pm-verified
  U installs, wizard disable; lab OA default-mesa PA minigbm.

## Iteration 10/11 results
- 51077208488 default-mesa/minigbm: ui_connect=0 both; wizard gone,
  dock visible in screencap; launcher SemRoleManager crash.
- 51110221352 software/software: ui_connect=0 both — software
  ui_connect=1 (51049206325 OA) NOT reproduced, treat as flaky/
  unproven. Samsung home visually unproven; launcher crash-other
  (DeviceStateManager ctor patch ineffective, root cause in
  patch_framework member insertion to fix). Apps/edition: runs 5,
  service-present 17, install-fail 7, crash-other 1, no-launcher 1.
- Split matrices, install proofs, user ISO: NOT run/prepared.
  Core proofs do not pass yet; do not deliver ISO.
