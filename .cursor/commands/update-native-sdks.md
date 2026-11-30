# Update Customer.io native SDKs

Update the Customer.io **iOS** and/or **Android** native SDK versions used by this Flutter plugin.

## Where versions are defined

| Platform | File | What to change |
|----------|------|----------------|
| **iOS** | `pubspec.yaml` | `flutter.plugin.platforms.ios.native_sdk_version` |
| **iOS** | `ios/customer_io/Package.swift` | Exact `customerio-ios` package version |
| **Android** | `android/build.gradle` | Default `cioVersion` value |

- iOS version is read by `ios/customer_io.podspec` and `ios/customer_io_richpush.podspec` from `pubspec.yaml`. They
  install no Customer.io pod: `ios/cocoapods_swift_packages.rb` adds the customerio-ios Swift package at that version.
- `test/native_sdk_pin_test.dart` fails when `pubspec.yaml` and `Package.swift` differ.
- The sample apps' widgets add customerio-ios as "Up to Next Major Version" in their `Runner.xcodeproj/project.pbxproj`.
  Change their `minimumVersion` only for a new major version.
- Android version is used in `android/build.gradle` for `io.customer.android:*` dependencies.

## Steps

1. **Decide target versions**
   - Check latest releases (optional):
     - iOS: https://github.com/customerio/customerio-ios/releases
     - Android: https://github.com/customerio/customerio-android/releases

2. **Update iOS native SDK**
   - In **`pubspec.yaml`**, under `flutter.plugin.platforms.ios`, set:
     - `native_sdk_version: <new version>` (e.g. `4.1.3`)
   - Set the same native SDK version in `ios/customer_io/Package.swift`.

3. **Update Android native SDK**
   - In **`android/build.gradle`**, update the line:
     - `def cioVersion = rootProject.findProperty("cioVersion") ?: "<new version>"`

4. **Verify**
   - From repo root:
     - `flutter pub get`
     - `flutter pub get` in both `apps/flutter_sample_spm` and `apps/flutter_sample_cocoapods`
     - `flutter analyze --no-fatal-infos`
     - `flutter test`
   - Optionally build the example/sample app (e.g. `apps/flutter_sample_spm`) on iOS and Android to confirm native integration.
