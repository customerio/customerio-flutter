<p align=center>
  <a href="https://customer.io">
    <img src="https://avatars.githubusercontent.com/u/1152079?s=200&v=4" height="60">
  </a>
</p>

[![Contributor Covenant](https://img.shields.io/badge/Contributor%20Covenant-2.0-4baaaa.svg)](CODE_OF_CONDUCT.md)

# Customer.io Flutter Plugin

This is the official Customer.io Flutter plugin. 

# Getting started 

You'll find our complete [SDK documentation here](https://customer.io/docs/sdk/flutter/). 

If a CocoaPods build reports that a generated dependency target is below the deployment range
supported by Xcode, follow the [deployment-target normalization guide](doc/cocoapods-deployment-target-normalization.md).

# iOS dependencies

The plugin gets the Customer.io iOS SDK from its Swift package on GitHub
(https://github.com/customerio/customerio-ios), pinned to `native_sdk_version` in this plugin's `pubspec.yaml`. With
Swift Package Manager on, Flutter builds the plugin from `ios/customer_io/Package.swift`. With CocoaPods (Swift Package
Manager off, or an add-to-app host app), the `customer_io` and `customer_io_richpush` pods add that Swift package to
their own targets during `pod install`. No Customer.io CocoaPods pod is installed, so builds need access to github.com
and Xcode 16 or newer. Upgrading from 5.x? See the [6.0.0 migration guide](doc/migrate-5-to-6.md).

Add-to-app modules can't be built with `flutter build ios-framework` or `flutter build swift-package` from 6.0.0: Xcode
rejects Swift packages in the legacy build locations those commands use. Embed the module in the host app with CocoaPods
instead, as the [migration guide](doc/migrate-5-to-6.md#add-to-app-with-flutter-build-ios-framework-or-flutter-build-swift-package)
describes.

With Swift Package Manager on, the plugin's `Package.swift` reads the location, geofence and Live Activities switches
from `android/gradle.properties`. Clear Swift Package Manager's manifest cache after changing a switch, and before 6.0.2,
build and archive with the Flutter CLI from your app's root folder (see
[Optional modules with Swift Package Manager](doc/migrate-5-to-6.md#optional-modules-with-swift-package-manager)).

# FCM push on iOS

With Swift Package Manager on, the plugin links FCM, and your app gets FirebaseMessaging from FlutterFire's
`firebase_messaging`, which brings Firebase 13 from `firebase_core` 5.0.0.

With CocoaPods, apps on `pod 'customer_io/fcm'` need no change. It installs the FirebaseMessaging pod, and 12.19.0 is
the last FirebaseMessaging pod Firebase published, so those apps get no further FirebaseMessaging fixes. When you want
Firebase 13, [FCM on iOS with Firebase 13](doc/fcm-firebase-13.md) moves FirebaseMessaging to your app with
`customer_io/fcm-core`.

# Rich push

A Notification Service Extension links the push module from the customerio-ios Swift package. With Swift Package
Manager on, add `https://github.com/customerio/customerio-ios.git` in Xcode with "Up to Next Major Version" from
`5.0.0` and add its `MessagingPushFCM` product to the extension target. With CocoaPods, use
`pod 'customer_io_richpush/fcm', :path => '.symlinks/plugins/customer_io/ios'` in the extension's target. The
[migration guide](doc/migrate-5-to-6.md#notification-service-extension) has the steps.

# Push carousels

A push carousel is one notification with several cards, each with its own image and link. Android shows it with no
setup. iOS needs a Notification Content Extension that links the `MessagingPushCarousel` product. See the
[push carousels guide](doc/push-carousels.md).

# Silent push

Silent pushes show nothing and hand your app the message's data. Register a Dart handler with
`CustomerIO.pushMessaging.setBackgroundPushHandler`, or receive them in your `firebase_messaging`
handlers. See the [silent push guide](doc/silent-push.md).

# Live Activities

Enable the activity types you use via `liveNotificationsConfig` in your `CustomerIOConfig`. On iOS, Live Activities are opt-in: add the `liveactivities` pod subspec (CocoaPods) or set `customerio_live_activities_enabled=true` in `android/gradle.properties` (Swift Package Manager), plus a Widget Extension that renders the SDK's built-in templates.

The widget gets the templates from the customerio-ios Swift package in either mode: in Xcode, add
`https://github.com/customerio/customerio-ios.git` as a package dependency with "Up to Next Major Version" from
`5.0.0`, and add its `LiveActivities_Attributes` and `LiveActivities_Templates` products to the widget target. Don't add
`CustomerIOLiveActivities*` pods: they stop at native 5.3.2, and `pod install` refuses them next to the plugin's pods.
If your widget already has `CustomerIOLiveActivitiesTemplates` and `CustomerIOLiveActivitiesAttributes` pods, replace
both with those Swift package products (see the [migration guide](doc/migrate-5-to-6.md#live-activity-widget)). In a
Swift Package Manager app whose only Customer.io pods are those two, `pod install` doesn't warn, and the widget stays on
the old pods.

iOS also requires `NSSupportsLiveActivities` in `ios/Runner/Info.plist`. Without it the system refuses to start any activity, so nothing appears even when everything else is configured:

```xml
<key>NSSupportsLiveActivities</key>
<true/>
```

For an activity of your own, set `customType` to your reverse-DNS identifier and start it with `LiveActivityPayload.custom(data: {...})`. You supply the view: `CIOCustomAttributes` in your iOS Widget Extension, and the `createLiveNotification` callback on Android.

AppDelegate-only apps keep the existing `application(_:open:options:)` integration: call
`CustomerIOLiveActivities.handleWidgetUrl` before forwarding its returned URL to the host router.
This remains the supported legacy behavior and avoids a second automatic observer reporting the
same tap.

For UIScene apps using Flutter's standard deep-link handling, the plugin automatically attributes
Live Activity taps. If a tap carries a redirect, it waits for Flutter UI in that scene and sends
the URL through Flutter's route-information channel. If Flutter declines the route, the plugin logs
the result and does not ask iOS to reopen the URL; reopening an app's own universal link can send it
to the website instead. Do not add another Customer.io URL handler to the host `SceneDelegate`.
When upgrading an existing UIScene app that added this handler manually, remove that call before
upgrading to avoid reporting the same tap twice.

If a UIScene app sets `FlutterDeepLinkingEnabled` to `false` and owns routing through another
plugin, keep the host scene lifecycle handler. Call `CustomerIOLiveActivities.handleWidgetUrl`
there before forwarding its returned URL to that router. Customer.io does not register an
automatic URL owner in this configuration.

Apps with a `UIApplicationSceneManifest` receive opened URLs through their scene lifecycle instead
of the AppDelegate callback. The host scene delegate must extend Flutter's `FlutterSceneDelegate`,
or forward the equivalent lifecycle callbacks through Flutter's scene lifecycle provider. The
Customer.io plugin then registers its scene routing owner; do not add another Customer.io URL
handler to the host `SceneDelegate`. The samples use their scene manifests by default. Flutter exposes one consume-or-forward decision for all
cold connection options, so an occurrence that also contains a user activity, notification
response, or shortcut is not consumed by Customer.io. Customer.io still records the opened metric
when the occurrence contains exactly one tracking URL, then returns the complete original
occurrence to Flutter; it does not route the redirect from that mixed occurrence. Depending on
which other input Flutter handles first, its router may also receive the original
`cio-live-activity` URL; treat that internal URL as unhandled.
Warm URL callbacks are offered to every engine associated with the scene, while Flutter gives cold
connection options to the first engine that claims them. CI proves scene launch and callback
delivery, but real URL delivery into the Flutter engine remains part of device-level validation.

Android needs no equivalent step.

# iOS application lifecycle

Existing AppDelegate-only applications remain supported and require no new Customer.io
configuration when built with toolchains that still permit that lifecycle. Apps built with Xcode
27 must adopt UIScene to launch. The plugin uses scene routing when the app declares Apple's
standard `UIApplicationSceneManifest`; no Customer.io-specific lifecycle key is required.

Keep `CioAppDelegateWrapper` as the application delegate. It continues to own SDK initialization,
APNs token registration, and the global notification-center delegate. Flutter's scene delegate owns
UI activation callbacks. In UIScene hosts, the plugin passes Customer.io Live Activity URLs to the
released native URL handler and leaves ordinary links and user activities to Flutter.
AppDelegate-only hosts keep the existing manual URL handler described above.
When UIScene and Flutter deep linking are enabled, the plugin also becomes the native SDK's
deep-link callback during plugin registration. The native callback is synchronous but Flutter's
routing result is asynchronous, so the plugin claims the handoff and offers every SDK destination
to Flutter, including `http` and `https` URLs. Flutter's standard navigation APIs report a delivered
route as handled, so the host's Dart router owns unknown-route and browser-opening policy. The plugin
uses `UIApplication.open` only when the navigation channel reports the route as unhandled or no
foreground engine becomes available. This plugin callback and a native `SDKConfigBuilder`
`deepLinkCallback` cannot be combined because the native SDK has one callback slot.
This replaces the native SDK's AppDelegate continuation fallback only in that UIScene configuration;
set `FlutterDeepLinkingEnabled` to `false` when the host owns a different scene router.
Applications that declare UIScene must use Flutter 3.44.8 or newer and use
`FlutterSceneDelegate`, or forward its lifecycle callbacks through Flutter's scene lifecycle
provider. Customer.io cannot receive or diagnose callbacks that a custom scene delegate does not
forward. This release's compatibility scope is one simultaneous window scene, matching the native
and Flutter samples' `UIApplicationSupportsMultipleScenes=false` configuration. Multiple
simultaneous window scenes are not supported. Hosts that enable them retain ownership of Flutter's
scene-to-engine registration and any window-specific routing.

# Contributing

Thanks for taking an interest in our project! We welcome your contributions. 

The checked-in public API baseline is generated with the exact Flutter version
in `scripts/api-extraction-flutter-version.txt` and `dart_apitool` 0.22.1. The
pin avoids the unsupported Dart 3.13 analyzer AST in newer Flutter releases.
Run `./scripts/extract_api.sh` with that Flutter version when an intentional
public API change requires a new baseline.

We value an open, welcoming, diverse, inclusive, and healthy community for this project. We expect all  contributors to follow our [code of conduct](CODE_OF_CONDUCT.md).

# License

[MIT](LICENSE)
