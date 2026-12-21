package com.samsung.android.widget;

import android.view.View;

/**
 * Stub for Samsung's SemHoverPopupWindow (absent in LineageOS/WayDroid).
 * Stores content and visibility state but never draws: hover popups need
 * S Pen / hover hardware the Tab target does not have. Apps that check
 * isShowing() get consistent state.
 */
public class SemHoverPopupWindow {

    public interface OnSetContentViewListener {
    }

    private View contentView;
    private CharSequence contentText;
    private boolean showing;
    private OnSetContentViewListener listener;

    public SemHoverPopupWindow() {
    }

    public void dismiss() {
        showing = false;
    }

    public View getContentView() {
        return contentView;
    }

    public boolean isShowing() {
        return showing;
    }

    public void setContent(View view) {
        contentView = view;
    }

    public void setContent(CharSequence text) {
        contentText = text;
    }

    public void setGravity(int gravity) {
    }

    public void setHoverDetectTime(int millis) {
    }

    public void setOffset(int x, int y) {
    }

    public void setOnSetContentViewListener(OnSetContentViewListener listener) {
        this.listener = listener;
    }

    public void setTouchable(boolean touchable) {
    }

    public void show() {
        showing = true;
    }

    public void update() {
    }
}
