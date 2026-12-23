package com.android.systemui.shared.system;
/** Linkage stub: SystemUI shared class absent in WayDroid-ATV.
 * Launcher FATAL run 51278865944. Singleton, listener no-ops. */
public class TaskStackChangeListeners {
    private static final TaskStackChangeListeners INSTANCE = new TaskStackChangeListeners();
    public TaskStackChangeListeners() {}
    public static TaskStackChangeListeners getInstance() { return INSTANCE; }
    public void registerTaskStackListener(Object listener) {}
    public void unregisterTaskStackListener(Object listener) {}
    public void addListener(Object listener) {}
    public void removeListener(Object listener) {}
}
