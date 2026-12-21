package com.samsung.android.sepunion;

import android.app.PendingIntent;
import android.content.IntentFilter;
import android.net.Uri;

import java.util.List;

/**
 * Stub for Samsung's SEP event delegation manager (system service
 * "semeventdelegator", absent in WayDroid-ATV). Surface from
 * dexdump invoke refs in TouchWizHome/GameTools/MyFiles:
 * register/unregisterPendingIntent, registerContentUri. Apps
 * obtain it via getSystemService("semeventdelegator") with a
 * Kotlin non-null cast, so the framework patch
 * (ContextImpl.getSystemService) returns this singleton for that
 * name. Registrations are accepted and dropped: delegated
 * PendingIntents never fire (Samsung event-delegation features
 * stay off; apps' direct intent handling is unaffected).
 */
public class SemEventDelegationManager {

    private static final SemEventDelegationManager INSTANCE = new SemEventDelegationManager();

    public SemEventDelegationManager() {
    }

    public static SemEventDelegationManager getInstance() {
        return INSTANCE;
    }

    public void registerPendingIntent(IntentFilter filter, PendingIntent pendingIntent,
                                      int flags, List<String> packages) {
        // Accepted and dropped: no delegation service on this runtime.
    }

    public void unregisterPendingIntent(IntentFilter filter, PendingIntent pendingIntent) {
    }

    public void registerContentUri(Uri uri, PendingIntent pendingIntent) {
        // Accepted and dropped: no delegation service on this runtime.
    }
}
