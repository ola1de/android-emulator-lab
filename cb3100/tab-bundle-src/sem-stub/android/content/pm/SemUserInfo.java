package android.content.pm;

import android.os.UserHandle;

/**
 * Stub for Samsung's SemUserInfo (absent in LineageOS/WayDroid).
 * The patched UserManager.semGetSemUserInfo returns null; these accessors
 * exist so app code referencing the type resolves.
 */
public class SemUserInfo {

    public SemUserInfo() {
    }

    public UserHandle getUserHandle() {
        return null;
    }

    public boolean hasFlags(int flags) {
        return false;
    }

    public boolean isSecondNumberMode() {
        return false;
    }
}
