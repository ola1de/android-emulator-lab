package com.samsung.android.knox;

import android.content.Context;
import android.os.Bundle;

import java.util.ArrayList;
import java.util.List;

/**
 * Stub for Samsung's Knox persona manager (absent in WayDroid-ATV).
 *
 * Surface taken from dexdump invoke refs across the Tab bundle
 * (17 APKs reference this class; run 50748974142 crash:
 * com.samsung.android.app.contacts AccountChangeListener FATAL
 * NoClassDefFoundError SemPersonaManager).
 *
 * There is no Knox / Secure Folder on this runtime, so every query
 * answers "no persona": ids are never Knox ids, no DAR dual
 * encryption, empty Knox id/menu lists, empty info bundles. Apps
 * that gate Knox-only UI on these calls simply hide that UI.
 * Instances are normally obtained via getSystemService("persona")
 * on Samsung firmware; here the service does not exist, so callers
 * that cast a null service result may still fail in their own
 * null handling -- this stub only restores class linkage and the
 * static/virtual query surface.
 */
public class SemPersonaManager {

    private static final SemPersonaManager INSTANCE = new SemPersonaManager();

    public SemPersonaManager() {
    }

    /**
     * Singleton returned by the framework patch for
     * getSystemService("persona") (apps cast the result non-null;
     * the real Samsung persona service does not exist here).
     */
    public static SemPersonaManager getInstance() {
        return INSTANCE;
    }

    /** Focused persona id; 0 = personal/owner space (no Knox focus). */
    public int getFocusedKnoxId() {
        return 0;
    }

    /** Knox persona ids; none exist on this runtime. */
    public List<Integer> getKnoxIds(boolean includeHidden) {
        return new ArrayList<>();
    }

    /** "Move to Knox" menu entries; none without a Knox container. */
    public ArrayList<Object> getMoveToKnoxMenuList(Context context) {
        return new ArrayList<>();
    }

    public static Bundle getKnoxInfoForApp(Context context) {
        return new Bundle();
    }

    public static Bundle getKnoxInfoForApp(Context context, String packageName) {
        return new Bundle();
    }

    public static String getPersonaName(Context context, int personaId) {
        return "";
    }

    public static boolean isKnoxId(int id) {
        return false;
    }

    public static boolean isSecureFolderId(int id) {
        return false;
    }

    public static boolean isDarDualEncrypted(int id) {
        return false;
    }

    public static boolean isDarDualEncryptionEnabled(int id) {
        return false;
    }
}
