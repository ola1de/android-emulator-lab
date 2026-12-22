package com.samsung.android.knox;

import android.content.Context;
import android.os.Bundle;

/**
 * Stub for Samsung Knox SemEnterpriseDeviceManager (absent in
 * LineageOS/WayDroid). Dexdump surface (HoneyBoard):
 * getInstance(Context), getApplicationRestrictions(String) and
 * (String, int) returning Bundle. No enterprise policy exists on
 * this Tab: restrictions are always an empty bundle.
 */
public class SemEnterpriseDeviceManager {

    private static final SemEnterpriseDeviceManager INSTANCE =
            new SemEnterpriseDeviceManager();

    public static SemEnterpriseDeviceManager getInstance(Context context) {
        return INSTANCE;
    }

    public Bundle getApplicationRestrictions(String packageName) {
        return new Bundle();
    }

    public Bundle getApplicationRestrictions(String packageName, int userId) {
        return new Bundle();
    }
}
