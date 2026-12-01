# Customer.io Flutter SDK

Flutter plugin over the native Customer.io Android and iOS SDKs.

## Layout
- `lib/`: Dart API
- `android/`, `ios/`: native plugin code for the wrapped SDKs
- `apps/`: sample apps (`flutter_sample_cocoapods`, `flutter_sample_spm`)
- `test/`: Dart tests
- `scripts/`: API extraction and check scripts
- `customerio-flutter.api`: checked-in public API baseline

## Commands
Run from the repo root.
- Install dependencies: `flutter pub get`, then `touch .env && flutter pub get` in each `apps/flutter_sample_*/`. The CI setup action does both (`.github/actions/setup-flutter/action.yml`).
- Analyze: `flutter analyze`. The lint workflow runs it on ubuntu after the setup above. Without that setup, the root analyze reports errors under `apps/`. On macOS, `flutter pub get` in `apps/flutter_sample_spm` also generates the gitignored `apps/flutter_sample_spm/build/`, which analyze then reports and CI does not.
- Test: `flutter test`
- Regenerate the API baseline: `./scripts/extract_api.sh`. It fails unless the installed Flutter version equals the one in `scripts/api-extraction-flutter-version.txt`.
- Test which optional modules `ios/customer_io/Package.swift` links (Location, Geofence, Live Activities): `./scripts/test_package_swift_modules.sh` (macOS with Xcode; no network).
- Check for API changes: `./scripts/check_api_changes.sh`. Put Flutter's bundled `dart` ahead of any other `dart` on `PATH`. With an older Homebrew Dart first, it exits 2 with "API extraction failed".

## Conventions
- After changing the public Dart API, regenerate `customerio-flutter.api` with `./scripts/extract_api.sh` and commit it. The `check_api_changes` job in `.github/workflows/check-api-changes.yml` runs `./scripts/check_api_changes.sh`.
- When bumping the native iOS SDK, set the same version in `pubspec.yaml` (`native_sdk_version`) and `ios/customer_io/Package.swift`; `test/native_sdk_pin_test.dart` fails when they differ. The podspecs read the pubspec value. The samples' widgets add customerio-ios as "Up to Next Major Version", so their `minimumVersion` changes only for a new major version. For Android, change the default `cioVersion` in `android/build.gradle`. The steps are in `.cursor/commands/update-native-sdks.md`.
- No Customer.io CocoaPods pod is installed: on the CocoaPods path, `ios/cocoapods_swift_packages.rb` adds the customerio-ios Swift package to the `customer_io` and `customer_io_richpush` pod targets during `pod install`. Test it with `ruby scripts/test_cocoapods_swift_packages.rb` (its podspec tests need the cocoapods gem and minitest 5, e.g. via `apps/flutter_sample_cocoapods/Gemfile`), and check a real install with `ruby scripts/check_cocoapods_swift_package_install.rb <app>/ios`.
