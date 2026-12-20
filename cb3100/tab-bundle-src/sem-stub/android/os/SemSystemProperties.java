package android.os;

import java.lang.reflect.Method;

/**
 * Bootclasspath stub for Samsung's android.os.SemSystemProperties.
 *
 * The WayDroid-ATV LineageOS runtime has no Samsung framework, so Samsung
 * apps that resolve this class die with ClassNotFoundException (lab run
 * 50618323632: com.samsung.android.game.gos). This stub is placed on the
 * BOOTCLASSPATH as /system/framework/sem-stub.jar and delegates every call
 * to the real android.os.SystemProperties via reflection, so genuine
 * property values flow through. Reflection (not a direct reference) keeps
 * the stub compilable with a plain javac: no Samsung framework jar and no
 * hidden-API android.jar are needed at build time.
 *
 * Stub limitation: only the common SystemProperties-shaped surface is
 * provided. Samsung-only semantics beyond plain property get/set (if any
 * app depends on them) are not reproduced.
 */
public final class SemSystemProperties {

    private static final Method M_GET;
    private static final Method M_GET_DEF;
    private static final Method M_GET_INT;
    private static final Method M_GET_LONG;
    private static final Method M_GET_BOOLEAN;
    private static final Method M_SET;

    static {
        Method get = null, getDef = null, getInt = null, getLong = null,
                getBoolean = null, set = null;
        try {
            Class<?> sp = Class.forName("android.os.SystemProperties");
            get = sp.getMethod("get", String.class);
            getDef = sp.getMethod("get", String.class, String.class);
            getInt = sp.getMethod("getInt", String.class, int.class);
            getLong = sp.getMethod("getLong", String.class, long.class);
            getBoolean = sp.getMethod("getBoolean", String.class, boolean.class);
            set = sp.getMethod("set", String.class, String.class);
        } catch (Throwable ignored) {
            // Delegation unavailable: every method below returns its default.
        }
        M_GET = get;
        M_GET_DEF = getDef;
        M_GET_INT = getInt;
        M_GET_LONG = getLong;
        M_GET_BOOLEAN = getBoolean;
        M_SET = set;
    }

    private SemSystemProperties() {
    }

    public static String get(String key) {
        return get(key, "");
    }

    public static String get(String key, String def) {
        if (key == null) {
            return def;
        }
        try {
            if (M_GET_DEF != null) {
                Object v = M_GET_DEF.invoke(null, key, def);
                return v != null ? (String) v : def;
            }
            if (M_GET != null) {
                Object v = M_GET.invoke(null, key);
                return v != null && ((String) v).length() > 0 ? (String) v : def;
            }
        } catch (Throwable ignored) {
        }
        return def;
    }

    public static int getInt(String key) {
        return getInt(key, 0);
    }

    public static int getInt(String key, int def) {
        if (key == null) {
            return def;
        }
        try {
            if (M_GET_INT != null) {
                Object v = M_GET_INT.invoke(null, key, def);
                if (v instanceof Integer) {
                    return (Integer) v;
                }
            }
        } catch (Throwable ignored) {
        }
        return def;
    }

    public static long getLong(String key) {
        return getLong(key, 0L);
    }

    public static long getLong(String key, long def) {
        if (key == null) {
            return def;
        }
        try {
            if (M_GET_LONG != null) {
                Object v = M_GET_LONG.invoke(null, key, def);
                if (v instanceof Long) {
                    return (Long) v;
                }
            }
        } catch (Throwable ignored) {
        }
        return def;
    }

    public static boolean getBoolean(String key) {
        return getBoolean(key, false);
    }

    public static boolean getBoolean(String key, boolean def) {
        if (key == null) {
            return def;
        }
        try {
            if (M_GET_BOOLEAN != null) {
                Object v = M_GET_BOOLEAN.invoke(null, key, def);
                if (v instanceof Boolean) {
                    return (Boolean) v;
                }
            }
        } catch (Throwable ignored) {
        }
        return def;
    }

    public static float getFloat(String key, float def) {
        String v = get(key, null);
        if (v == null || v.length() == 0) {
            return def;
        }
        try {
            return Float.parseFloat(v);
        } catch (Throwable ignored) {
            return def;
        }
    }

    public static void set(String key, String val) {
        if (key == null) {
            return;
        }
        try {
            if (M_SET != null) {
                M_SET.invoke(null, key, val);
            }
        } catch (Throwable ignored) {
            // Property writes can legitimately fail (ro.* once set, SELinux
            // policy on non-Samsung runtimes); Samsung callers do not expect
            // a checked failure here either.
        }
    }

    /**
     * Samsung CSC country ISO code. On the Tab runtime this is whatever the
     * staged identity props carry; empty when unset.
     */
    public static String getCountryIso() {
        return get("ro.csc.countryiso_code", "");
    }

    /** Samsung CSC sales code (crash-demanded: Contacts/HoneyBoard). */
    public static String getSalesCode() {
        String v = get("ro.csc.sales_code", "");
        return v.length() > 0 ? v : get("persist.sys.sales_code", "");
    }

    /** Samsung CSC country code (crash-demanded: Calendar). */
    public static String getCountryCode() {
        String v = get("ro.csc.country_code", "");
        return v.length() > 0 ? v : getCountryIso();
    }
}
