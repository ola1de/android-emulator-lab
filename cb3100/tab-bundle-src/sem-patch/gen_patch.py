#!/usr/bin/env python3
"""Generate the Samsung sem* framework-method patch spec.

Reads sem-surface.txt (dexdump invoke/field refs to Samsung sem* members
on AOSP android.* classes, harvested from every bundle APK) and emits a
JSON spec: per class, fields to add and smali method blocks to append.

Bodies: honest defaults (no-op / 0 / false / null) except the OVERRIDES
below, which delegate to the closest AOSP equivalent where one exists.
These stubs restore *linkage* so Samsung apps run; Samsung-only features
(pop-over windows, DLNA, fine volume, CSC gating) stay inert.
"""
import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
SURFACE = HERE / "sem-surface.txt"

INVOKE_RE = re.compile(
    r"^invoke-(static|virtual|super|interface|direct)\s+"
    r"(L[^;]+;)\.([A-Za-z0-9_$]+):(\([^)]*\)\S+)$")
FIELD_RE = re.compile(
    r"^[is][gp]ut\S*\s+\S+,\s*(L[^;]+;)\.([A-Za-z0-9_$]+):(\S+)$")

UID_MATH = """    invoke-static {{}}, Landroid/os/{cls};->{m}()I
    move-result v0
    const v1, 0x186a0
    div-int/2addr v0, v1
    return v0"""

