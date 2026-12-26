package com.samsung.android.app;

import android.content.Context;
import java.util.Collections;
import java.util.List;

/** Stub: launcher FATAL iter44 lab 51948227636 (LockOperator).
 *  Folder/app lock absent; everything unlocked/false. */
public class SemAppLockManager {
    private static final SemAppLockManager INSTANCE = new SemAppLockManager();
    public SemAppLockManager() {}
    public SemAppLockManager(Context context) {}
    public static SemAppLockManager getInstance() { return INSTANCE; }
    public static SemAppLockManager getInstance(Context context) { return INSTANCE; }
    public boolean isAppLockEnabled() { return false; }
    public boolean isLocked(String packageName) { return false; }
    public boolean isAppLocked(String packageName) { return false; }
    public boolean isFolderLocked(String folderId) { return false; }
    public List<String> getLockedApps() { return Collections.emptyList(); }
    public boolean setAppLock(String packageName, boolean lock) { return false; }
}
