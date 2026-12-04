# Upgrade from 5.x to 6.0.0 (iOS)

> [!IMPORTANT]
> **Add-to-app teams:** `flutter build ios-framework` and `flutter build swift-package` fail with 6.x, because Xcode
> rejects Swift packages in the legacy build locations those commands use. Embed your Flutter module in the host app
> with CocoaPods instead (see [below](#add-to-app-with-flutter-build-ios-framework-or-flutter-build-swift-package)).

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
| Swift Package Manager on, and the Notification Service Extension links `FlutterGeneratedPluginSwiftPackage` | Link customerio-ios's `MessagingPushFCM` product to the extension instead, and make sure `NotificationService.swift` has `import UserNotifications` (see [below](#notification-service-extension)). |
| Swift Package Manager on, but `ios/Podfile` still has `pod 'customer_io/...'` lines | Remove those lines (see [below](#swift-package-manager-on-with-customer_io-pod-lines)). |
| An add-to-app module built with `flutter build ios-framework` or `flutter build swift-package` | Embed the module with CocoaPods instead (see [below](#add-to-app-with-flutter-build-ios-framework-or-flutter-build-swift-package)). |
| Live Activity widget with `pod 'CustomerIOLiveActivitiesTemplates'` / `pod 'CustomerIOLiveActivitiesAttributes'` | Replace them with the Swift package (see [below](#live-activity-widget)). |
| Swift Package Manager on, and the widget's two pods are the only Customer.io pods in `ios/Podfile` | The same replacement. `pod install` shows no message in this setup, so make the change yourself (see [below](#live-activity-widget)). |
| `pod 'CioFirebaseWrapper/Core'`, with Firebase from somewhere other than CocoaPods (for example Swift Package Manager) | Replace it with `pod 'customer_io/fcm-core', :path => '.symlinks/plugins/customer_io/ios'` (in an add-to-app host, the path into your Flutter module, such as `../my_flutter/.ios/.symlinks/plugins/customer_io/ios`; the `pod install` message prints yours), which links FCM without the FirebaseMessaging pod. Don't use `customer_io/fcm`: it brings FirebaseMessaging from CocoaPods, a second copy of Firebase. |
| Any other `pod 'CustomerIO/...'` or `pod 'CioFirebaseWrapper'` line you added yourself | Remove it. The `customer_io` pod links the iOS SDK; use its `fcm-core`, `location`, `geofence` and `liveactivities` subspecs for those modules. `fcm-core` leaves FirebaseMessaging to your app (see [FCM on iOS with Firebase 13](fcm-firebase-13.md)); `fcm` installs the FirebaseMessaging pod, as `CioFirebaseWrapper` did, and stays on Firebase 12. |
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

### Builds need github.com and Xcode 16

Xcode now downloads customerio-ios and its dependencies from GitHub, in the CocoaPods path too. These are the
repositories it fetches:

- `customerio/customerio-ios`
- `customerio/cdp-analytics-swift`
- `customerio/jist`
- `LaunchDarkly/swift-eventsource`
- `segmentio/sovran-swift`
- `segmentio/jsonsafeencoding-swift`

If your CI can't reach github.com, allow it or mirror those repositories.

Builds need Xcode 16 or newer: customerio-ios depends on jist 0.1.0, whose `Package.swift` declares
`swift-tools-version: 6.0`.

## Upgrade steps

1. Update the version in `pubspec.yaml`, then run `flutter pub get`:

   ```yaml
   dependencies:
     customer_io: ^6.0.0
   ```

2. Make the changes from the table above that apply to your app.

3. If you use CocoaPods, run `pod install` in `ios/` (or let `flutter build ios` run it). You don't need
   `pod update` or `pod repo update` for Customer.io.

4. Build your app through `ios/Runner.xcworkspace`, as `flutter build ios` does. With CocoaPods, building
   `ios/Pods/Pods.xcodeproj` on its own, as some scripts and pod-prebuilding tools do, fails with
   `Packages are not supported when using legacy build locations`, because the Pods project now has a Swift package.

5. If you commit `ios/Runner.xcworkspace/xcshareddata/swiftpm/Package.resolved`, commit the version this build writes.
   Do the same after every later plugin update that changes its `native_sdk_version`: `pod install` doesn't update the
   file, and a CI build with `-onlyUsePackageVersionsFromResolvedFile` or `-disableAutomaticPackageResolution` fails
   with `an out-of-date resolved file was detected` while it has the old version.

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

Clear Swift Package Manager's manifest cache after changing one of these keys, and before 6.0.2, build with the Flutter
CLI from the app's root folder so they apply (see
[Optional modules with Swift Package Manager](#optional-modules-with-swift-package-manager)).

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

### Optional modules with Swift Package Manager

With Swift Package Manager on, the plugin's `Package.swift` turns the location, geofence and Live Activities modules on
from your app's `android/gradle.properties` (or from the `CIO_LOCATION`, `CIO_GEOFENCE` and `CIO_LIVE_ACTIVITIES`
environment variables when the file doesn't set a key). In two cases the build can get a different set of modules than
the file says, and nothing reports an error:

- **A build started outside your app's folder, before 6.0.2.** Up to 6.0.1 (and in 5.x), `Package.swift` looks for the
  file from the folder the build started in. `flutter build ios`, `flutter build ipa` and `flutter run` from the app's
  root folder find it. Xcode opened from the Dock or Finder, or `xcodebuild` run from another folder, doesn't, and
  builds without the modules, so build and archive with the Flutter CLI from the app's root folder. From 6.0.2 it finds
  the file from the plugin's own folder inside your app, however the build starts.
- **A changed key.** Swift Package Manager caches what `Package.swift` evaluated to. The cache doesn't track
  `android/gradle.properties`, so after you change one of these keys, the next build can keep the old set of modules.
  `flutter clean` doesn't clear that cache. Delete it, then build again:

  ```sh
  rm -rf ~/Library/Caches/org.swift.swiftpm/manifests
  ```

### Notification Service Extension

The extension gets the push module (`CioMessagingPushFCM`) from customerio-ios's Swift package. Link it one of these
two ways, not both.

**Swift Package Manager on:** link the package's `MessagingPushFCM` product to the extension directly.

1. Open `ios/Runner.xcworkspace` in Xcode, select your project, and open **Package Dependencies**.
2. If customerio-ios isn't listed, click **+**, enter `https://github.com/customerio/customerio-ios.git`, choose
   **Up to Next Major Version** from `5.0.0`, and click **Add Package**. Add the **MessagingPushFCM** product to your
   Notification Service Extension target only.
3. If customerio-ios is already listed (for example for a Live Activity widget), select the extension target instead,
   click **+** under **General** > **Frameworks and Libraries**, and add **MessagingPushFCM**.
4. If the extension's **Frameworks and Libraries** list has `FlutterGeneratedPluginSwiftPackage`, remove it. That
   package links Flutter and every plugin in your app into the extension (a debug build of the extension measured
   19 MB that way, against 3.5 MB with `MessagingPushFCM` alone), and the extension needs neither Flutter nor Firebase.

The app and the extension share one customerio-ios version. Xcode resolves each package once per workspace, so the
plugin's exact pin (its `native_sdk_version`, which the Runner target links) decides it, and the Up to Next Major range
lets the extension follow it when you upgrade the plugin.

**CocoaPods:** add `pod 'customer_io_richpush/fcm', :path => '.symlinks/plugins/customer_io/ios'` to the extension's
target in `ios/Podfile`. An app with Swift Package Manager on that already has this pod line in its extension can keep
it.

Either way, `NotificationService.swift` needs its own `UserNotifications` import. Unlike the old CocoaPods pod, the
Swift package's module doesn't make the `UserNotifications` types visible to the file that imports it (Xcode's
extension template and the current setup guide already have the import):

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
plugin then installs as in any CocoaPods app. Also add the iOS 15 deployment-target step from the
[CocoaPods deployment-target guide](cocoapods-deployment-target-normalization.md) to the host's `post_install`, loading
the helper from your module's `.ios/.symlinks/plugins/customer_io/ios` folder (Xcode 27 rejects pod targets below the
range its iOS SDK supports).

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
only when the build command passes one signing identity to every target, even if your project uses automatic
signing, for example:

- `FLUTTER_XCODE_CODE_SIGN_IDENTITY` set for `flutter build ipa` or `flutter build ios` (Flutter passes
  `FLUTTER_XCODE_*` variables to `xcodebuild` as build settings);
- fastlane `gym` or `build_app` with `codesigning_identity`;
- `xcodebuild ... CODE_SIGN_IDENTITY=...`.

The simplest fix is to drop the build-wide identity:

- Pass only your team (`FLUTTER_XCODE_DEVELOPMENT_TEAM=TEAMID`, or `DEVELOPMENT_TEAM=TEAMID` on the `xcodebuild`
  command line) and let Xcode sign the bundles automatically.
- Set the identity on your app's targets in the Xcode project instead of on the command line. Settings in `ios/Podfile`
  or your Xcode project don't reach Swift package targets, so the bundles keep Xcode's automatic signing.

If every target in your app, extensions included, already has a provisioning profile set, you can keep the build-wide
identity instead. Pass `CODE_SIGN_STYLE=Manual` with it (`FLUTTER_XCODE_CODE_SIGN_STYLE=Manual`,
`xcargs: "CODE_SIGN_STYLE=Manual"` in `gym`, or `CODE_SIGN_STYLE=Manual` on the `xcodebuild` command line), and give the
identity's full name as Keychain Access shows it, for example:

```sh
FLUTTER_XCODE_CODE_SIGN_STYLE=Manual \
FLUTTER_XCODE_CODE_SIGN_IDENTITY="Apple Distribution: Your Company (TEAMID)" \
flutter build ipa
```

A generic name such as `Apple Development` still fails, even with `CODE_SIGN_STYLE=Manual`. `CODE_SIGN_STYLE` on the
command line applies to every target, so a target that signs automatically then fails with
`requires a provisioning profile`.

`flutter build ipa` passes no signing identity of its own, with or without `--export-options-plist`, so a build that
doesn't set one needs no change.

With Swift Package Manager on, these bundles came from customerio-ios's Swift package before 6.0.0 too. With CocoaPods
the error is new in 6.0.0: the old pods' resource bundles didn't need signing.