# key: "Lclass;->name(proto)ret" -> (locals, body)
OVERRIDES = {
    "Landroid/os/UserHandle;->semGetMyUserId()I": (2, UID_MATH.format(cls="Process", m="myUid")),
    "Landroid/os/UserHandle;->semGetCallingUserId()I": (2, UID_MATH.format(cls="Binder", m="getCallingUid")),
    "Landroid/os/UserHandle;->semGetUserId(I)I": (2, """    move v0, p0
    const v1, 0x186a0
    div-int/2addr v0, v1
    return v0"""),
    "Landroid/os/UserHandle;->semOf(I)Landroid/os/UserHandle;": (1, """    invoke-static {{p0}}, Landroid/os/UserHandle;->of(I)Landroid/os/UserHandle;
    move-result-object v0
    return-object v0"""),
    "Landroid/os/UserHandle;->semGetIdentifier()I": (1, """    invoke-virtual {{p0}}, Landroid/os/UserHandle;->getIdentifier()I
    move-result v0
    return v0"""),
    "Landroid/app/ActivityManager;->semGetCurrentUser()I": (2, UID_MATH.format(cls="Process", m="myUid")),
    "Landroid/app/ActivityManager;->semForceStopPackage(Ljava/lang/String;)V": (0, """    invoke-virtual {{p0, p1}}, Landroid/app/ActivityManager;->forceStopPackage(Ljava/lang/String;)V
    return-void"""),
    "Landroid/app/ActivityManager;->semRemoveTask(II)Z": (1, """    invoke-virtual {{p0, p1}}, Landroid/app/ActivityManager;->removeTask(I)Z
    move-result v0
    return v0"""),
    "Landroid/app/Activity;->semIsResumed()Z": (1, """    const/4 v0, 0x1
    return v0"""),
    # Run 50845045279: HoneyBoard FATAL NoSuchMethodError
    # AudioAttributes$Builder.semAddAudioTag(String). AOSP Builder
    # has addTag(String) with the same builder-return contract.
    "Landroid/media/AudioAttributes$Builder;->semAddAudioTag(Ljava/lang/String;)Landroid/media/AudioAttributes$Builder;": (1, """    invoke-virtual {{p0, p1}}, Landroid/media/AudioAttributes$Builder;->addTag(Ljava/lang/String;)Landroid/media/AudioAttributes$Builder;
    move-result-object v0
    return-object v0"""),
    "Landroid/app/Activity;->semOverridePendingTransition(II)V": (0, """    invoke-virtual {{p0, p1, p2}}, Landroid/app/Activity;->overridePendingTransition(II)V
    return-void"""),
    "Landroid/app/ActivityOptions;->semSetPopOverOptions([I[I[Landroid/graphics/Point;[I)Landroid/app/ActivityOptions;": (0, """    return-object p0"""),
    "Landroid/app/ActivityOptions;->semSetChooserPopOverPosition(I)Landroid/app/ActivityOptions;": (0, """    return-object p0"""),
    "Landroid/app/KeyguardManager;->semIsKeyguardShowingAndNotOccluded()Z": (1, """    invoke-virtual {{p0}}, Landroid/app/KeyguardManager;->isKeyguardLocked()Z
    move-result v0
    return v0"""),
    "Landroid/bluetooth/BluetoothAdapter;->semIsBleEnabled()Z": (1, """    invoke-virtual {{p0}}, Landroid/bluetooth/BluetoothAdapter;->isEnabled()Z
    move-result v0
    return v0"""),
    "Landroid/bluetooth/BluetoothDevice;->semGetAliasName()Ljava/lang/String;": (1, """    invoke-virtual {{p0}}, Landroid/bluetooth/BluetoothDevice;->getName()Ljava/lang/String;
    move-result-object v0
    return-object v0"""),
    "Landroid/content/ClipData;->semGetItems()Ljava/util/ArrayList;": (4, """    new-instance v0, Ljava/util/ArrayList;
    invoke-direct {{v0}}, Ljava/util/ArrayList;-><init>()V
    invoke-virtual {{p0}}, Landroid/content/ClipData;->getItemCount()I
    move-result v1
    const/4 v2, 0x0
    :sem_loop
    if-ge v2, v1, :sem_done
    invoke-virtual {{p0, v2}}, Landroid/content/ClipData;->getItemAt(I)Landroid/content/ClipData$Item;
    move-result-object v3
    invoke-virtual {{v0, v3}}, Ljava/util/ArrayList;->add(Ljava/lang/Object;)Z
    add-int/lit8 v2, v2, 0x1
    goto :sem_loop
    :sem_done
    return-object v0"""),
    "Landroid/content/Context;->semStartServiceAsUser(Landroid/content/Intent;Landroid/os/UserHandle;)Landroid/content/ComponentName;": (1, """    invoke-virtual {{p0, p1}}, Landroid/content/Context;->startService(Landroid/content/Intent;)Landroid/content/ComponentName;
    move-result-object v0
    return-object v0"""),
    "Landroid/content/Context;->semCreatePackageContextAsUser(Ljava/lang/String;ILandroid/os/UserHandle;)Landroid/content/Context;": (1, """    invoke-virtual {{p0, p1, p2}}, Landroid/content/Context;->createPackageContext(Ljava/lang/String;I)Landroid/content/Context;
    move-result-object v0
    return-object v0"""),
    "Landroid/content/ContentResolver;->semGetSyncStatusInfo(Landroid/accounts/Account;Ljava/lang/String;)Landroid/content/SemSyncStatusInfo;": (1, """    new-instance v0, Landroid/content/SemSyncStatusInfo;
    invoke-direct {{v0}}, Landroid/content/SemSyncStatusInfo;-><init>()V
    return-object v0"""),
    "Landroid/content/pm/LauncherActivityInfo;->semGetBadgedIconForIconTray(I)Landroid/graphics/drawable/Drawable;": (1, """    invoke-virtual {{p0, p1}}, Landroid/content/pm/LauncherActivityInfo;->getBadgedIcon(I)Landroid/graphics/drawable/Drawable;
    move-result-object v0
    return-object v0"""),
    "Landroid/content/pm/PackageManager;->semGetActivityIconForIconTray(Landroid/content/ComponentName;I)Landroid/graphics/drawable/Drawable;": (1, """    invoke-virtual {{p0, p1}}, Landroid/content/pm/PackageManager;->getActivityIcon(Landroid/content/ComponentName;)Landroid/graphics/drawable/Drawable;
    move-result-object v0
    return-object v0"""),
    "Landroid/content/pm/PackageManager;->semGetApplicationIconForIconTray(Landroid/content/pm/ApplicationInfo;I)Landroid/graphics/drawable/Drawable;": (1, """    invoke-virtual {{p0, p1}}, Landroid/content/pm/PackageManager;->getApplicationIcon(Landroid/content/pm/ApplicationInfo;)Landroid/graphics/drawable/Drawable;
    move-result-object v0
    return-object v0"""),
    "Landroid/content/pm/PackageManager;->semGetApplicationIconForIconTray(Ljava/lang/String;I)Landroid/graphics/drawable/Drawable;": (1, """    :sem_try_start
    invoke-virtual {{p0, p1}}, Landroid/content/pm/PackageManager;->getApplicationIcon(Ljava/lang/String;)Landroid/graphics/drawable/Drawable;
    move-result-object v0
    return-object v0
    :sem_try_end
    .catch Landroid/content/pm/PackageManager$NameNotFoundException; {{:sem_try_start .. :sem_try_end}} :sem_catch
    :sem_catch
    const/4 v0, 0x0
    return-object v0"""),
    "Landroid/content/pm/PackageManager;->semGetDrawableForIconTray(Landroid/graphics/drawable/Drawable;I)Landroid/graphics/drawable/Drawable;": (0, """    return-object p1"""),
    "Landroid/content/pm/PackageManager;->semGetInstalledPackagesAsUser(Landroid/content/pm/PackageManager$PackageInfoFlags;I)Ljava/util/List;": (1, """    invoke-virtual {{p0, p1}}, Landroid/content/pm/PackageManager;->getInstalledPackages(Landroid/content/pm/PackageManager$PackageInfoFlags;)Ljava/util/List;
    move-result-object v0
    return-object v0"""),
    "Landroid/content/pm/PackageManager;->semGetPackageInfoAsUser(Ljava/lang/String;II)Landroid/content/pm/PackageInfo;": (1, """    :sem_try_start
    invoke-virtual {{p0, p1, p2}}, Landroid/content/pm/PackageManager;->getPackageInfo(Ljava/lang/String;I)Landroid/content/pm/PackageInfo;
    move-result-object v0
    return-object v0
    :sem_try_end
    .catch Landroid/content/pm/PackageManager$NameNotFoundException; {{:sem_try_start .. :sem_try_end}} :sem_catch
    :sem_catch
    const/4 v0, 0x0
    return-object v0"""),
    "Landroid/content/pm/PackageManager;->semGetUnsuspendablePackages([Ljava/lang/String;)[Ljava/lang/String;": (0, """    return-object p1"""),
    "Landroid/content/pm/PackageManager;->semQueryIntentActivitiesAsUser(Landroid/content/Intent;II)Ljava/util/List;": (1, """    invoke-virtual {{p0, p1, p2}}, Landroid/content/pm/PackageManager;->queryIntentActivities(Landroid/content/Intent;I)Ljava/util/List;
    move-result-object v0
    return-object v0"""),
    "Landroid/graphics/Bitmap;->semSetTag(Ljava/lang/Object;)V": (0, """    iput-object p1, p0, Landroid/graphics/Bitmap;->semTag:Ljava/lang/Object;
    return-void"""),
    "Landroid/graphics/Bitmap;->semGetTag()Ljava/lang/Object;": (1, """    iget-object v0, p0, Landroid/graphics/Bitmap;->semTag:Ljava/lang/Object;
    return-object v0"""),
    # Calculator FATAL run 51210629334: Kotlin NPE
    # semGetFontPathOfCurrentFontStyle(...) must not be null.
    # No Samsung font stack here; AOSP Roboto is the honest fallback.
    "Landroid/graphics/Typeface;->semGetFontPathOfCurrentFontStyle(Landroid/content/Context;I)Ljava/lang/String;": (1, """    const-string v0, "/system/fonts/Roboto-Regular.ttf"
    return-object v0"""),
    "Landroid/graphics/Typeface;->semIsDefaultFontStyle()Z": (1, """    const/4 v0, 0x1
    return v0"""),
    "Landroid/hardware/display/DisplayManager;->semGetWifiDisplayStatus()Landroid/hardware/display/SemWifiDisplayStatus;": (1, """    new-instance v0, Landroid/hardware/display/SemWifiDisplayStatus;
    invoke-direct {{v0}}, Landroid/hardware/display/SemWifiDisplayStatus;-><init>()V
    return-object v0"""),
    "Landroid/hardware/input/InputManager;->semInjectInputEvent(Landroid/view/InputEvent;I)Z": (1, """    invoke-virtual {{p0, p1, p2}}, Landroid/hardware/input/InputManager;->injectInputEvent(Landroid/view/InputEvent;I)Z
    move-result v0
    return v0"""),
    "Landroid/hardware/input/InputManager;->semGetLidState()I": (1, """    const/4 v0, -0x1
    return v0"""),
    "Landroid/media/AudioDeviceInfo;->semGetAddress()Ljava/lang/String;": (1, """    invoke-virtual {{p0}}, Landroid/media/AudioDeviceInfo;->getAddress()Ljava/lang/String;
    move-result-object v0
    return-object v0"""),
    "Landroid/media/AudioManager;->semGetActiveStreamType()I": (1, """    const/4 v0, 0x3
    return v0"""),
    "Landroid/media/AudioManager;->semGetStreamType(I)I": (1, """    move v0, p0
    return v0"""),
    "Landroid/media/AudioManager;->semGetFineVolume(I)I": (1, """    invoke-virtual {{p0, p1}}, Landroid/media/AudioManager;->getStreamVolume(I)I
    move-result v0
    return v0"""),
    "Landroid/media/AudioManager;->semGetFineVolume(Landroid/bluetooth/BluetoothDevice;I)I": (1, """    invoke-virtual {{p0, p2}}, Landroid/media/AudioManager;->getStreamVolume(I)I
    move-result v0
    return v0"""),
    "Landroid/media/AudioManager;->semSetFineVolume(III)V": (1, """    const/4 v0, 0x0
    invoke-virtual {{p0, p1, p2, v0}}, Landroid/media/AudioManager;->setStreamVolume(III)V
    return-void"""),
    "Landroid/media/AudioManager;->semSetFineVolume(Landroid/bluetooth/BluetoothDevice;III)V": (1, """    const/4 v0, 0x0
    invoke-virtual {{p0, p2, p3, v0}}, Landroid/media/AudioManager;->setStreamVolume(III)V
    return-void"""),
    "Landroid/media/MediaPlayer;->semGetLastRenderedVideoPosition()I": (1, """    invoke-virtual {{p0}}, Landroid/media/MediaPlayer;->getCurrentPosition()I
    move-result v0
    return v0"""),
    "Landroid/media/MediaPlayer;->semSeekTo(II)V": (0, """    invoke-virtual {{p0, p1}}, Landroid/media/MediaPlayer;->seekTo(I)V
    return-void"""),
    "Landroid/media/MediaRecorder;->semGetInputSource(I)I": (1, """    move v0, p0
    return v0"""),
    "Landroid/os/PowerManager;->semGoToSleep(JII)V": (0, """    invoke-virtual {{p0, p1, p2}}, Landroid/os/PowerManager;->goToSleep(J)V
    return-void"""),
    "Landroid/os/PowerManager;->semWakeUp(JILjava/lang/String;)V": (0, """    invoke-virtual {{p0, p1, p2}}, Landroid/os/PowerManager;->wakeUp(J)V
    return-void"""),
    "Landroid/os/UserManager;->semGetSemUserInfo(I)Landroid/content/pm/SemUserInfo;": (1, """    new-instance v0, Landroid/content/pm/SemUserInfo;
    invoke-direct {{v0}}, Landroid/content/pm/SemUserInfo;-><init>()V
    return-object v0"""),
    "Landroid/os/UserManager;->semGetUsers()Ljava/util/List;": (1, """    invoke-virtual {{p0}}, Landroid/os/UserManager;->getUsers()Ljava/util/List;
    move-result-object v0
    return-object v0"""),
    "Landroid/os/UserManager;->semIsManagedProfile()Z": (1, """    invoke-virtual {{p0}}, Landroid/os/UserManager;->isManagedProfile()Z
    move-result v0
    return v0"""),
    "Landroid/os/VibrationEffect;->semCreateWaveform(IILandroid/os/VibrationEffect$SemMagnitudeType;)Landroid/os/VibrationEffect;": (3, """    int-to-long v0, p0
    const/4 v2, -0x1
    invoke-static {{v0, v1, v2}}, Landroid/os/VibrationEffect;->createOneShot(JI)Landroid/os/VibrationEffect;
    move-result-object v0
    return-object v0"""),
    "Landroid/os/storage/StorageVolume;->semGetPath()Ljava/lang/String;": (1, """    invoke-virtual {{p0}}, Landroid/os/storage/StorageVolume;->getDirectory()Ljava/io/File;
    move-result-object v0
    if-eqz v0, :sem_null
    invoke-virtual {{v0}}, Ljava/io/File;->getAbsolutePath()Ljava/lang/String;
    move-result-object v0
    return-object v0
    :sem_null
    const-string v0, ""
    return-object v0"""),
    "Landroid/telephony/PhoneNumberUtils;->semIsEmergencyNumber(ILjava/lang/String;)Z": (1, """    invoke-static {{p1}}, Landroid/telephony/PhoneNumberUtils;->isEmergencyNumber(Ljava/lang/String;)Z
    move-result v0
    return v0"""),
    "Landroid/telephony/ServiceState;->semIsEmergencyOnly()Z": (1, """    invoke-virtual {{p0}}, Landroid/telephony/ServiceState;->isEmergencyOnly()Z
    move-result v0
    return v0"""),
    "Landroid/telephony/TelephonyManager;->semGetCallState(I)I": (1, """    invoke-virtual {{p0}}, Landroid/telephony/TelephonyManager;->getCallState()I
    move-result v0
    return v0"""),
    "Landroid/telephony/TelephonyManager;->semGetNetworkType(I)I": (1, """    invoke-virtual {{p0}}, Landroid/telephony/TelephonyManager;->getNetworkType()I
    move-result v0
    return v0"""),
    "Landroid/telephony/TelephonyManager;->semGetTelephonyProperty(ILjava/lang/String;Ljava/lang/String;)Ljava/lang/String;": (0, """    return-object p2"""),
    "Landroid/text/TextUtils;->semGetPrefixCharForSpan(Landroid/text/TextPaint;Ljava/lang/CharSequence;[C)[C": (0, """    return-object p2"""),
    "Landroid/view/Display;->semGetType()I": (1, """    invoke-virtual {{p0}}, Landroid/view/Display;->getType()I
    move-result v0
    return v0"""),
    "Landroid/view/HapticFeedbackConstants;->semGetVibrationIndex(I)I": (1, """    move v0, p0
    return v0"""),
    "Landroid/view/MotionEvent;->semGetDisplayId()I": (1, """    invoke-virtual {{p0}}, Landroid/view/MotionEvent;->getDisplayId()I
    move-result v0
    return v0"""),
    "Landroid/view/accessibility/AccessibilityManager;->semIsScreenReaderEnabled()Z": (1, """    invoke-virtual {{p0}}, Landroid/view/accessibility/AccessibilityManager;->isTouchExplorationEnabled()Z
    move-result v0
    return v0"""),
    "Landroid/database/sqlite/SQLiteDatabase;->semBackupDatabaseFile(Ljava/lang/String;Ljava/lang/String;)I": (1, """    const/4 v0, -0x1
    return v0"""),
}

