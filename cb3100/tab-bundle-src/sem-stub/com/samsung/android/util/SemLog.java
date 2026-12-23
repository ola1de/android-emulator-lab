package com.samsung.android.util;
/** Linkage stub: Samsung log facade absent in WayDroid-ATV.
 * Calendar FATAL run 51210629334 (NCDFE SemLog inflating
 * SidePaneListViewImpl). Delegates to android.util.Log. */
public final class SemLog {
    private SemLog() {}
    public static int v(String t, String m) { return android.util.Log.v(t, m); }
    public static int d(String t, String m) { return android.util.Log.d(t, m); }
    public static int i(String t, String m) { return android.util.Log.i(t, m); }
    public static int w(String t, String m) { return android.util.Log.w(t, m); }
    public static int e(String t, String m) { return android.util.Log.e(t, m); }
    public static int v(String t, String m, Throwable tr) { return android.util.Log.v(t, m, tr); }
    public static int d(String t, String m, Throwable tr) { return android.util.Log.d(t, m, tr); }
    public static int i(String t, String m, Throwable tr) { return android.util.Log.i(t, m, tr); }
    public static int w(String t, String m, Throwable tr) { return android.util.Log.w(t, m, tr); }
    public static int e(String t, String m, Throwable tr) { return android.util.Log.e(t, m, tr); }
    public static int w(String t, Throwable tr) { return android.util.Log.w(t, tr); }
    public static void println(int p, String t, String m) { android.util.Log.println(p, t, m); }
}
