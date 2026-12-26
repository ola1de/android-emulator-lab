package com.samsung.android.app;

import android.content.Context;
import android.os.UserHandle;
import java.util.Collections;
import java.util.List;

/** Stub: launcher FATAL iter45 lab 51975006162 (isDualAppId).
 *  Dual Messenger absent; no dual apps. */
public class SemDualAppManager {
    private static final SemDualAppManager INSTANCE = new SemDualAppManager();
    public SemDualAppManager() {}
    public SemDualAppManager(Context context) {}
    public static SemDualAppManager getInstance() { return INSTANCE; }
    public static SemDualAppManager getInstance(Context context) { return INSTANCE; }
    public static boolean isDualAppId(int userId) { return false; }
    public static boolean isDualAppId(UserHandle user) { return false; }
    public boolean isDualApp(String packageName) { return false; }
    public boolean isDualAppEnabled() { return false; }
    public int getDualAppUserId() { return -1; }
    public List<String> getDualApps() { return Collections.emptyList(); }
}
