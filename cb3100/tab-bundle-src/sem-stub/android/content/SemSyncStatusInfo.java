package android.content;

/**
 * Stub for Samsung's SemSyncStatusInfo (absent in LineageOS/WayDroid).
 * Carries the two timestamp fields apps read; the patched
 * ContentResolver.semGetSyncStatusInfo returns null, so instances are
 * only created if an app constructs one itself.
 */
public class SemSyncStatusInfo {
    public long lastSuccessTime;
    public long lastFailureTime;

    public SemSyncStatusInfo() {
    }
}
