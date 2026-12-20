package com.samsung.android.game;

/**
 * Stub for Samsung's framework SemGameManager (GameManagerService
 * client), absent in WayDroid-ATV LineageOS. Surface matches the
 * references in GameOptimizingService/GameTools (dexdump-verified
 * 20 Dec 2026): no-arg constructor, requestWithJson(String,String),
 * isForegroundGame(), getTargetFrameRate(), getForegroundApp(),
 * getVersion(). All answers are generic defaults: no foreground
 * game, no target frame rate, empty JSON. Game optimisation
 * features that need the real service stay inert.
 */
public class SemGameManager {
    public SemGameManager() {
    }

    public String requestWithJson(String request, String params) {
        return "{}";
    }

    public boolean isForegroundGame() {
        return false;
    }

    public int getTargetFrameRate() {
        return 0;
    }

    public String getForegroundApp() {
        return "";
    }

    public String getVersion() {
        return "0.0-stub";
    }
}
