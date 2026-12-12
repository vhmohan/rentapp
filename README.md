# Rent Tracker (Flutter, fully offline)

Track rent for your houses on iPhone and Android. No internet, no login, no server.
All data is in a SQLite database on the phone; photos are files in the app's private folder.

## Build iOS + Android with no Mac (GitHub Actions)

1. Create a GitHub repository and push this folder to it (the `.github/workflows/build.yml` file must be included).
2. Repo -> **Settings -> Actions -> General -> Workflow permissions** -> *Read and write permissions* -> Save.
3. Repo -> **Actions -> "Build iOS IPA and Android APK" -> Run workflow**. Takes about 10-15 minutes.
4. When it finishes, open **Releases** (right side of the Code tab) and download `RentTracker.ipa` and `app-release.apk`.
5. **Android:** copy the APK to the phone and install it (allow "install unknown apps").
6. **iPhone:** turn on *Settings -> Privacy & Security -> Developer Mode*, then sideload the IPA with
   Sideloadly / AltStore / Scarlet. A free Apple ID re-signs it, and such apps expire after 7 days
   (just re-install; your data stays). The build uses Flutter's latest stable (needs 3.27+).
7. Note the repo can be Private; the workflow runs free (macOS minutes count 10x on private repos).

If the build fails, open the failed step's log and send it to me.

## One-time setup (only if you build on your own computer)

1. Install Flutter: https://docs.flutter.dev/get-started/install (plus Android Studio for Android).
2. In this folder run:

```powershell
flutter create . --project-name rent_tracker --platforms=android,ios
flutter pub get
```

`flutter create .` adds the `android/` and `ios/` folders and keeps the code in `lib/`.

3. Platform permissions (needed for photos and fingerprint):

**Android** – `android/app/src/main/AndroidManifest.xml`, inside `<manifest>`:
```xml
<uses-permission android:name="android.permission.USE_BIOMETRIC"/>
```
and in `android/app/src/main/kotlin/.../MainActivity.kt` change the base class to `FlutterFragmentActivity`
(`import io.flutter.embedding.android.FlutterFragmentActivity`). Set `minSdkVersion` to 21+ (23 is safest).

**iOS** – `ios/Runner/Info.plist`, inside `<dict>`:
```xml
<key>NSCameraUsageDescription</key><string>Take photos of payment proofs and ID documents.</string>
<key>NSPhotoLibraryUsageDescription</key><string>Pick payment screenshots and ID photos.</string>
<key>NSFaceIDUsageDescription</key><string>Unlock Rent Tracker.</string>
```
(iOS builds require a Mac with Xcode.)

## Run / test

```powershell
flutter run            # on an emulator or connected phone
flutter test           # unit tests for the rent rules
flutter analyze
flutter build apk      # Android install file
```

## What is built

Houses -> floors -> tenants; auto monthly rent rows (created on app open / tenant save);
per-tenant "last day to pay" (editable per month); **Received** button stores today's date
(editable); part payments; payment screenshot; notes; ID document photos; archive/unarchive
(history kept); late-fee rule (shown on the row); expenses per house; income by floor / house /
all for a month or year (collected, pending, overdue, expenses, net); dashboard with overdue and
due-in-3-days lists; search/filter; PIN + fingerprint/Face ID lock; one-file backup & restore (zip
of DB + photos); CSV share for your accountant.

## Not built yet

- Phone push notifications (in-app "due soon / overdue" lists on the Home tab are included).
- PDF / native .xlsx export (CSV opens in Excel).
- Manager role (database already has an `app_settings.role` key reserved).

## Notes

- Amounts are whole rupees (₹). Change the symbol in `fmtMoney` (`lib/util.dart`) for other currencies.
- This code has not been compiled yet (Flutter was not installed where it was written). Expect to fix a
  few small compile errors on the first `flutter analyze`.
