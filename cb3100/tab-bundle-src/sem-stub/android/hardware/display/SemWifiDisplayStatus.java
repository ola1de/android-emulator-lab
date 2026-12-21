package android.hardware.display;

/**
 * Stub for Samsung's SemWifiDisplayStatus (absent in LineageOS/WayDroid).
 * Reports no displays, not scanning.
 */
public class SemWifiDisplayStatus {

    public SemWifiDisplayStatus() {
    }

    public SemWifiDisplay getActiveDisplay() {
        return null;
    }

    public int getActiveDisplayState() {
        return 0;
    }

    public int getConnectedState() {
        return 0;
    }

    public SemWifiDisplay[] getDisplays() {
        return new SemWifiDisplay[0];
    }

    public int getFeatureState() {
        return 0;
    }

    public boolean isScanning() {
        return false;
    }
}
