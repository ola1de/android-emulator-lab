package android.hardware.display;

/**
 * Stub for Samsung's SemDlnaDevice (absent in LineageOS/WayDroid).
 * No DLNA device exists in the lab; accessors return empty values.
 */
public class SemDlnaDevice {

    public SemDlnaDevice() {
    }

    public String getDeviceName() {
        return null;
    }

    public int getDlnaType() {
        return 0;
    }

    public String getUid() {
        return null;
    }

    public boolean isSwitchingDevice() {
        return false;
    }
}
