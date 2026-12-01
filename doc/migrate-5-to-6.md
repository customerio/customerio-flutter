# Upgrade from 5.x to 6.0.0 (iOS)

## What changed

The Customer.io iOS SDK (customerio-ios) no longer publishes CocoaPods pods: 5.3.2 is the last version on CocoaPods
trunk. New versions ship only as a Swift package on GitHub. From 6.0.0, the plugin gets the iOS SDK from that Swift
package in both of Flutter's iOS install paths:

- **Swift Package Manager** (on by default in the Flutter versions this plugin supports): unchanged. Flutter builds the plugin from its
  `Package.swift`, which pulls customerio-ios from GitHub.
- **CocoaPods** (Swift Package Manager turned off, or an add-to-app host app): the `customer_io` and
  `customer_io_richpush` pods stay, but they no longer depend on any Customer.io pod. During `pod install`, they add the
  customerio-ios Swift package to their own Xcode targets in the Pods project, and Xcode fetches it from GitHub when it
  builds.

The plugin pins customerio-ios to the `native_sdk_version` in its `pubspec.yaml`. Dart code, `AppDelegate` code, and
Android need no changes.

## What you need to change

Find your setup below. Most apps change nothing.

| Your setup | What to do |
| --- | --- |
| Swift Package Manager on, no `customer_io` lines in `ios/Podfile` | Nothing. |
| CocoaPods: `pod 'customer_io/...'` lines in the app target, Swift Package Manager off | Nothing. Run `pod install`; it removes the old Customer.io pods from `Podfile.lock` on its own. |
| Notification Service Extension with `pod 'customer_io_richpush/fcm'` | Make sure `NotificationService.swift` has `import UserNotifications` (see [below](#notification-service-extension)). The pod line stays, whether or not the app uses Swift Package Manager. |
| Swift Package Manager on, but `ios/Podfile` still has `pod 'customer_io/...'` lines | Remove those lines (see [below](#swift-package-manager-on-with-customer_io-pod-lines)). |
| An add-to-app module built with `flutter build ios-framework` or `flutter build swift-package` | Embed the module with CocoaPods instead (see [below](#add-to-app-with-flutter-build-ios-framework-or-flutter-build-swift-package)). |
| Live Activity widget with `pod 'CustomerIOLiveActivitiesTemplates'` / `pod 'CustomerIOLiveActivitiesAttributes'` | Replace them with the Swift package (see [below](#live-activity-widget)). |
| Swift Package Manager on, and the widget's two pods are the only Customer.io pods in `ios/Podfile` | The same replacement. `pod install` shows no message in this setup, so make the change yourself (see [below](#live-activity-widget)). |
| `pod 'CioFirebaseWrapper/Core'`, with Firebase from somewhere other than CocoaPods (for example Swift Package Manager) | Replace it with `pod 'customer_io/fcm-core', :path => '.symlinks/plugins/customer_io/ios'` (in an add-to-app host, the path into your Flutter module, such as `../my_flutter/.ios/.symlinks/plugins/customer_io/ios`; the `pod install` message prints yours), which links FCM without the FirebaseMessaging pod. Don't use `customer_io/fcm`: it brings FirebaseMessaging from CocoaPods, a second copy of Firebase. |
| Any other `pod 'CustomerIO/...'` or `pod 'CioFirebaseWrapper'` line you added yourself | Remove it. The `customer_io` pod links the iOS SDK; use its `fcm`, `location`, `geofence` and `liveactivities` subspecs for those modules. |
| A customerio-ios Swift package you added in Xcode (for a widget or extension) with an exact version | Change it to "Up to Next Major Version" from 5.0.0 (see [below](#exact-customerio-ios-versions-in-your-xcode-project)). |

For the Podfile cases above, `pod install` stops with a message that names the lines to change (for leftover subspec
lines in a Swift Package Manager app it warns instead), as long as one of the plugin's pods (`customer_io` or
`customer_io_richpush`) is in the install. An app with Swift Package Manager on whose
Podfile has neither pod (for example, only the widget pods) gets no message, so check the table yourself. Exact versions
in your Xcode project show up as an Xcode package resolution error instead (see the last section).

### `skip_pods_project_generation`

If your Podfile sets `install! 'cocoapods', :skip_pods_project_generation => true`, CocoaPods generates no Pods project,
so the plugin can't add customerio-ios to its pods. Whatever generates your projects must add the Swift package
`https://github.com/customerio/customerio-ios.git`, at the plugin's `native_sdk_version`, to the targets that build the
`customer_io` and `customer_io_richpush` pods.

### Builds need github.com

Xcode now downloads customerio-ios and its dependencies (cdp-analytics-swift, swift-eventsource and jist) from GitHub,
in the CocoaPods path too. If your CI can't reach github.com, allow it or mirror those repositories.

## Upgrade steps

1. Update the version in `pubspec.yaml`, then run `flutter pub get`:

   ```yaml
   dependencies:
     customer_io: ^6.0.0
   ```

2. Make the changes from the table above that apply to your app.

3. If you use CocoaPods, run `pod install` in `ios/` (or let `flutter build ios` run it). You don't need
   `pod update` or `pod repo update` for Customer.io.

4. Build your app.

### Swift Package Manager on, with `customer_io` pod lines

With Swift Package Manager on, Flutter already builds the plugin from its Swift package, and its podhelper leaves
`pod 'customer_io'` out of the Podfile. Subspec lines you added for CocoaPods (from the CocoaPods setup steps) no longer
change the plugin, so `pod install` warns about them and carries on. `customer_io/fcm` still installs FirebaseMessaging
from CocoaPods, a second copy of Firebase next to FlutterFire's Swift package, as it did in 5.x.

If the install also has the root `pod 'customer_io'` (a line without a subspec), the plugin would be built twice, so
`pod install` stops with:

```
Swift Package Manager is on for this app, so Flutter already builds the customer_io plugin from its Swift package.
```

If you ran `pod install` from outside the `ios` folder (for example with `--project-directory=ios`), Flutter's podhelper
can't see the plugin's Swift package and adds the root pod itself, even when your Podfile has no `customer_io` line, and
the message says so. Run `cd ios && pod install` instead, or let `flutter build ios` run it.

Either way, remove the `pod 'customer_io/...'` lines from the app target in `ios/Podfile`. Keep
`pod 'customer_io_richpush/fcm'` in your Notification Service Extension if you have it. For each subspec you used, add its
key to `android/gradle.properties`, which controls the iOS modules in Swift Package Manager mode:

| Subspec | `android/gradle.properties` |
| --- | --- |
| `location` | `customerio_location_enabled=true` |
| `geofence` | `customerio_geofence_enabled=true` |
| `liveactivities` | `customerio_live_activities_enabled=true` |

If you used `customer_io/fcm`, it may have been where your app got `FirebaseMessaging`. In Swift Package Manager mode the
app gets it from FlutterFire, so make sure `pubspec.yaml` has `firebase_core` and `firebase_messaging` in versions with
Swift Package Manager support (`firebase_core: ^3.5.0` and `firebase_messaging: ^15.2.0` or newer).

To keep building with CocoaPods instead, turn Swift Package Manager off for the app in `pubspec.yaml`, then run
`flutter pub get`:

```yaml
flutter:
  config:
    enable-swift-package-manager: false
```

This per-app setting also covers CI machines, unlike `flutter config --no-enable-swift-package-manager`, which changes
only the machine you run it on.

### Notification Service Extension

The extension now gets the push module from customerio-ios's Swift package. Unlike the old CocoaPods pod, that module
doesn't make the `UserNotifications` types visible to the file that imports it, so `NotificationService.swift` needs its
own import (Xcode's extension template and the current setup guide already have it):

```swift
import CioMessagingPushFCM
import UserNotifications
```

Without it, the build fails with `Cannot find type 'UNNotificationServiceExtension' in scope`.

### Add-to-app with `flutter build ios-framework` or `flutter build swift-package`

Both commands build the Flutter module's plugin pods with `xcodebuild` in legacy build locations, which Xcode doesn't
allow for projects with Swift packages (`Packages are not supported when using legacy build locations`). Flutter doesn't
support Swift Package Manager in add-to-app modules, so the plugin is one of those pods. Embed the Flutter module in your
host app with CocoaPods instead (`install_all_flutter_pods` in the host's Podfile, Flutter's add-to-app option A); the
plugin then installs as in any CocoaPods app.

### Live Activity widget

The two widget pods exist on CocoaPods only up to 5.3.2. A widget that keeps them stays on the pod version in your
Podfile (the setup guide used 5.0.0) while the app moves on, and a later change to the Live Activity types would break it
without any error.

When the Podfile also installs one of the plugin's pods (CocoaPods apps, or a rich push extension using
`customer_io_richpush`), `pod install` stops with these steps. In a Swift Package Manager app whose only Customer.io pods
are the widget's two, neither of the plugin's podspecs runs, so nothing warns you: make the change yourself.

1. In `ios/Podfile`, remove `pod 'CustomerIOLiveActivitiesTemplates'` and `pod 'CustomerIOLiveActivitiesAttributes'`,
   and the widget's `target` block if nothing else is left in it.
2. Open `ios/Runner.xcworkspace` in Xcode, select your project, and open **Package Dependencies**.
3. Click **+**, enter `https://github.com/customerio/customerio-ios.git`, choose **Up to Next Major Version** from
   `5.0.0`, and click **Add Package**.
4. Add the **LiveActivities_Attributes** and **LiveActivities_Templates** products to your widget target.
5. Run `pod install`. CocoaPods removes its integration from the widget target. If no target needs CocoaPods any more,
   you can remove CocoaPods from the project: see
   [How to remove CocoaPods integration](https://docs.flutter.dev/packages-and-plugins/swift-package-manager/for-app-developers#how-to-remove-cocoapods-integration).

Your widget's Swift code doesn't change: it still imports `CioLiveActivities_Templates` and
`CioLiveActivities_Attributes`.

### Exact customerio-ios versions in your Xcode project

If your Xcode project adds customerio-ios itself (usually for a widget) with **Exact Version**, every plugin release that
moves the native SDK makes Xcode fail with an error like this, where one version is the plugin's `native_sdk_version`
and the other is yours:

```
Dependencies could not be resolved because root depends on 'customerio-ios' <version> and root depends on 'customerio-ios' <other version>.
```

Change the requirement to **Up to Next Major Version** from `5.0.0` in **Package Dependencies**. Xcode then resolves the
version the plugin pins.

## Troubleshooting

### `Signing for "Customer.io_CioDataPipelines" requires a development team`

A release build or archive fails with this error for one or more `Customer.io_<module>` targets, such as
`Customer.io_CioDataPipelines` or `Customer.io_CioMessagingPushFCM`. These are the resource bundles of customerio-ios's
Swift package, which carry each module's privacy manifest. Xcode signs Swift package targets automatically, so they fail
only when the build command passes one signing identity to every target, for example:

- `FLUTTER_XCODE_CODE_SIGN_IDENTITY` set for `flutter build ipa` or `flutter build ios` (Flutter passes
  `FLUTTER_XCODE_*` variables to `xcodebuild` as build settings);
- fastlane `gym` or `build_app` with `codesigning_identity`;
- `xcodebuild ... CODE_SIGN_IDENTITY=...`.

Pass `CODE_SIGN_STYLE=Manual` with the identity: `FLUTTER_XCODE_CODE_SIGN_STYLE=Manual`,
`xcargs: "CODE_SIGN_STYLE=Manual"` in `gym`, or `CODE_SIGN_STYLE=Manual` on the `xcodebuild` command line. Xcode then
signs the bundles with that identity, and your app's provisioning profile stays the same. You can also set the identity
on your app's targets in the Xcode project instead of on the command line. Settings in `ios/Podfile` or your Xcode
project don't reach Swift package targets, so a build-wide identity needs the command-line fix.

`flutter build ipa` passes no signing identity of its own, with or without `--export-options-plist`, and Xcode's
automatic signing isn't affected.

With Swift Package Manager on, these bundles came from customerio-ios's Swift package before 6.0.0 too. With CocoaPods
the error is new in 6.0.0: the old pods' resource bundles didn't need signing.
