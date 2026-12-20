package com.samsung.android.feature;

import java.io.File;
import java.io.FileInputStream;
import java.io.InputStream;
import java.util.HashMap;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Bootclasspath stub for Samsung's
 * com.samsung.android.feature.SemFloatingFeature.
 *
 * Pre-emptive companion to SemCscFeature (same Samsung feature-framework
 * family; Tab apps commonly resolve both). Values are read once from the
 * Tab floating-feature XML staged at /system/etc/floating_feature.xml when
 * present; absent tags return generic defaults ("" / 0 / false, or the
 * caller's supplied default) so floating-feature-gated code paths stay off
 * instead of crashing.
 *
 * Stub limitation: not Samsung's floating-feature engine; only the flat
 * tag -> text map from the staged XML is honoured.
 */
public final class SemFloatingFeature {

    private static final SemFloatingFeature INSTANCE = new SemFloatingFeature();
    private static final Map<String, String> FEATURES = loadFeatures();

    private SemFloatingFeature() {
    }

    public static SemFloatingFeature getInstance() {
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
        String s = v.trim();
        if ("TRUE".equalsIgnoreCase(s) || "1".equals(s)) {
            return true;
        }
        if ("FALSE".equalsIgnoreCase(s) || "0".equals(s)) {
            return false;
        }
        return def;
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

    public boolean getEnableStatus(String tag) {
        return getBoolean(tag, false);
    }

    private static Map<String, String> loadFeatures() {
        Map<String, String> map = new HashMap<String, String>();
        try {
            File f = new File("/system/etc/floating_feature.xml");
            if (!f.isFile()) {
                return map;
            }
            InputStream in = new FileInputStream(f);
            String text;
            try {
                byte[] buf = new byte[(int) Math.min(f.length(), 1 << 20)];
                int n = in.read(buf);
                text = n > 0 ? new String(buf, 0, n, "UTF-8") : "";
            } finally {
                in.close();
            }
            Matcher m = Pattern.compile("<([A-Za-z0-9_]+)>([^<]*)</\\1>")
                    .matcher(text);
            while (m.find()) {
                map.put(m.group(1), m.group(2).trim());
            }
        } catch (Throwable ignored) {
            // Missing/unreadable floating_feature.xml: defaults apply.
        }
        return map;
    }
}
