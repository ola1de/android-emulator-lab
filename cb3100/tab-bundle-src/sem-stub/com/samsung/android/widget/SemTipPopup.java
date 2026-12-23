package com.samsung.android.widget;
/** Linkage stub: Samsung tip popup absent in WayDroid-ATV.
 * Calculator FATAL run 51259219576 (NCDFE showSmartTipPopup).
 * Inert popup; constructors cover common Samsung signatures. */
public class SemTipPopup {
    public interface OnStateChangeListener {
        default void onStateChanged(boolean showing) {}
        default void onShow() {}
        default void onDismiss() {}
    }
    public SemTipPopup(android.content.Context context) {}
    public SemTipPopup(android.view.View anchor) {}
    public SemTipPopup(android.view.View anchor, boolean showArrow) {}
    public SemTipPopup(android.content.Context context, boolean showArrow) {}
    public SemTipPopup(android.content.Context context, int mode) {}
    public void setTargetPosition(int x, int y) {}
    public void setTargetPosition(android.view.View anchor, int x, int y) {}
    public void show() {}
    public void show(int mode) {}
    public void setMessage(CharSequence message) {}
    public void setMessage(int resId) {}
    public void setExpandedMessage(CharSequence message) {}
    public void show(android.view.View anchor) {}
    public void show(android.view.View anchor, int x, int y) {}
    public void dismiss(boolean animate) {}
    public void dismiss() {}
    public boolean isShowing() { return false; }
    public void setOutsideTouchEnabled(boolean enabled) {}
    public void setOnStateChangeListener(Object listener) {}
    public void setOnStateChangeListener(OnStateChangeListener listener) {}
}
