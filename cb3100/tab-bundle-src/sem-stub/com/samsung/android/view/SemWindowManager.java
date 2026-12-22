package com.samsung.android.view;

import android.os.Handler;

/**
 * Stub for Samsung's SemWindowManager (absent in LineageOS/WayDroid).
 * Dexdump surface (HoneyBoard): getInstance(), isFolded(),
 * registerFoldStateListener(FoldStateListener, Handler),
 * unregisterFoldStateListener(FoldStateListener). This Tab is not a
 * foldable: isFolded is always false and listeners never fire.
 */
public class SemWindowManager {

    public interface FoldStateListener {
        void onFoldStateChanged(boolean folded);
    }

    private static final SemWindowManager INSTANCE = new SemWindowManager();

    public static SemWindowManager getInstance() {
        return INSTANCE;
    }

    /** Launcher IconBaseInfo.<clinit> (run 50973396462 FATAL). Density dpi. */
    public int getUserDensity() {
        return 240;
    }

    public boolean isFolded() {
        return false;
    }

    public void registerFoldStateListener(FoldStateListener listener,
                                          Handler handler) {
    }

    public void unregisterFoldStateListener(FoldStateListener listener) {
    }
}
