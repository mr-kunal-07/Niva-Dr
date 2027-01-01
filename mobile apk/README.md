# Niva Clinic for Android

This is the Flutter version of the clinic portal. It uses the existing Go server and its Supabase database. Use your regular clinic email and password. There is no separate mobile account or copy of patient records. See the [feature guide](FEATURES.md) for screen-by-screen coverage.

## Stay signed in

Sign in once after updating from 1.0.1. Closing the app and restarting the phone preserve your session for the remaining part of the server's eight-hour sign-in period. The app encrypts the session token with Android Keystore and verifies it online before showing the dashboard. It does not store your password or patient records. On a network failure, use **Retry connection**.

**Profile → Logout** clears this phone's session. Signing out while offline clears the local token even when the server cannot be reached. Switching clinic addresses also removes the saved session. A new login is required after expiry or server revocation.

## Connect to the clinic server

If the APK includes your clinic's HTTPS address, a new installation connects there automatically. Check the address on the sign-in screen before entering your email and password. A sleeping Render service may take up to 90 seconds to respond. **Retry connection** checks the server again without submitting your password.

Updates preserve any address you explicitly saved, including USB. To switch back, log out if signed in, open **Connection**, tap **Use clinic server** and then **Save connection**. That shortcut appears only in builds with a bundled address. You can also enter the trusted HTTPS address manually, for example `https://clinic.example.in`. Use an origin without a path, credentials, query or fragment.

For a hosted deployment, the [clinic server](../README.md) must serve the web portal and API at that address with matching `PUBLIC_ORIGIN` (Render uses its assigned hostname automatically). Complete the initial owner setup before exposing it. Use an address accessible to patients when sharing self-booking links. Building an APK does not deploy a server.

## Connect an Android phone by USB

USB is the default when the APK has no bundled address. You can also select it from the connection editor while a hosted server is starting. This method uses the local clinic server on the PC and leaves its network settings unchanged.

1. Open **Start Clinic.cmd** in the parent Niva-Dr folder on your Windows PC if the portal is not already running.
2. On the phone, enable Developer options and USB debugging. Use a USB data cable and approve debugging only for your trusted clinic PC.
3. With exactly one authorized phone connected, double-click **Install on Phone.cmd** in this folder. You can also run the command below from PowerShell in this folder. The helper checks that the portal is reachable, installs or updates the APK and connects the phone to the server.

```powershell
& '.\Connect Phone.ps1' -Install
```

4. Open **Niva Clinic** and select **Connection → Use USB → Save connection**. Sign in with your existing email and password.
5. Keep the cable connected and the PC server running. Each time you reconnect, double-click **Connect Phone.cmd** or run the command below. You only need `-Install` for first installation or an update.

```powershell
& '.\Connect Phone.ps1'
```

When finished, use **Profile → Logout**, run `& '.\Connect Phone.ps1' -Disconnect` and turn off USB debugging. If you use a different PC, install Android SDK Platform Tools there first. Use `-Serial DEVICE_ID` to select one of several connected phones.

## What the phone needs

- This APK supports Android 7.0 (API 24) and later on ARM, ARM64 and x86-64. The app requires the server for authentication, record changes, drafts and Clinic dictation. There is no offline patient database. Use **Profile → Logout** before lending the phone to anyone.
- Grant microphone permission when prompted. **TinyASR** runs on the phone with bundled English and Hindi models. Speak after **Listening** and tap Stop when done. Only the final text enters the editable field. Check drug names and doses. If local recognition fails, **Use Clinic** sends the clip to the clinic server for Whisper transcription. **Discard** clears the clip and unanswered offers expire after one minute. Selecting **Clinic** or **Auto** sends each recording to the server after Stop. A previous Clinic preference is preserved.
- Report photos use the phone's camera app. The system file picker, PDF save dialog, print service, dialer and WhatsApp open when requested. Exported files remain wherever you save them. Release builds protect clinic screens from screenshots and recent-app previews.
- Automated messages and appointment confirmations depend on server-side [messaging configuration](../MESSAGING.md). Opening a chat leaves the message for review. A profile phone number alone cannot send automatic messages.

## Development and signed updates

The source lives in `lib`, `android`, `assets` and `test`. The Android bridge is in `android/app/src/main/java/in/nivaclinic/niva_clinic`. The Flutter UI uses the portal's Inter typefaces, icons, compact spacing, 8 px corners, Indian date and currency formats, and five mobile navigation tabs.

This build used Flutter 3.47.2, Dart 3.13.2, JDK 21 and Android SDK on Windows. Set `JAVA_HOME` and `ANDROID_HOME` if needed and put Flutter on your PATH. Install Node 24 and Android NDK 28.2.13676358. A fresh build requires network access. The release script verifies the model files and runs [Build TinyASR.ps1](Build%20TinyASR.ps1), which caches pinned Rust tools and engine sources under the local NivaClinic directory and builds all three Android ABIs. Before a direct Gradle or Flutter build, run `node ../client/prepare-voice.mjs` and `& '.\Build TinyASR.ps1'` in this folder.

From the repository root, run the checks and choose a build command.

```powershell
Set-Location -LiteralPath '.\mobile apk'
flutter pub get
dart analyze
flutter test
```

- For a clinic server, replace the example with its HTTPS origin and run `& '.\Build APK.ps1' -ClinicUrl 'https://clinic.example.in'`.
- For a USB default, run `& '.\Build APK.ps1'`.

The clinic address goes into the APK through the build's `NIVA_CLINIC_URL` Dart define. Treat the address as public. Keep all database credentials, tokens and signing material out of the URL. To exercise the cloud configuration with synthetic data, run `flutter test --dart-define=NIVA_CLINIC_URL=https://clinic.example.test test/widget_test.dart`.

The script builds and verifies **Niva-Clinic.apk**. It reads the version from `pubspec.yaml`. Increase the build number after the plus sign before distributing updates. The default signing key stays in `%LOCALAPPDATA%\NivaClinic\android-signing`. Its password is protected by Windows for the current user on this computer. Keep a secure backup of the key and its password separately before moving to another PC. The source archive excludes signing credentials. To supply your own compatible PKCS12 keystore (alias `niva`), set `NIVA_KEYSTORE` and `NIVA_KEY_PASSWORD` in your private build environment. Android updates require the original signing key.

Use a separate test server and synthetic records for development. Do not connect test automation to a working clinic database. To run the debug build against an isolated server on PC port 18787, select a dedicated emulator and use `adb -s EMULATOR_ID reverse tcp:8787 tcp:18787` before launching the app. Use test recipients only when checking communication features.
