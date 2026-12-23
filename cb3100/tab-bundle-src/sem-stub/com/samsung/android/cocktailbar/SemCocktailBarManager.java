package com.samsung.android.cocktailbar;
/** Linkage stub: Calendar NCDFE run 51278865944. Edge inert. */
public class SemCocktailBarManager {
    private static final SemCocktailBarManager INSTANCE = new SemCocktailBarManager();
    public SemCocktailBarManager() {}
    public SemCocktailBarManager(android.content.Context context) {}
    public static SemCocktailBarManager getInstance(android.content.Context context) { return INSTANCE; }
    public static SemCocktailBarManager getInstance() { return INSTANCE; }
    public int[] getCocktailIds(android.content.ComponentName provider) { return new int[0]; }
    public boolean isCocktailBarEnabled() { return false; }
    public void updateCocktail(int id, android.widget.RemoteViews views) {}
}
