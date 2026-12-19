# S26 asset bundle v1 (cb3100)
s26-asset-bundle-v1.zip split into 24MB parts (part-00..part-17) for Contents-API transport.
Reassemble: cat part-* > s26-asset-bundle-v1.zip  (exclude parts.sha256 from cat glob by listing parts explicitly)
Verify: sha256 = ff2618adf12f79683335c2306cc46df8c8810b62c04f27632e628d8b10fe90d3
Per-part hashes: parts.sha256
Contents: apks/ (21 slim S26 APKs), placement.json (P/S/U per package), framework/ (saiv.jar+xml, samsungkeystoreutils.jar), permissions/ (privapp + feature + library XMLs), media/ (wallpapers, audio, fonts, bootanimation.zip landscape 1366x768, floating_feature.xml), MANIFEST.json (per-file sha256).
Raw base: https://raw.githubusercontent.com/ola1de/android-emulator-lab/main/cb3100/bundle/
