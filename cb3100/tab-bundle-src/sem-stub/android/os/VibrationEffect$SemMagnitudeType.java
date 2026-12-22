package android.os;

/**
 * Stub for Samsung's VibrationEffect.SemMagnitudeType (absent in
 * LineageOS/WayDroid). Top-level type with the nested-class binary
 * name. HoneyBoard FATALed on TYPE_TOUCH (run 50954093477);
 * dexdump surface also references TYPE_MIN/TYPE_MAX. Values are
 * inert magnitude markers passed to semCreateWaveform, which the
 * framework patch delegates to AOSP createOneShot ignoring type.
 */
public class VibrationEffect$SemMagnitudeType {

    public static final VibrationEffect$SemMagnitudeType TYPE_MIN =
            new VibrationEffect$SemMagnitudeType();
    public static final VibrationEffect$SemMagnitudeType TYPE_TOUCH =
            new VibrationEffect$SemMagnitudeType();
    public static final VibrationEffect$SemMagnitudeType TYPE_MAX =
            new VibrationEffect$SemMagnitudeType();

    public VibrationEffect$SemMagnitudeType() {
    }
}
