package com.samsung.android.tsp;

import android.content.Context;
import android.graphics.Rect;
import android.os.Bundle;
import android.view.View;

/** Stub: launcher FATAL iter25 lab 51552183053 (onAttachedToWindow ->
 *  TspStateManagerWrapper.setDeadZone). Touchscreen-panel dead-zone
 *  control absent on Dell/LineageOS; all calls no-op/false. Broad
 *  overloads so the next missing signature, if any, is named in log. */
public class SemTspStateManager {
    private static final SemTspStateManager INSTANCE = new SemTspStateManager();
    public SemTspStateManager() {}
    public SemTspStateManager(Context context) {}
    public static SemTspStateManager getInstance() { return INSTANCE; }
    public static SemTspStateManager getInstance(Context context) { return INSTANCE; }
    public boolean setDeadZone(int[] zones) { return false; }
    public boolean setDeadZone(Rect[] zones) { return false; }
    public boolean setDeadZone(Rect zone) { return false; }
    public boolean setDeadZone(int left, int top, int right, int bottom) { return false; }
    public boolean setDeadZone(boolean enable) { return false; }
    public boolean setDeadZone(int mode) { return false; }
    public boolean setDeadZone(String name, int[] zones) { return false; }
    public boolean clearDeadZone() { return false; }
    public boolean setTspState(int state) { return false; }
    public int getTspState() { return 0; }
    public boolean isSupported() { return false; }
    // Iter26 lab 51579020899: exact static signature from FATAL.
    public static void setDeadZone(View view, Bundle bundle) {}
    public static void setDeadZone(View view, Bundle bundle, int mode) {}
    public static void clearDeadZone(View view) {}
}