EXTRA_FIELDS = {
    "Landroid/view/WindowManager$LayoutParams;": [
        ".field public semExtensionFlags:I",
    ],
    "Landroid/window/TransitionFilter$Requirement;": [
        ".field public mActivityType:I",
        ".field public mWindowingMode:I",
        ".field public mType:I",
        ".field public mFlags:I",
        ".field public mNotFlags:I",
        ".field public mMustBeTop:Z",
        ".field public mMustBeTask:Z",
        ".field public mMustHaveLeash:Z",
        ".field public mTopActivity:Landroid/content/ComponentName;",
        ".field public mTopActivityName:Ljava/lang/String;",
        ".field public mPackageName:Ljava/lang/String;",
        ".field public mComponentName:Landroid/content/ComponentName;",
        ".field public mModes:[I",
        ".field public mTypes:[I",
        ".field public mActivityTypes:[I",
        ".field public mWindowingModes:[I",
    ],
    # Launcher FATAL iter32 lab 51725421506: TransitionFilter fields.
    "Landroid/window/TransitionFilter;": [
        ".field public mFlags:I",
        ".field public mNotFlags:I",
        ".field public mType:I",
        ".field public mNotType:I",
        ".field public mMode:I",
        ".field public mNotMode:I",
        ".field public mRequirements:[Landroid/window/TransitionFilter$Requirement;",
    ],
    # Launcher FATAL run 51165197123 (next after DeviceStateManager
    # whitelist fix): AppWidgetProviderInfo.semConfigure field.
    "Landroid/appwidget/AppWidgetProviderInfo;": [
        ".field public semConfigure:Landroid/content/ComponentName;",
    ],
    "Landroid/content/res/Configuration;": [
        ".field public semDesktopModeEnabled:I",
        ".field public semDisplayDeviceType:I",
        ".field public semButtonShapeEnabled:I",
        ".field public semMobileKeyboardCovered:I",
        # Launcher FATAL run 51340176380: reflective
        # Configuration.windowConfiguration absent in A16 ATV.
        ".field public windowConfiguration:Landroid/app/WindowConfiguration;",
    ],
    "Landroid/app/Notification;": [
        ".field public semFlags:I",
        ".field public semPriority:I",
    ],
    "Landroid/graphics/Bitmap;": [
        ".field private semTag:Ljava/lang/Object;",
    ],
    # Samsung version fields on Build$VERSION (run 50748974142:
    # HoneyBoard FATAL NoSuchFieldError SEM_INT; bundle-wide dexdump
    # shows SEM_INT / SEM_PLATFORM_INT / SEM_FIRST_SDK_INT referenced
    # by 20+ APKs). Values follow Samsung's encoding for the Tab base
    # (One UI 9.0 / Android 16): SEM_INT 900000 = One UI 9.0,
    # SEM_PLATFORM_INT 160000 = Android 16 platform,
    # SEM_FIRST_SDK_INT 36 = first shipped SDK (API 36). These are
    # honest approximations for feature gating, not Samsung firmware
    # values read from a real SM-X946B.
    "Landroid/os/Build$VERSION;": [
        ".field public static final SEM_INT:I = 0xdbba0",
        ".field public static final SEM_PLATFORM_INT:I = 0x27100",
        ".field public static final SEM_FIRST_SDK_INT:I = 0x24",
    ],
    # Samsung all-users handle alias (run 50819091221: HoneyBoard
    # FATAL NoSuchFieldError UserHandle.SEM_ALL after the priv-app
    # placement fixed WRITE_SECURE_SETTINGS). HoneyBoard passes
    # SEM_ALL to Context.sendBroadcastAsUser; AOSP UserHandle.ALL
    # (USER_ALL=-1) is the equivalent all-users handle.
    # patch_framework assigns SEM_ALL=ALL in UserHandle.<clinit>
    # immediately after ALL is created.
    "Landroid/os/UserHandle;": [
        ".field public static final SEM_ALL:Landroid/os/UserHandle;",
        # MyFiles FATAL run 50954093477: SEM_OWNER alias of AOSP
        # OWNER (user 0), assigned in <clinit> by patch_framework.
        ".field public static final SEM_OWNER:Landroid/os/UserHandle;",
    ],
}


