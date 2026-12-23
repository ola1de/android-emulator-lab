package com.android.systemui.shared.system;
/** Linkage stub interface (launcher typed method, run 51311304880). */
public interface TaskStackChangeListener {
    default void onTaskStackChanged() {}
    default void onTaskCreated(int taskId, android.content.ComponentName componentName) {}
    default void onTaskRemoved(int taskId) {}
    default void onTaskMovedToFront(int taskId) {}
    default void onTaskDescriptionChanged(int taskId) {}
    default void onActivityRequestedOrientationChanged(int taskId, int requestedOrientation) {}
    default void onTaskRemovalStarted(int taskId) {}
    default void onTaskProfileLocked(int taskId, int userId) {}
    default void onTaskSnapshotChanged(int taskId) {}
    default void onBackPressedOnTaskRoot(int taskId) {}
    default void onActivityPinned(String packageName, int userId, int taskId, int stackId) {}
    default void onActivityUnpinned() {}
    default void onPinnedTaskRestartAttempt(boolean clearedTask) {}
    default void onPinnedStackAnimationEnded() {}
    default void onTaskForcedResizable(String packageName, int taskId, int reason) {}
    default void onTaskDismissingDockedStack() {}
    default void onActivityDismissingDockedTask() {}
    default void onTaskStackChangedBackground() {}
    default void onRecentTaskListUpdated() {}
    default void onRecentTaskRemovedForAddTask(int taskId) {}
    default void onTaskListVisibilityChanged(boolean visible) {}
    default void onActivityRotation(int displayId) {}
    default void onTaskFocusChanged(int taskId, boolean focused) {}
    default void onTaskRequestedOrientationChanged(int taskId, int requestedOrientation) {}
    default void onActivityForcedResizable(String packageName, int taskId, int reason) {}
    default void onTaskDisplayChanged(int taskId, int newDisplayId) {}
}
