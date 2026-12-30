# Niva Clinic for Android

This is the Flutter version of the clinic portal. It uses the existing Go server and its Supabase database. Use your regular clinic email and password. There is no separate mobile account or copy of patient records. See the [feature guide](FEATURES.md) for screen-by-screen coverage.

## Connect an Android phone by USB

The clinic server currently listens on the PC's loopback address. An installed APK needs a connection to that server to work. This method leaves the PC's network settings unchanged.

1. Open **Start Clinic.cmd** in the parent Niva-Dr folder on your Windows PC if the portal is not already running.
2. On the phone, enable Developer options and USB debugging. Use a USB data cable and approve debugging only for your trusted clinic PC.
3. With exactly one authorized phone connected, double-click **Install on Phone.cmd** in this folder. You can also run the command below from PowerShell in this folder. The helper checks that the portal is reachable, installs or updates the APK and connects the phone to the server.

```powershell
& '.\Connect Phone.ps1' -Install
```

4. Open **Niva Clinic**. The default connection is USB. If you changed it, tap **Connection → Use USB → Save connection**. Sign in with your existing email and password.
5. Keep the cable connected and the PC server running. Each time you reconnect, double-click **Connect Phone.cmd** or run the command below. You only need `-Install` for first installation or an update.

```powershell
& '.\Connect Phone.ps1'
```

When finished, use **Profile → Logout**, run `& '.\Connect Phone.ps1' -Disconnect` and turn off USB debugging. If you use a different PC, install Android SDK Platform Tools there first. Use `-Serial DEVICE_ID` to select one of several connected phones.

## Connect without a cable

For access away from this PC, an administrator must first serve the existing clinic API and web portal at a trusted HTTPS origin. See the [server setup](../README.md) and [example reverse proxy](../Caddyfile.example). Complete the local owner setup first and configure the matching server `PUBLIC_ORIGIN`. No public deployment is included.

In the app, tap **Connection** below the sign-in button. Enter the clinic's HTTPS address without a path, for example `https://clinic.example.in`, then tap **Save connection**. Never enter a database address, Supabase password or untrusted URL. The phone remembers only the server address. Use an address accessible to patients when sharing self-booking links.

## What the phone needs

- This APK supports Android 7.0 (API 24) and later on ARM, ARM64 and x86-64. The app requires the server for authentication, record changes, drafts and dictation. There is no offline patient database. Reopening a terminated app requires sign-in. Sign out before lending the phone to anyone.
- For dictation, allow microphone access when prompted. Whisper runs on your clinic server. Use the existing [voice setup](../Setup%20Voice.ps1) if needed. Review transcriptions before saving.
- Report photos use the phone's camera app. The system file picker, PDF save dialog, print service, dialer and WhatsApp open when requested. Exported files remain wherever you save them. Release builds protect clinic screens from screenshots and recent-app previews.
- Automated messages and appointment confirmations depend on server-side [messaging configuration](../MESSAGING.md). Opening a chat leaves the message for review. A profile phone number alone cannot send automatic messages.

## Development and signed updates

The source lives in `lib`, `android`, `assets` and `test`. The Android bridge is in `android/app/src/main/java/in/nivaclinic/niva_clinic`. The Flutter UI uses the portal's Inter typefaces, icons, compact spacing, 8 px corners, Indian date and currency formats, and five mobile navigation tabs.

This build used Flutter 3.47.2, Dart 3.13.2, JDK 21 and Android SDK on Windows. Set `JAVA_HOME` and `ANDROID_HOME` if needed and put Flutter on your PATH. A fresh build needs network access for the Android and Flutter dependencies.

```powershell
flutter pub get
dart analyze
flutter test
& '.\Build APK.ps1'
```

The script builds and verifies **Niva-Clinic.apk**. It reads the version from `pubspec.yaml`. Increase the build number after the plus sign before distributing updates. The default signing key stays in `%LOCALAPPDATA%\NivaClinic\android-signing`. Its password is protected by Windows for the current user on this computer. Keep a secure backup of the key and its password separately before moving to another PC. The source archive excludes signing credentials. To supply your own compatible PKCS12 keystore (alias `niva`), set `NIVA_KEYSTORE` and `NIVA_KEY_PASSWORD` in your private build environment. Android updates require the original signing key.

Use a separate test server and synthetic records for development. Do not connect test automation to a working clinic database. To run the debug build against an isolated server on PC port 18787, select a dedicated emulator and use `adb -s EMULATOR_ID reverse tcp:8787 tcp:18787` before launching the app. Use test recipients only when checking communication features.
