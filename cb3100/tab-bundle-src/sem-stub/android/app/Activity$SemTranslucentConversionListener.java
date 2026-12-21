package android.app;

/**
 * Stub for Samsung's Activity.SemTranslucentConversionListener (absent in
 * LineageOS/WayDroid). Declared as a top-level type with the nested-class
 * binary name so dex references resolve. The patched
 * Activity.semConvertToTranslucent returns false and never calls back.
 */
public interface Activity$SemTranslucentConversionListener {
    void onTranslucentConversionComplete(boolean drawComplete);
}
