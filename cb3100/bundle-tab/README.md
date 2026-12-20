# Tab asset bundle v2 (cb3100)
tab-bundle-v2.zip split into 24MB parts for Contents-API transport.
Reassemble: cat part-* > tab-bundle-v2.zip (list parts explicitly, exclude parts.sha256)
Verify: sha256 = 9e25c40a6b74de4aaf66418232e59bc627b57bd65ab70bb8401e6e99442642e6
Per-part hashes: parts.sha256
Contents: Tab S12 Ultra slim set (31 APKs, placement.json), framework jars (incl. saiv + sem-stub.jar Samsung bootclasspath stub: SemSystemProperties/SemCscFeature/SemFloatingFeature), permissions (library-filtered + generated privapp), media (fonts/audio/wallpapers, bootanimation.zip 1366x768 from Tab wallpaper), MANIFEST.json.
Lab dispatch: tab_bundle_sha256 = 9e25c40a6b74de4aaf66418232e59bc627b57bd65ab70bb8401e6e99442642e6
