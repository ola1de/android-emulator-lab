package com.samsung.android.desktopmode;

/**
 * Stub for Samsung's SemDesktopModeManager, fetched by apps via
 * getSystemService("desktopmode") (Gallery FATAL run 50954093477).
 * The framework patch returns this singleton for that service name.
 * Desktop mode is never active; freeform windows are AOSP's.
 */
public class SemDesktopModeManager {

    private static final SemDesktopModeManager INSTANCE =
            new SemDesktopModeManager();

    public static SemDesktopModeManager getInstance() {
        return INSTANCE;
    }

    public SemDesktopModeState getDesktopModeState() {
        return new SemDesktopModeState();
    }
}