EXTRA_METHODS = {
    # Launcher FATAL run 51389130150: reflective
    # WindowConfiguration.getBounds absent in A16 ATV.
    "Landroid/app/WindowConfiguration;": [
        ".method public getBounds()Landroid/graphics/Rect;\n"
        "    .locals 1\n"
        "    new-instance v0, Landroid/graphics/Rect;\n"
        "    invoke-direct {v0}, Landroid/graphics/Rect;-><init>()V\n"
        "    return-object v0\n"
        ".end method",
        ".method public getMaxBounds()Landroid/graphics/Rect;\n"
        "    .locals 1\n"
        "    new-instance v0, Landroid/graphics/Rect;\n"
        "    invoke-direct {v0}, Landroid/graphics/Rect;-><init>()V\n"
        "    return-object v0\n"
        ".end method",
        # Iter21 BUG: these were added under EXTRA_FIELDS
        # AppWidgetProviderInfo, never landed on WindowConfiguration.
        # Iter22: correct class; existing blacklist definitions get
        # promoted to whitelist by patch_framework dedup logic.
        ".method public getAppBounds()Landroid/graphics/Rect;\n"
        "    .locals 1\n"
        "    new-instance v0, Landroid/graphics/Rect;\n"
        "    invoke-direct {v0}, Landroid/graphics/Rect;-><init>()V\n"
        "    return-object v0\n"
        ".end method",
        ".method public getMaxAppBounds()Landroid/graphics/Rect;\n"
        "    .locals 1\n"
        "    new-instance v0, Landroid/graphics/Rect;\n"
        "    invoke-direct {v0}, Landroid/graphics/Rect;-><init>()V\n"
        "    return-object v0\n"
        ".end method",
        ".method public setAppBounds(Landroid/graphics/Rect;)V\n"
        "    .locals 0\n"
        "    return-void\n"
        ".end method",
        ".method public setMaxAppBounds(Landroid/graphics/Rect;)V\n"
        "    .locals 0\n"
        "    return-void\n"
        ".end method",
        ".method public setBounds(Landroid/graphics/Rect;)V\n"
        "    .locals 0\n"
        "    return-void\n"
        ".end method",
        ".method public setMaxBounds(Landroid/graphics/Rect;)V\n"
        "    .locals 0\n"
        "    return-void\n"
        ".end method",
        ".method public getWindowingMode()I\n"
        "    .locals 1\n"
        "    const/4 v0, 0x1\n"
        "    return v0\n"
        ".end method",
        ".method public getDisplayWindowingMode()I\n"
        "    .locals 1\n"
        "    const/4 v0, 0x1\n"
        "    return v0\n"
        ".end method",
        ".method public getActivityType()I\n"
        "    .locals 1\n"
        "    const/4 v0, 0x1\n"
        "    return v0\n"
        ".end method",
        ".method public setWindowingMode(I)V\n"
        "    .locals 0\n"
        "    return-void\n"
        ".end method",
        ".method public setDisplayWindowingMode(I)V\n"
        "    .locals 0\n"
        "    return-void\n"
        ".end method",
        ".method public setActivityType(I)V\n"
        "    .locals 0\n"
        "    return-void\n"
        ".end method",
        ".method public isAlwaysOnTop()Z\n"
        "    .locals 1\n"
        "    const/4 v0, 0x0\n"
        "    return v0\n"
        ".end method",
        ".method public setAlwaysOnTop(Z)V\n"
        "    .locals 0\n"
        "    return-void\n"
        ".end method",
        ".method public getRotation()I\n"
        "    .locals 1\n"
        "    const/4 v0, 0x0\n"
        "    return v0\n"
        ".end method",
        ".method public setRotation(I)V\n"
        "    .locals 0\n"
        "    return-void\n"
        ".end method",
    ],
    # Calendar FATAL run 51259219576: Settings$System.semGetIntForUser
    # missing (not in sem-surface harvest). Delegate to AOSP hidden
    # getIntForUser with same signature shape.
    "Landroid/provider/Settings$System;": [
        ".method public static semGetIntForUser(Landroid/content/ContentResolver;Ljava/lang/String;II)I\n"
        "    .locals 1\n"
        "    invoke-static {p0, p1, p2, p3}, Landroid/provider/Settings$System;->getIntForUser(Landroid/content/ContentResolver;Ljava/lang/String;II)I\n"
        "    move-result v0\n"
        "    return v0\n"
        ".end method",
        ".method public static semGetStringForUser(Landroid/content/ContentResolver;Ljava/lang/String;I)Ljava/lang/String;\n"
        "    .locals 1\n"
        "    invoke-static {p0, p1, p2}, Landroid/provider/Settings$System;->getStringForUser(Landroid/content/ContentResolver;Ljava/lang/String;I)Ljava/lang/String;\n"
        "    move-result-object v0\n"
        "    return-object v0\n"
        ".end method",
    ],
    # Launcher FATAL run 51049206325: DeviceStateManagerWrapper
    # constructs DeviceStateManager() directly (Samsung framework
    # has a public no-arg ctor; AOSP only Context ctor). Fields stay
    # null; wrapper calls may degrade, iterate on next FATAL.
    # Launcher FATAL run 51191046086: FoldStateListener ctor.
    "Landroid/hardware/devicestate/DeviceStateManager$FoldStateListener;": [
        ".method public constructor <init>(Landroid/content/Context;Ljava/util/function/Consumer;)V\n"
        "    .locals 1\n"
        "    invoke-direct {p0}, Ljava/lang/Object;-><init>()V\n"
        "    return-void\n"
        ".end method",
    ],
    # Launcher FATAL iter22 lab 51469875745: PredictiveBackAnimationController
    # constructs BackProgressAnimator() directly; A16 ATV has no public
    # no-arg ctor. Existing non-public def promotes via patch_framework.
    # Launcher FATAL iter28 lab 51635565685: ScTransactionCompat.
    "Landroid/view/SurfaceControl$Transaction;": [
        ".method public static getDefaultApplyToken()Landroid/os/IBinder;\n    .locals 1\n    const/4 v0, 0x0\n    return-object v0\n.end method",
        ".method public setApplyToken(Landroid/os/IBinder;)Landroid/view/SurfaceControl$Transaction;\n    .locals 0\n    return-object p0\n.end method",
        ".method public static setDefaultApplyToken(Landroid/os/IBinder;)V\n    .locals 0\n    return-void\n.end method",
    ],
    # Launcher FATAL iter30 lab 51684638900: RemoteAnimationRunnerCompat.
    "Landroid/window/RemoteTransitionStub;": [
        ".method public constructor <init>()V\n    .locals 0\n    invoke-direct {p0}, Landroid/os/Binder;-><init>()V\n    return-void\n.end method",
    ],
    # Launcher FATAL iter31 lab 51704776385: ShellTransitionManager.
    "Landroid/window/TransitionFilter;": [
        ".method public constructor <init>()V\n    .locals 0\n    invoke-direct {p0}, Ljava/lang/Object;-><init>()V\n    return-void\n.end method",
    ],
    # Launcher FATAL iter33 lab 51748397964: TransitionFilter$Requirement.
    "Landroid/window/TransitionFilter$Requirement;": [
        ".method public constructor <init>()V\n    .locals 0\n    invoke-direct {p0}, Ljava/lang/Object;-><init>()V\n    return-void\n.end method",
    ],
    # Launcher FATAL iter37 lab 51835050111: ContextCompat.
    "Landroid/content/Context;": [
        ".method public getIApplicationThread()Landroid/app/IApplicationThread;\n    .locals 1\n    const/4 v0, 0x0\n    return-object v0\n.end method",
    ],
    # Launcher FATAL iter40 lab 51877838744: ShellTransitionManager.
    "Landroid/window/RemoteTransition;": [
        ".method public constructor <init>(Landroid/window/IRemoteTransition;Landroid/app/IApplicationThread;Ljava/lang/String;)V\n    .locals 0\n    invoke-direct {p0}, Ljava/lang/Object;-><init>()V\n    return-void\n.end method",
    ],
    # Launcher FATAL iter41 lab 51894237064: PredictiveBack register.
    "Landroid/window/IOnBackInvokedCallback$Stub;": [
        ".method public constructor <init>()V\n    .locals 0\n    invoke-direct {p0}, Landroid/os/Binder;-><init>()V\n    return-void\n.end method",
    ],
    # Launcher FATAL iter42 lab 51912410065: AppWidgetHostCompat.
    "Landroid/appwidget/AppWidgetHost;": [
        ".method public setInteractionHandler(Landroid/widget/RemoteViews$InteractionHandler;)V\n    .locals 0\n    return-void\n.end method",
        ".method public getInteractionHandler()Landroid/widget/RemoteViews$InteractionHandler;\n    .locals 1\n    const/4 v0, 0x0\n    return-object v0\n.end method",
    ],
    # Launcher FATAL iter43 lab 51930471312: SemWrapperKt.
    "Landroid/view/WindowManager$LayoutParams;": [
        ".method public semClearExtensionFlags(I)V\n    .locals 0\n    return-void\n.end method",
        ".method public semAddExtensionFlags(I)V\n    .locals 0\n    return-void\n.end method",
        ".method public semSetExtensionFlags(I)V\n    .locals 0\n    return-void\n.end method",
        ".method public semGetExtensionFlags()I\n    .locals 1\n    const/4 v0, 0x0\n    return v0\n.end method",
    ],
    # Launcher FATAL iter44 lab 51948227636: WindowManagerWrapper.
    "Landroid/view/IWindowManager;": [
        ".method public getTopFocusedDisplayId()I\n    .locals 1\n    const/4 v0, 0x0\n    return v0\n.end method",
        ".method public getFocusedDisplayId()I\n    .locals 1\n    const/4 v0, 0x0\n    return v0\n.end method",
    ],
    # Launcher FATAL iter46 lab 51994470055: ActivityManagerWrapper.
    "Landroid/app/ActivityTaskManager;": [
        ".method public static getInstance()Landroid/app/ActivityTaskManager;\n    .locals 1\n    new-instance v0, Landroid/app/ActivityTaskManager;\n    invoke-direct {v0}, Landroid/app/ActivityTaskManager;-><init>()V\n    return-object v0\n.end method",
    ],
    "Lcom/android/internal/jank/InteractionJankMonitor;": [
        ".method public static getInstance()Lcom/android/internal/jank/InteractionJankMonitor;\n    .locals 1\n    const/4 v0, 0x0\n    return-object v0\n.end method",
        ".method public cancel(I)Z\n    .locals 1\n    const/4 v0, 0x0\n    return v0\n.end method",
        ".method public begin(Landroid/view/View;I)Z\n    .locals 1\n    const/4 v0, 0x0\n    return v0\n.end method",
        ".method public end(I)Z\n    .locals 1\n    const/4 v0, 0x0\n    return v0\n.end method",
    ],
    "Landroid/window/BackProgressAnimator;": [
        ".method public constructor <init>()V\n"
        "    .locals 0\n"
        "    invoke-direct {p0}, Ljava/lang/Object;-><init>()V\n"
        "    return-void\n"
        ".end method",
        # Iter27 lab 51607912133 FATAL reset()V; broad no-op surface.
        ".method public reset()V\n    .locals 0\n    return-void\n.end method",
        ".method public startBackProgress(Landroid/window/BackEvent;)V\n    .locals 0\n    return-void\n.end method",
        ".method public updateBackProgress(Landroid/window/BackEvent;)V\n    .locals 0\n    return-void\n.end method",
        ".method public onBackCancelled()V\n    .locals 0\n    return-void\n.end method",
        ".method public onBackInvoked()V\n    .locals 0\n    return-void\n.end method",
        ".method public cancelBack()V\n    .locals 0\n    return-void\n.end method",
        ".method public finishBack()V\n    .locals 0\n    return-void\n.end method",
    ],
    # Launcher FATAL iter23 lab 51496689217: QuickStepContract calls
    # ScreenDecorationsUtils.supportsRoundedCornersOnWindows(Resources).
    "Lcom/android/internal/policy/ScreenDecorationsUtils;": [
        ".method public static supportsRoundedCornersOnWindows(Landroid/content/res/Resources;)Z\n"
        "    .locals 1\n"
        "    const/4 v0, 0x0\n"
        "    return v0\n"
        ".end method",
        ".method public static getWindowCornerRadius(Landroid/content/res/Resources;)F\n"
        "    .locals 1\n"
        "    const/4 v0, 0x0\n"
        "    return v0\n"
        ".end method",
        ".method public static getWindowCornerPadding(Landroid/content/res/Resources;)F\n"
        "    .locals 1\n"
        "    const/4 v0, 0x0\n"
        "    return v0\n"
        ".end method",
        # Iter24 lab 51523438873: Context overloads (QuickStepContract).
        ".method public static supportsRoundedCornersOnWindows(Landroid/content/Context;)Z\n"
        "    .locals 1\n"
        "    const/4 v0, 0x0\n"
        "    return v0\n"
        ".end method",
        ".method public static getWindowCornerRadius(Landroid/content/Context;)F\n"
        "    .locals 1\n"
        "    const/4 v0, 0x0\n"
        "    return v0\n"
        ".end method",
        ".method public static getWindowCornerPadding(Landroid/content/Context;)F\n"
        "    .locals 1\n"
        "    const/4 v0, 0x0\n"
        "    return v0\n"
        ".end method",
    ],
    "Landroid/hardware/devicestate/DeviceStateManager;": [
        ".method public constructor <init>()V\n"
        "    .locals 0\n"
        "    invoke-direct {p0}, Ljava/lang/Object;-><init>()V\n"
        "    return-void\n"
        ".end method",
    ],
}


