# Tab asset bundle v2 (cb3100)
tab-bundle-v2.zip split into 24MB parts for Contents-API transport.
Reassemble: cat part-* > tab-bundle-v2.zip (list parts explicitly, exclude parts.sha256)
Verify: sha256 = 3d15caf82220d9fdfc0f6cf1d5ea10e6953c430a6a0c2b390cbf38d7f4b72539
Per-part hashes: parts.sha256
Contents: Tab S12 Ultra slim set (31 APKs, placement.json), framework jars (incl. saiv + sem-stub.jar Samsung bootclasspath stub: SemSystemProperties/SemCscFeature/SemFloatingFeature), permissions (library-filtered + generated privapp), media (fonts/audio/wallpapers, bootanimation.zip 1366x768 from Tab wallpaper), MANIFEST.json.
Lab dispatch: tab_bundle_sha256 = 3d15caf82220d9fdfc0f6cf1d5ea10e6953c430a6a0c2b390cbf38d7f4b72539
