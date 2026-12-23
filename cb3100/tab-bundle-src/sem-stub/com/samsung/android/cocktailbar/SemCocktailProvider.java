package com.samsung.android.cocktailbar;
/** Linkage stub: Samsung edge-panel (cocktailbar) provider base
 * absent in WayDroid-ATV. Reminder EdgeProvider extends it and
 * crashed on instantiateReceiver (run 51210629334). Edge panels
 * are inert here; the receiver itself must load. */
public class SemCocktailProvider extends android.content.BroadcastReceiver {
    @Override public void onReceive(android.content.Context context,
            android.content.Intent intent) {}
}
