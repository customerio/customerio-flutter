# Sample Apps

Two sample apps for testing the Flutter SDK, differentiated by iOS dependency manager:

| App | Directory | Bundle ID (iOS) | Purpose |
|-----|-----------|----------------|---------|
| **SPM** (primary) | `flutter_sample_spm/` | `io.customer.testbed.flutter.spm` | Primary test app, with Swift Package Manager on: Flutter builds the plugin from `ios/customer_io/Package.swift`. |
| **CocoaPods** (secondary) | `flutter_sample_cocoapods/` | `io.customer.testbed.flutter.cocoapods` | Secondary test app, with Swift Package Manager off: CocoaPods installs the plugin's `customer_io` and `customer_io_richpush` pods, which add the customerio-ios Swift package. |

## iOS Dependency Management

SPM vs CocoaPods is controlled per-project via `enable-swift-package-manager` in each app's `pubspec.yaml`. The NSE (NotificationServiceExtension) links the customerio-ios Swift package's `MessagingPushFCM` product (Up to Next Major Version) in the SPM app, and the `customer_io_richpush/fcm` pod in the CocoaPods app. Both apps' Live Activity widgets link the customerio-ios Swift package's `LiveActivities_Attributes` and `LiveActivities_Templates` products (Up to Next Major Version), and their push carousel extensions link its `MessagingPushCarousel` product the same way. Neither app installs a Customer.io CocoaPods pod: the plugin's pods add the customerio-ios Swift package during `pod install`.

## Shared Code

Dart source code under `lib/src/` is shared via symlink:
- `flutter_sample_spm/lib/src/` — actual source files
- `flutter_sample_cocoapods/lib/src/` — symlink to SPM app's `lib/src/`

Each app has its own `lib/main.dart`, `lib/firebase_options.dart`, native configs, and Fastlane setup.

**When adding new Dart code**, add it to the SPM app's `lib/src/`. It will automatically be available in the CocoaPods app via the symlink.

## Local Dev Setup

```bash
# 1. Setup environment files (creates .env + ios/Env.swift with dummy values)
./apps/scripts/setup_env.sh apps/flutter_sample_spm

# 2. Install dependencies
cd apps/flutter_sample_spm
flutter pub get

# 3. Build
flutter build ios --no-codesign   # iOS
flutter build apk                 # Android
```

Same steps for `flutter_sample_cocoapods/`. Update `.env` and `ios/Env.swift` with real workspace credentials to connect to a Customer.io workspace.

For a guided interactive walkthrough:
```bash
./apps/scripts/setup.sh apps/flutter_sample_spm
```

## Push Carousels

Each app has a `PushCarouselContentExtension` target that draws push carousels on iOS, and a five-card carousel you can
send to a simulator without a Customer.io workspace. Sign in, tap **Show Push Prompt** and allow notifications, put the
app in the background, then run this from `apps/` and touch and hold the notification:

```bash
xcrun simctl push booted flutter_sample_spm/push-carousels/carousel.apns
```

For the CocoaPods app, send `flutter_sample_cocoapods/push-carousels/carousel.apns`. `simctl push` doesn't run the
Notification Service Extension, so the carousel extension downloads the card images itself. Card 4 has no link, so it
opens the push's link (the dashboard).

## CI

- **PRs** (except Markdown-only changes): the SPM app is built. The CocoaPods app is built by the Validate CocoaPods integration workflow, when a PR changes the paths it lists (among them `pubspec.yaml`, `ios/`, the CocoaPods app and the CocoaPods scripts).
- **Pushes to `main` and `feature/*`**: both apps are built.
- **SDK releases**: only the primary app is built

### Xcode 27 Flutter toolchain

