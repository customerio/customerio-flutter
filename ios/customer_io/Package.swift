// swift-tools-version: 5.9

import PackageDescription
import Foundation

// MARK: - Optional Module Configuration
//
// The Location, Geofence and Live Activities modules are optional and excluded by default.
// To enable one, use ONE of these approaches (checked in this order):
//
// 1. Set in your Flutter app's android/gradle.properties (recommended, works for both platforms):
//      customerio_location_enabled=true
//      customerio_geofence_enabled=true
//      customerio_live_activities_enabled=true
//    Swift Package Manager caches what this file evaluates to and doesn't notice a change to gradle.properties, so
//    after changing a key, delete ~/Library/Caches/org.swift.swiftpm/manifests before building again.
//
// 2. Set an environment variable (for an app without the key in android/gradle.properties):
//      CIO_LOCATION=true flutter build ios
//      CIO_GEOFENCE=true flutter build ios
//      CIO_LIVE_ACTIVITIES=true flutter build ios
//
// Geofence implies Location: enabling geofence also pulls in the Location
// module, since geofence reacts to location fixes published by it.
//

/// Reads a value for the given key from a Java-style .properties file.
/// Returns nil if the file cannot be read or the key is not found.
func readProperty(_ key: String, from path: String) -> String? {
    guard let content = try? String(contentsOfFile: path, encoding: .utf8) else {
        return nil
    }
    for line in content.components(separatedBy: .newlines) {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("!") {
            continue
        }
        let parts = trimmed.split(separator: "=", maxSplits: 1)
        if parts.count == 2,
           parts[0].trimmingCharacters(in: .whitespaces) == key {
            return parts[1].trimmingCharacters(in: .whitespaces)
        }
    }
    return nil
}

/// The nearest android/gradle.properties at or above `startDir`, checking up to 15 folders.
func nearestGradleProperties(from startDir: String) -> String? {
    var dir = startDir
    for _ in 0..<15 {
        let candidate = (dir as NSString).appendingPathComponent("android/gradle.properties")
        if FileManager.default.fileExists(atPath: candidate) {
            return candidate
        }
        let parent = (dir as NSString).deletingLastPathComponent
        if parent == dir || parent.isEmpty { break }
        dir = parent
    }
    return nil
}

let environment = ProcessInfo.processInfo.environment

/// The app's android/gradle.properties, or nil when the app has none. Flutter evaluates this manifest at
/// `<ios folder>/Flutter/ephemeral/Packages/.packages/customer_io`, a symlink into the pub cache, and Xcode and SwiftPM
/// keep that path in Context.packageDirectory however the build was started (Xcode opened from the Dock, `xcodebuild`
/// run from another folder). Next to it, Flutter's `Flutter/Generated.xcconfig` names the app's folder, even when the
/// ios folder is a symlink to somewhere else. An app without the file (an iOS-only app) doesn't take another
/// project's from a folder above it. Outside that layout, the nearest file above the folder the build started in
/// (PWD, then the current directory) is used.
let gradleProperties: String? = {
    let packageDirectory = Context.packageDirectory
    if let range = packageDirectory.range(of: "/Flutter/ephemeral/Packages/.packages/", options: .backwards),
       let app = readProperty("FLUTTER_APPLICATION_PATH",
                              from: String(packageDirectory[..<range.lowerBound]) + "/Flutter/Generated.xcconfig") {
        let path = (app as NSString).appendingPathComponent("android/gradle.properties")
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }
    return [environment["PWD"], FileManager.default.currentDirectoryPath]
        .lazy
        .compactMap { $0.flatMap(nearestGradleProperties) }
        .first
}()

/// Whether an optional module is turned on: by its key in the app's android/gradle.properties, or, when that file
/// doesn't set the key, by its environment variable. Off when neither says so.
func isModuleEnabled(propertyKey: String, envKey: String) -> Bool {
    if let path = gradleProperties, let value = readProperty(propertyKey, from: path) {
        return value.lowercased() == "true"
    }
    return environment[envKey]?.lowercased() == "true"
}

/// Whether the Geofence module should be included (opt-in).
let useGeofence = isModuleEnabled(
    propertyKey: "customerio_geofence_enabled",
    envKey: "CIO_GEOFENCE"
)

/// Whether the Location module should be included. Opt-in, and also implied by
/// geofence, which depends on it.
let useLocation = isModuleEnabled(
    propertyKey: "customerio_location_enabled",
    envKey: "CIO_LOCATION"
) || useGeofence

let useLiveActivities = isModuleEnabled(
    propertyKey: "customerio_live_activities_enabled",
    envKey: "CIO_LIVE_ACTIVITIES"
)

var targetDependencies: [Target.Dependency] = [
    // Flutter.framework, vended by the package the Flutter tool generates next to this plugin.
    .product(name: "FlutterFramework", package: "FlutterFramework"),
    .product(name: "DataPipelines", package: "customerio-ios"),
    .product(name: "MessagingInApp", package: "customerio-ios"),
    .product(name: "MessagingPushFCM", package: "customerio-ios"),
    .product(name: "CioFirebaseWrapper", package: "customerio-ios"),
    // Visual Notification Inbox UI components.
    .product(name: "MessagingInbox", package: "customerio-ios")
]

if useLocation {
    targetDependencies.append(.product(name: "Location", package: "customerio-ios"))
}

if useGeofence {
    targetDependencies.append(.product(name: "LocationGeofence", package: "customerio-ios"))
}

// Live Activities (iOS) native rendering + built-in templates. Opt-in: the Templates product ships
// SwiftUI widget UI that is dead weight for apps which never run a Live Activity. The plugin's Swift
// is guarded by `#if canImport(CioLiveActivities)`, so it compiles to no-ops when this is off.
// NOTE: requires the customerio-ios pin below to include Live Activities (>= the LA release).
if useLiveActivities {
    targetDependencies.append(contentsOf: [
        .product(name: "LiveActivities", package: "customerio-ios"),
        .product(name: "LiveActivities_Attributes", package: "customerio-ios"),
        .product(name: "LiveActivities_Templates", package: "customerio-ios")
    ])
}

let package = Package(
    name: "customer_io",
    platforms: [
        .iOS("15.0")
    ],
    products: [
        .library(name: "customer-io", targets: ["customer_io"])
    ],
    dependencies: [
        // Generated by the Flutter tool (3.41+) in the same directory as this plugin's symlink.
        // https://docs.flutter.dev/packages-and-plugins/swift-package-manager/for-plugin-authors
        .package(name: "FlutterFramework", path: "../FlutterFramework"),
        // Pinned exactly, matching `native_sdk_version` in pubspec.yaml and the podspec, so one
        // plugin version always resolves one native SDK across every package manager.
        .package(url: "https://github.com/customerio/customerio-ios.git", exact: "5.4.3")
    ],
    targets: [
        .target(
            name: "customer_io",
            dependencies: targetDependencies
        )
    ]
)
