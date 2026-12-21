package com.samsung.android.content.clipboard;

import com.samsung.android.content.clipboard.data.SemClipData;

/**
 * Stub listener interface for Samsung's clipboard service (absent in
 * WayDroid-ATV). Method surface from dexdump of implementing classes
 * in HoneyBoard (Ld1/d;, Lyh/c$b;, Ljk0/c$a;): onClipboardUpdated +
 * onFilterUpdated. Run 50770752961 crash: HoneyBoardService.onCreate
 * FATAL NoClassDefFoundError SemClipboardEventListener (class
 * verification of the implementing class). The stub manager never
 * fires these callbacks; apps keep their local clipboard handling.
 */
public interface SemClipboardEventListener {

    void onClipboardUpdated(int type, SemClipData clipData);

    void onFilterUpdated(int type);
}
