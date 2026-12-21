@echo off
setlocal
cd /d %~dp0
set MODE=%~1
if "%MODE%"=="" set MODE=desktop
set ANDROID_SDK_ROOT=%~dp0
set ANDROID_AVD_HOME=%~dp0avd

if /i "%MODE%"=="desktop" goto desktop
if /i "%MODE%"=="tablet" goto tablet
if /i "%MODE%"=="takeover" goto takeover
if /i "%MODE%"=="desktop-takeover" goto dtakeover
goto desktop

:desktop
call :provision TabDesktop dex_wallpaper.png
call Tab-Desktop.bat
goto :eof

:tablet
call :provision Tab default_wallpaper.png
call Tab-Tablet.bat
goto :eof

:takeover
call :provision Tab default_wallpaper.png
call Tab-Takeover.bat
goto :eof

:dtakeover
call :provision TabDesktop dex_wallpaper.png
call Tab-Desktop-Takeover.bat
goto :eof

:provision
set AVDNAME=%~1
set WP=%~2
if exist "avd\%AVDNAME%.avd\provisioned.flag" goto :eof
echo ============================================================
echo  First launch: preparing your Galaxy Tab (one time only).
echo  This takes a few minutes. Please leave this window open.
echo ============================================================
if not exist "avd\%AVDNAME%.avd" mkdir "avd\%AVDNAME%.avd"
start "Galaxy Tab first boot" emulator\emulator.exe -avd %AVDNAME% -wipe-data -accel on -gpu host -memory 4096 -cores 4 -camera-back webcam0 -camera-front emulated
platform-tools\adb.exe wait-for-device
set /a TRIES=0
:waitboot
for /f %%b in ('platform-tools\adb.exe shell getprop sys.boot_completed 2^>nul') do set BOOT=%%b
if "%BOOT%"=="1" goto booted
set /a TRIES+=1
if %TRIES% GEQ 90 goto bootfail
timeout /t 10 >nul
goto waitboot
:booted
echo Tab started. Applying Tab settings...
platform-tools\adb.exe shell settings put secure user_setup_complete 1
platform-tools\adb.exe shell settings put global device_provisioned 1
platform-tools\adb.exe shell settings put global enable_freeform_support 1
platform-tools\adb.exe shell settings put global force_resizable_activities 1
platform-tools\adb.exe shell cmd package set-home-activity com.sec.android.app.launcher/com.sec.android.app.launcher.activities.LauncherActivity
if exist %WP% platform-tools\adb.exe push %WP% /sdcard/wallpaper.png >nul
platform-tools\adb.exe root >nul 2>&1
timeout /t 3 >nul
platform-tools\adb.exe shell "cp /sdcard/wallpaper.png /data/system/users/0/wallpaper && chmod 600 /data/system/users/0/wallpaper"
platform-tools\adb.exe shell stop
timeout /t 3 >nul
platform-tools\adb.exe shell start
set BOOT=
set /a TRIES=0
:waitboot2
for /f %%b in ('platform-tools\adb.exe shell getprop sys.boot_completed 2^>nul') do set BOOT=%%b
if "%BOOT%"=="1" goto booted2
set /a TRIES+=1
if %TRIES% GEQ 90 goto bootfail
timeout /t 10 >nul
goto waitboot2
:booted2
platform-tools\adb.exe shell input keyevent 3
platform-tools\adb.exe emu kill
timeout /t 5 >nul
echo provisioned> "avd\%AVDNAME%.avd\provisioned.flag"
echo First-launch preparation complete.
goto :eof
:bootfail
echo.
echo The Tab took too long to start. Common fixes:
echo   1. BIOS: restart, press F10, enable Virtualization Technology (VT-x).
echo   2. Windows: turn on "Windows Hypervisor Platform" in
echo      "Turn Windows features on or off", then restart.
echo   3. Run this shortcut again - preparation resumes automatically.
echo.
pause
goto :eof
