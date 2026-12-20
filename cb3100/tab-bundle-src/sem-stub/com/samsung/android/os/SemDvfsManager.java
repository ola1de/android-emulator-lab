package com.samsung.android.os;

import android.content.Context;

/**
 * Stub for Samsung's framework SemDvfsManager (DVFS/performance
 * hint client), absent in WayDroid-ATV LineageOS. Surface matches
 * GameOptimizingService/HoneyBoard/Gallery/Calendar references
 * (dexdump-verified 20 Dec 2026). No frequency scaling exists on
 * this runtime: hints are accepted and ignored, supported
 * frequency queries return an empty set.
 */
public class SemDvfsManager {
    public SemDvfsManager() {
    }

    public static SemDvfsManager createInstance(Context context) {
        return new SemDvfsManager();
    }

    public static SemDvfsManager createInstance(Context context, String tag) {
        return new SemDvfsManager();
    }

    public void acquire() {
    }

    public void acquire(int hint) {
    }

    public void release() {
    }

    public void addResourceValue(int resource, int value) {
    }

    public boolean checkHintSupported(int hint) {
        return false;
    }

    public void setHint(int hint) {
    }

    public boolean checkResourceSupported(int resource) {
        return false;
    }

    public int[] getSupportedFrequency(int resource, int level) {
        return new int[0];
    }

    public int getApproximateFrequency(int resource, int min, int max) {
        return 0;
    }
}
