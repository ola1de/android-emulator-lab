package com.samsung.android.app;

import android.content.Context;
import java.util.Collections;
import java.util.List;

/** Stub: launcher FATAL run 51077208488 (class absent in LineageOS).
 *  Delegates conceptually to AOSP RoleManager; returns empty/false. */
public class SemRoleManager {
    private static final SemRoleManager INSTANCE = new SemRoleManager();
    public SemRoleManager() {}
    public SemRoleManager(Context context) {}
    public static SemRoleManager getInstance() { return INSTANCE; }
    public static SemRoleManager getInstance(Context context) { return INSTANCE; }
    public boolean isRoleAvailable(String roleName) { return false; }
    public boolean isRoleHeld(String roleName) { return false; }
    public List<String> getRoleHolders(String roleName) { return Collections.emptyList(); }
    public List<String> getDefaultApplications(String roleName) { return Collections.emptyList(); }
}
