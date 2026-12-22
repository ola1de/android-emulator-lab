package com.samsung.android.desktopmode;

/**
 * Stub for Samsung's SemDesktopModeState (absent in
 * LineageOS/WayDroid). Dexdump surface (Gallery): public int
 * enabled, getDisplayType(). DeX proper does not exist here:
 * enabled is 0 and display type is 0 (not desktop mode).
 */
public class SemDesktopModeState {

    public int enabled = 0;

    public int getDisplayType() {
        return 0;
    }
}
