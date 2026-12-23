package com.samsung.android.cocktailbar;
/** Linkage stub: Samsung edge-panel manager absent in WayDroid-ATV.
 * Launcher FATAL run 51259219576 (NCDFE in EdgePanelInfoRepositoryImpl
 * after getDisplay fix). Edge panels inert; empty answers. */
public class CocktailBarManager {
    private static final CocktailBarManager INSTANCE = new CocktailBarManager();
    public CocktailBarManager() {}
    public CocktailBarManager(android.content.Context context) {}
    public static CocktailBarManager getInstance(android.content.Context context) { return INSTANCE; }
    public static CocktailBarManager getInstance() { return INSTANCE; }
    public int[] getCocktailIds(android.content.ComponentName provider) { return new int[0]; }
    public int[] getCocktailIds() { return new int[0]; }
    public boolean isCocktailBarEnabled() { return false; }
    public boolean isEnabled() { return false; }
    public void updateCocktail(int cocktailId, android.widget.RemoteViews views) {}
    public void updateCocktail(android.content.ComponentName provider, int[] cocktailIds,
            android.widget.RemoteViews views) {}
    public void notifyCocktailViewDataChanged(int cocktailId, int viewId) {}
    public android.os.Bundle getCocktailOptions(int cocktailId) { return new android.os.Bundle(); }
    public void updateCocktailOptions(int cocktailId, android.os.Bundle options) {}
}
