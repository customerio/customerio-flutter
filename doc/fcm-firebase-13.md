# FCM on iOS with Firebase 13

Firebase stopped publishing CocoaPods pods after 12.19: Firebase 13 and later ship only as a Swift package.

Apps on `pod 'customer_io/fcm'` need no change today. It keeps installing the FirebaseMessaging pod, and 12.19.0 is the
last FirebaseMessaging pod Firebase published, so those apps get no further FirebaseMessaging fixes (with FlutterFire's
pods, the app gets the version FlutterFire pins). When you want Firebase 13, this guide moves FirebaseMessaging to your
app with `customer_io/fcm-core`.

## Find your setup

| Your setup | Firebase you get | What to do |
| --- | --- | --- |
| Swift Package Manager on (the default), with FlutterFire's `firebase_messaging` | What your FlutterFire version pins: Firebase 13 from `firebase_core` 5.0.0, an older Firebase before that | Nothing in the plugin. The plugin's `Package.swift` links FCM without Firebase, so upgrading FlutterFire upgrades Firebase. For Firebase 13, use `firebase_core` 5.0.0 and `firebase_messaging` 17.0.0 or later. |
| CocoaPods, with FlutterFire's `firebase_messaging` | What your FlutterFire version pins, Firebase 12 at most, since there are no newer pods | Nothing today: `customer_io/fcm` and `customer_io/fcm-core` both use FlutterFire's FirebaseMessaging pod. For Firebase 13, turn on Swift Package Manager for the app, upgrade to `firebase_core` 5.0.0 and `firebase_messaging` 17.0.0 or later, and remove the `customer_io` lines from `ios/Podfile` ([steps](migrate-5-to-6.md#swift-package-manager-on-with-customer_io-pod-lines)). Add-to-app modules install plugins with CocoaPods, so a host app with FlutterFire stays on Firebase 12 for now. |
| CocoaPods, without FlutterFire (for example an add-to-app host app) | FirebaseMessaging 12.19.0 at most with `customer_io/fcm`, the last FirebaseMessaging pod | Nothing today. For Firebase 13, follow the steps below. |

## Check first: other pods that use Firebase's libraries

`customer_io/fcm` brings FirebaseMessaging and the pods it depends on: FirebaseCore, FirebaseCoreInternal,
FirebaseInstallations, GoogleDataTransport, GoogleUtilities, nanopb and PromisesObjC. In `ios/Podfile.lock`, check
whether any other pod depends on one of them, for example FlutterFire's `firebase_*` plugins, Google Sign-In (through
AppCheckCore) or ML Kit. Firebase's Swift package brings its own copies of those libraries, so next to such a pod the
app can fail to build (`Redefinition of module 'FBLPromises'`) or link two copies. If your app has one, stay on pods for
now: keep `customer_io/fcm`, or use `customer_io/fcm-core` with FlutterFire's or your own Firebase pods.

## Move to Firebase's Swift package

1. In `ios/Podfile`, change the `customer_io/fcm` line to `customer_io/fcm-core`, keeping its path (in an add-to-app
   host, the path into your Flutter module):

   ```ruby
   pod 'customer_io/fcm-core', :path => '.symlinks/plugins/customer_io/ios'
   ```

2. Run `pod install` in `ios/`. It removes the FirebaseMessaging pod.
3. Open `ios/Runner.xcworkspace` in Xcode, select your project, and open **Package Dependencies**. Click **+**, enter
   `https://github.com/firebase/firebase-ios-sdk.git`, choose **Up to Next Major Version** from `13.0.0`, and click
   **Add Package**. Add the **FirebaseMessaging** product to your app target (Runner, or your host app's target) only.
4. On Xcode 26.4 or later, select firebase-ios-sdk in **Package Dependencies** and turn off its **Firestore** trait
   unless your app uses Firestore. It's on by default and makes Xcode download nearly 1 GB more (gRPC and its
   dependencies), even for FirebaseMessaging alone.
5. Build your app through `ios/Runner.xcworkspace`, as `flutter build ios` does. Commit `ios/Podfile`,
   `ios/Podfile.lock`, `ios/Runner.xcodeproj/project.pbxproj`, and
   `ios/Runner.xcworkspace/xcshareddata/swiftpm/Package.resolved` if you commit it.

Your `AppDelegate` code stays as it is: keep `import FirebaseCore`, `import FirebaseMessaging` and
`FirebaseApp.configure()`. Check Firebase's release notes from 12 to 13 for the Firebase calls your app makes itself.

### Requirements

- Xcode 26.2 or later (Firebase 13's `Package.swift` needs it) and iOS 15 (the plugin already needs it).
- Builds fetch Firebase from github.com and its binaries from dl.google.com.
- `use_frameworks!` is no longer needed for Firebase. Keep it if other pods need it, as Flutter's Podfile template does.

### After later `pod install` runs

- `pod install` prints `Xcodeproj doesn't know about the following attributes {"traits" => []}` once the Firestore
  trait is off. It's harmless.
- When `pod install` rewrites your Xcode project (for example when it first integrates a new target), it drops the
  trait setting, and the next build downloads Firestore's dependencies again. If `git diff` shows the `traits` lines
  removed from `project.pbxproj`, turn the trait off again.
- `pod install` warns when an app target lists the package's FirebaseMessaging product and also gets the
  FirebaseMessaging pod, and says which change fixes it. It doesn't see FirebaseMessaging that comes through another
  Swift package (one of your own that depends on firebase-ios-sdk, say), so check those yourself. `flutter build ios`
  shows `pod install`'s output only with `-v` or when it fails, so run `pod install` in `ios/` yourself after changing
  the Podfile or the package.

## Troubleshooting

- The app stops at launch with `MessagingPushFCM needs FirebaseMessaging, but it isn't linked into the app`: the
  FirebaseMessaging product isn't on your app target (step 3).
- `Redefinition of module 'FBLPromises'`, or `Class FIR... is implemented in both` in the console: Firebase or its
  Google libraries come from both pods and the Swift package. See [Check first](#check-first-other-pods-that-use-firebases-libraries).
