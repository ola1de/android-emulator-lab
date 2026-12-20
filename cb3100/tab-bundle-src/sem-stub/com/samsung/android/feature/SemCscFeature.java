package com.samsung.android.feature;

import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.util.HashMap;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Bootclasspath stub for Samsung's com.samsung.android.feature.SemCscFeature.
 *
 * Samsung apps resolve this class at startup (lab run 50618323632:
 * com.samsung.android.app.contacts dies in CscFeatureUtil.<clinit> with
 * NoClassDefFoundError). The WayDroid-ATV LineageOS runtime has no Samsung
 * CSC framework, so this stub is placed on the BOOTCLASSPATH as part of
 * /system/framework/sem-stub.jar.
 *
 * Behaviour: values are read once from the Tab floating-feature / CSC XML
 * staged at /system/etc/floating_feature.xml and /system/etc/cscfeature.xml
 * when present (simple tag -> text map). Any tag not present returns the
 * generic default ("" / 0 / false, or the caller's supplied default), which
 * keeps CSC-gated optional features off instead of crashing the app.
 *
 * Stub limitation: this is NOT Samsung's CSC engine. Carrier/region CSC
 * packages, per-SIM feature sets and CSC value typing rules are not
 * reproduced; apps that need a specific CSC feature enabled will see it as
 * disabled unless the staged XML carries that tag.
 */
public final class SemCscFeature {

    private static final SemCscFeature INSTANCE = new SemCscFeature();
    private static final Map<String, String> FEATURES = loadFeatures();

    private SemCscFeature() {
    }

    public static SemCscFeature getInstance() {
        return INSTANCE;
    }

    public String getString(String tag) {
        return getString(tag, "");
    }

    public String getString(String tag, String def) {
        if (tag == null) {
            return def;
        }
        String v = FEATURES.get(tag);
        return v != null ? v : def;
    }

    public boolean getBoolean(String tag) {
        return getBoolean(tag, false);
    }

    public boolean getBoolean(String tag, boolean def) {
        String v = tag != null ? FEATURES.get(tag) : null;
        if (v == null) {
            return def;
        }
        return parseBoolean(v, def);
    }

    public int getInt(String tag) {
        return getInt(tag, 0);
    }

    public int getInt(String tag, int def) {
        String v = tag != null ? FEATURES.get(tag) : null;
        if (v == null) {
            return def;
        }
        try {
            return Integer.parseInt(v.trim());
        } catch (Throwable ignored) {
            return def;
        }
    }

    /** Samsung semantics: true only when the tag is present and enabled. */
    public boolean getEnableStatus(String tag) {
        String v = tag != null ? FEATURES.get(tag) : null;
        return v != null && parseBoolean(v, false);
    }

    private static boolean parseBoolean(String v, boolean def) {
        String s = v.trim();
        if ("TRUE".equalsIgnoreCase(s) || "1".equals(s)) {
            return true;
        }
        if ("FALSE".equalsIgnoreCase(s) || "0".equals(s)) {
            return false;
        }
        return def;
    }

    private static Map<String, String> loadFeatures() {
        Map<String, String> map = new HashMap<String, String>();
        loadInto(map, "/system/etc/cscfeature.xml");
        loadInto(map, "/system/etc/floating_feature.xml");
        return map;
    }

    private static void loadInto(Map<String, String> map, String path) {
        try {
            File f = new File(path);
            if (!f.isFile()) {
                return;
            }
            String text = readAll(f);
            // Tab floating_feature.xml / cscfeature.xml are flat
            // <TAG>value</TAG> lists; a tag map is enough for the stub.
            Matcher m = Pattern.compile("<([A-Za-z0-9_]+)>([^<]*)</\\1>")
                    .matcher(text);
            while (m.find()) {
                map.put(m.group(1), m.group(2).trim());
            }
        } catch (Throwable ignored) {
            // Missing/unreadable feature XML: generic defaults apply.
        }
    }

    private static String readAll(File f) throws Exception {
        InputStream in = new FileInputStream(f);
        try {
            byte[] buf = new byte[(int) Math.min(f.length(), 1 << 20)];
            int n = in.read(buf);
            return n > 0 ? new String(buf, 0, n, "UTF-8") : "";
        } finally {
            in.close();
        }
    }
}
