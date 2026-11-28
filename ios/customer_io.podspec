#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint customer_io.podspec` to validate before publishing.
#
# For apps whose pods CocoaPods installs: Swift Package Manager turned off, or an add-to-app host app. Flutter's Swift
# Package Manager mode uses customer_io/Package.swift instead. Either way the native SDK comes from customerio-ios's
# Swift package on GitHub, pinned to native_sdk_version: cocoapods_swift_packages.rb adds the package to this pod's
# Xcode target during `pod install`. No Customer.io pod is installed.
#
require 'yaml'
require_relative 'cocoapods_swift_packages'

podspec_config = YAML.load_file(File.join(__dir__, '..', 'pubspec.yaml'))
# The native_sdk_version is the version of iOS native SDK that the Flutter plugin is compatible with.
native_sdk_version = podspec_config['flutter']['plugin']['platforms']['ios']['native_sdk_version'].to_s

Pod::Spec.new do |s|
  s.name        = podspec_config['name']
  s.version     = podspec_config['version']
  s.summary     = podspec_config['description']
  s.homepage    = podspec_config['homepage']
  s.license     = { :file => '../LICENSE' }
  s.author      = { "CustomerIO Team" => "win@customer.io" }
  s.source      = { :path => '.' }
  s.source_files = 'customer_io/Sources/customer_io/**/*.swift'
  s.dependency 'Flutter'
  s.platform = :ios, '15.0'

  # The default subspec links no extra modules. Subspecs are how a Podfile turns optional modules on, e.g.
  #   pod 'customer_io/location', :path => '.symlinks/plugins/customer_io/ios'
  # (android/gradle.properties does the same in Swift Package Manager mode).
  s.default_subspec = "nopush"

  # Kept so existing Podfiles install unchanged. The plugin always links MessagingPushFCM and CioFirebaseWrapper, as in
  # Swift Package Manager mode; CioFirebaseWrapper finds FirebaseMessaging at runtime and links no Firebase itself.
  s.subspec 'nopush' do |ss|
  end

  # FCM. FirebaseMessaging is Google's pod (FlutterFire's firebase_messaging installs the same one), required here as
  # customerio-ios's CioFirebaseWrapper pod did, so apps that got it this way keep it.
  s.subspec 'fcm' do |ss|
    ss.dependency "FirebaseMessaging", ">= 8.7.0", "< 14.0.0"
  end

  # Optional modules, opt in by adding the subspec. Each adds customerio-ios products (see register below); the
  # plugin's Swift is guarded by `#if canImport(...)`, so it compiles to no-ops without them.
  # Geofence includes Location, since geofence reacts to location fixes published by it.
  s.subspec 'location' do |ss|
  end

  s.subspec 'geofence' do |ss|
  end

  # Live Activities. Kept out of the default on purpose: the Templates product ships SwiftUI widget UI, which is dead
  # weight for the majority of apps that never run a Live Activity.
  s.subspec 'liveactivities' do |ss|
  end

  # CUSTOMERIO_IOS_VERSION records the pin in the spec, so CocoaPods' incremental installation regenerates the target
  # (and its package) when native_sdk_version changes.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'CUSTOMERIO_IOS_VERSION' => native_sdk_version }
  s.swift_version = '5.0'

  CustomerIO::SwiftPackages.register(s,
    version: native_sdk_version,
    products: %w[DataPipelines MessagingInApp MessagingInbox MessagingPushFCM CioFirebaseWrapper],
    subspecs: {
      'location' => %w[Location],
      'geofence' => %w[Location LocationGeofence],
      'liveactivities' => %w[LiveActivities LiveActivities_Attributes LiveActivities_Templates],
    }
  )
end
