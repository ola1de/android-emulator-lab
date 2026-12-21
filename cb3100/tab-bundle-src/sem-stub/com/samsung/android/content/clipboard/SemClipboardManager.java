package com.samsung.android.content.clipboard;

/**
 * Stub for Samsung's clipboard manager (system service
 * "semclipboard", absent in WayDroid-ATV). Surface from dexdump
 * invoke refs in HoneyBoard/ClipboardEdge: isEnabled,
 * register/unregisterClipboardEventListener. Apps obtain it via
 * getSystemService("semclipboard") with a Kotlin non-null cast, so
 * the framework patch (ContextImpl.getSystemService) returns this
 * singleton for that name. There is no Samsung clipboard service
 * behind it: isEnabled() reports false and listener registration
 * is a no-op (callbacks never fire; Samsung clipboard history /
 * edge-panel sync features stay off, local AOSP clipboard works).
 */
public class SemClipboardManager {

    private static final SemClipboardManager INSTANCE = new SemClipboardManager();

    public SemClipboardManager() {
    }

    public static SemClipboardManager getInstance() {
        return INSTANCE;
    }

    public boolean isEnabled() {
        return false;
    }

    public void registerClipboardEventListener(SemClipboardEventListener listener) {
        // No Samsung clipboard service: listeners are accepted and
        // never called back.
    }

    public void unregisterClipboardEventListener(SemClipboardEventListener listener) {
    }
}
