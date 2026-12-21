package com.samsung.android.content.clipboard.data;

import android.content.ClipData;

/**
 * Stub for Samsung's clipboard data holder (absent in WayDroid-ATV).
 * Referenced by SemClipboardEventListener.onClipboardUpdated and
 * HoneyBoard clip handling (dexdump surface: getClipData,
 * isProtected). No Samsung clipboard payloads exist on this
 * runtime, so instances are empty: no ClipData, not protected.
 */
public class SemClipData {

    public SemClipData() {
    }

    public ClipData getClipData() {
        return null;
    }

    public boolean isProtected() {
        return false;
    }
}
