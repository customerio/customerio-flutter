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
//    The file is read as the Android build reads it: `true`, `y` or `1`, in any case, turns a module on, and any other
//    value, an empty one included, turns it off.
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

/// A setting in an .xcconfig file, such as Flutter's Generated.xcconfig. Nil when the file can't be read or doesn't set
/// it.
func readXcconfigSetting(_ key: String, from path: String) -> String? {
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

// java.util.Properties' whitespace: space, tab and form feed.
func isPropertiesWhitespace(_ c: UInt16) -> Bool {
    c == 0x20 || c == 0x09 || c == 0x0C
}

let backslash: UInt16 = 0x5C
let carriageReturn: UInt16 = 0x0D
let lineFeed: UInt16 = 0x0A

/// The logical lines of a .properties file, as java.util.Properties' LineReader reads them: blank lines and comment
/// lines (`#` or `!` first) skipped, leading whitespace removed, and a line that ends in an odd number of backslashes
/// joined with the next one, minus that backslash and the next line's leading whitespace. A comment doesn't continue.
func propertiesLines(_ text: [UInt16]) -> [[UInt16]] {
    var lines: [[UInt16]] = []
    var line: [UInt16] = []
    var skipWhitespace = true
    var continuing = false
    var precedingBackslash = false
    var index = 0
    while index < text.count {
        let c = text[index]
        index += 1
        if skipWhitespace {
            if isPropertiesWhitespace(c) || (!continuing && (c == carriageReturn || c == lineFeed)) {
                continue
            }
            skipWhitespace = false
            continuing = false
        }
        if line.isEmpty && (c == 0x23 || c == 0x21) { // # or !
            while index < text.count && text[index] != carriageReturn && text[index] != lineFeed {
                index += 1
            }
            skipWhitespace = true
            continue
        }
        if c != carriageReturn && c != lineFeed {
            line.append(c)
            precedingBackslash = c == backslash && !precedingBackslash
        } else if line.isEmpty {
            skipWhitespace = true
        } else if precedingBackslash {
            line.removeLast()
            precedingBackslash = false
            skipWhitespace = true
            continuing = true
            if c == carriageReturn && index < text.count && text[index] == lineFeed {
                index += 1
            }
        } else {
            lines.append(line)
            line = []
            skipWhitespace = true
        }
    }
    if !line.isEmpty {
        if precedingBackslash {
            line.removeLast()
        }
        lines.append(line)
    }
    return lines
}

/// Text from a .properties file with its backslash escapes decoded, as java.util.Properties' loadConvert does: `\t`,
/// `\n`, `\r`, `\f`, `\uXXXX`, and a backslash before any other character dropped. Nil for a malformed `\uXXXX`.
func decodePropertiesEscapes(_ text: ArraySlice<UInt16>) -> String? {
    var decoded: [UInt16] = []
    var index = text.startIndex
    while index < text.endIndex {
        var c = text[index]
        index += 1
        if c == backslash {
            // In range: a logical line never ends in an escaping backslash, and neither does a key.
            c = text[index]
            index += 1
            switch c {
            case 0x75: // u
                guard text.endIndex - index >= 4 else { return nil }
                c = 0
                for digit in text[index..<index + 4] {
                    switch digit {
                    case 0x30...0x39: c = c << 4 | (digit - 0x30)
                    case 0x41...0x46: c = c << 4 | (digit - 0x41 + 10)
                    case 0x61...0x66: c = c << 4 | (digit - 0x61 + 10)
                    default: return nil
                    }
                }
                index += 4
            case 0x74: c = 0x09 // t
            case 0x72: c = carriageReturn // r
            case 0x6E: c = lineFeed // n
            case 0x66: c = 0x0C // f
            default: break
            }
        }
        decoded.append(c)
    }
    return String(decoding: decoded, as: UTF16.self)
}

/// The keys and values in a .properties file, read as Gradle reads gradle.properties: java.util.Properties.load on the
/// file's bytes as ISO 8859-1. A key ends at the first `=`, `:` or whitespace that isn't escaped, the value starts
/// after that separator and any whitespace around it, and the last of a repeated key wins. Nil when the file can't be
/// read, or has a malformed `\uXXXX`, which fails the Gradle build too.
func readProperties(at path: String) -> [String: String]? {
    guard let bytes = FileManager.default.contents(atPath: path) else {
        return nil
    }
    var properties: [String: String] = [:]
    for line in propertiesLines(bytes.map { UInt16($0) }) {
        var keyEnd = 0
        var valueStart = line.count
        var hasSeparator = false
        var precedingBackslash = false
        while keyEnd < line.count {
            let c = line[keyEnd]
            if !precedingBackslash && (c == 0x3D || c == 0x3A || isPropertiesWhitespace(c)) { // = or :
                valueStart = keyEnd + 1
                hasSeparator = !isPropertiesWhitespace(c)
                break
            }
            precedingBackslash = c == backslash && !precedingBackslash
            keyEnd += 1
        }
        while valueStart < line.count {
            let c = line[valueStart]
            if !hasSeparator && (c == 0x3D || c == 0x3A) {
                hasSeparator = true
            } else if !isPropertiesWhitespace(c) {
                break
            }
            valueStart += 1
        }
        guard let key = decodePropertiesEscapes(line[..<keyEnd]),
              let value = decodePropertiesEscapes(line[valueStart...]) else {
            return nil
        }
        properties[key] = value
    }
    return properties
}

/// Groovy's String.toBoolean(), which the Android build applies to these keys: true for `true` and `y` in any case,
/// and for `1`, once the characters up to U+0020 are trimmed from both ends, as Java's String.trim() does.
func isGroovyTrue(_ value: String) -> Bool {
    var units = Array(value.utf16)[...]
    while let first = units.first, first <= 0x20 {
        units.removeFirst()
    }
    while let last = units.last, last <= 0x20 {
        units.removeLast()
    }
    let lowercased = units.map { (0x41...0x5A).contains($0) ? $0 + 0x20 : $0 }
    return lowercased == Array("true".utf16) || lowercased == Array("y".utf16) || lowercased == Array("1".utf16)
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
       let app = readXcconfigSetting(
           "FLUTTER_APPLICATION_PATH",
           from: String(packageDirectory[..<range.lowerBound]) + "/Flutter/Generated.xcconfig"
       ) {
        let path = (app as NSString).appendingPathComponent("android/gradle.properties")
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }
    return [environment["PWD"], FileManager.default.currentDirectoryPath]
        .lazy
        .compactMap { $0.flatMap(nearestGradleProperties) }
        .first
}()

let gradlePropertyValues = gradleProperties.flatMap(readProperties)

/// Whether an optional module is turned on: by its key in the app's android/gradle.properties, or, when that file
/// doesn't set the key, by its environment variable. Off when neither says so.
func isModuleEnabled(propertyKey: String, envKey: String) -> Bool {
    if let value = gradlePropertyValues?[propertyKey] {
        return isGroovyTrue(value)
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
        .package(url: "https://github.com/customerio/customerio-ios.git", exact: "5.4.4")
    ],
    targets: [
        .target(
            name: "customer_io",
            dependencies: targetDependencies
        )
    ]
)
