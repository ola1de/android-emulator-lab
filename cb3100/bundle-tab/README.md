# Tab asset bundle v2 (cb3100)
tab-bundle-v2.zip split into 24MB parts for Contents-API transport.
Reassemble: cat part-* > tab-bundle-v2.zip (list parts explicitly, exclude parts.sha256)
Verify: sha256 = 7f45c4bfb2108c4ba5056e48dde158d182a21309b895b9435377c517aa645867
Per-part hashes: parts.sha256
Contents: Tab S12 Ultra slim set (31 APKs, placement.json), framework jars (incl. saiv + sem-stub.jar Samsung bootclasspath stub + framework-patched.jar with smali-patched Samsung sem methods), permissions (library-filtered + generated privapp), media (fonts/audio/wallpapers, bootanimation.zip 1366x768 from Tab wallpaper), MANIFEST.json.
Lab dispatch: tab_bundle_sha256 = 7f45c4bfb2108c4ba5056e48dde158d182a21309b895b9435377c517aa645867