def default_body(ret):
    if ret == "V":
        return 0, "    return-void"
    if ret in ("Z", "B", "S", "C", "I"):
        return 1, "    const/4 v0, 0x0\n    return v0"
    if ret == "F":
        return 1, "    const/4 v0, 0x0\n    return v0"
    if ret in ("J", "D"):
        return 2, "    const-wide/16 v0, 0x0\n    return-wide v0"
    return 1, "    const/4 v0, 0x0\n    return-object v0"


def main():
    methods = {}   # (cls, name, proto) -> static bool
    fields = {}    # cls -> set of ".field ..." lines
    for raw in SURFACE.read_text().splitlines():
        line = raw.strip()
        m = INVOKE_RE.match(line)
        if m:
            kind, cls, name, proto = m.groups()
            key = (cls, name, proto)
            methods[key] = methods.get(key, False) or kind == "static"
            continue
        m = FIELD_RE.match(line)
        if m:
            cls, name, typ = m.groups()
            fields.setdefault(cls, set()).add(f".field public {name}:{typ}")
    for cls, fl in EXTRA_FIELDS.items():
        for f in fl:
            assert f.startswith(".field "), f"EXTRA_FIELDS non-field in {cls}: {f[:60]}"
        fields.setdefault(cls, set()).update(fl)

    spec = {}
    for (cls, name, proto), is_static in sorted(methods.items()):
        ret = proto[proto.index(")") + 1:]
        okey = f"{cls}->{name}{proto}"
        if okey in OVERRIDES:
            nlocals, body = OVERRIDES[okey]
            body = body.replace("{{", "{").replace("}}", "}")
        else:
            nlocals, body = default_body(ret)
        flags = "public static" if is_static else "public"
        block = (f".method {flags} {name}{proto}\n"
                 f"    .locals {nlocals}\n{body}\n.end method")
        spec.setdefault(cls, {"fields": [], "methods": []})["methods"].append(block)
    for cls, blocks in EXTRA_METHODS.items():
        spec.setdefault(cls, {"fields": [], "methods": []})["methods"].extend(blocks)
    for cls, fl in sorted(fields.items()):
        spec.setdefault(cls, {"fields": [], "methods": []})["fields"] = sorted(fl)

    out = HERE / "sem-patch-spec.json"
    out.write_text(json.dumps(spec, indent=1, sort_keys=True))
    n_m = sum(len(v["methods"]) for v in spec.values())
    n_f = sum(len(v["fields"]) for v in spec.values())
    print(f"spec: {len(spec)} classes, {n_m} methods, {n_f} fields -> {out}")


if __name__ == "__main__":
    main()