The pinned Xcode 27 lane must use the exact Flutter version recorded in both
sample apps' `.flutter-version` files. Flutter `3.44.8` is the first stable
release containing the [upstream fix](https://github.com/flutter/flutter/pull/188625)
for Xcode 27 rejecting multi-architecture
`lipo -verify_arch` calls. The lane must run
`apps/scripts/verify_xcode27_flutter_version.sh` before installing Flutter and
run it again with `--installed` after setup, in the same `PATH` context used by
the subsequent Flutter build.

This pairing is an Xcode 27 build-tool requirement. It does not raise the
published `customer_io` package minimum of Flutter `3.44.0`. Every iOS CI lane
runs on Xcode 27, so iOS builds use Flutter `3.44.8` or later; the Android AGP 9
compatibility workflow is what builds against the `3.44.0` minimum.

## iOS App Delegate Regression Check

Both samples register a `quick_actions` lifecycle delegate to verify that the
Customer.io app delegate wrapper preserves the wrapped Flutter app delegate's
Objective-C protocol conformance and forwarding behavior.

1. Launch the sample once so it registers the **Test Flutter lifecycle** Home
   Screen quick action.
2. Terminate the app, long-press its Home Screen icon, and select the action.
   Confirm the banner ends in `(1)`.
3. Press Home without terminating the app, select the action again, and confirm
   the same banner ends in `(2)`.

Run the check on both the SPM and CocoaPods samples whenever the native iOS SDK
pin or app delegate integration changes.

## UIScene sample configuration

Both samples default to the UIScene configuration in `Runner/Info-Scene.plist`. `Runner/Info.plist`
keeps AppDelegate-only behavior; the Runner target selects it when `CIO_LIFECYCLE_INFOPLIST_SUFFIX=`
(empty) is passed to Xcode.

The standard Apple scene manifest is the lifecycle source of truth; no Customer.io-specific
topology key is required. `CioAppDelegateWrapper` continues to own SDK initialization, APNs
registration, and notification-center callbacks in both modes. The standard Flutter
`SceneDelegate` owns the host scene, while the Customer.io plugin registers its own scene adapter
with each supported Flutter engine. A custom scene delegate must provide the equivalent Flutter
scene lifecycle forwarding. This release's compatibility scope is one simultaneous window scene,
and both scene fixtures set `UIApplicationSupportsMultipleScenes=false`. Multiple simultaneous
window scenes are not supported and remain host-owned. Do not add a second Customer.io URL handler
to the scene delegate. AppDelegate-only samples keep their existing
`application(_:open:options:)` handler unchanged.

When upgrading an existing UIScene app that manually calls
`CustomerIOLiveActivities.handleWidgetUrl`, remove that call before enabling the automatic scene
adapter to avoid reporting the same tap twice.

Automatic UIScene redirect delivery uses Flutter's standard deep-link handling. A scene host that
sets `FlutterDeepLinkingEnabled` to `false` keeps its existing lifecycle handler and resolves the
Customer.io tracking URL with `CustomerIOLiveActivities.handleWidgetUrl` before forwarding the
result to its custom router.

For a UIScene host with Flutter deep linking enabled, the native plugin registers Customer.io's
`deepLinkCallback` as Flutter registers its plugins. This routes SDK-triggered push and in-app
destinations, plus native-default inbox actions when no Dart inbox listener owns the action,
through a foreground Flutter scene, including taps delivered before Dart calls
`CustomerIO.initialize`. This includes `http` and `https` destinations. Flutter's standard
navigation APIs report delivered routes as handled, so the Dart router owns unknown-route and
browser-opening policy. The plugin uses `UIApplication.open` only when the navigation channel
reports the route as unhandled or no foreground engine becomes available. Do not also configure a
native `SDKConfigBuilder.deepLinkCallback`; the native SDK exposes one callback slot.
AppDelegate-only hosts keep their existing handoff, and setting `FlutterDeepLinkingEnabled` to
`false` leaves routing with the host.

An SDK-triggered destination does not carry a source `UIScene`. Within the supported one-window
scope, the plugin routes it through the foreground application scene. Hosts that enable multiple
simultaneous window scenes own scene-to-engine routing; which window receives an SDK-triggered
destination is unspecified.
