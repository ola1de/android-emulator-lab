package com.samsung.android.app;

import android.content.pm.ResolveInfo;

/**
 * Stub for Samsung's SemMultiWindowManager (absent in LineageOS/WayDroid).
 * Reports "no multiwindow mode" (0) and no supported modes. Samsung's
 * freeform/pop-over window management is not emulated; apps fall back to
 * fullscreen, which the Tab freeform test drives via AOSP windowingMode.
 */
public class SemMultiWindowManager {

    public SemMultiWindowManager() {
    }

    public int getMode() {
        return 0;
    }

    public int getSupportedModes(ResolveInfo resolveInfo) {
        return 0;
    }
}
