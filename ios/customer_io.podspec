#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Validate changes with the CocoaPods sample app (apps/flutter_sample_cocoapods) and
# scripts/check_cocoapods_swift_package_install.rb, as the Validate CocoaPods integration workflow does.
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

  # Subspecs choose the native modules, e.g. `pod 'customer_io/fcm', :path => '.symlinks/plugins/customer_io/ios'`.
  # Each adds customerio-ios products (see register below). Without a default subspec, CocoaPods would install all of
  # them; customers opt into push providers, especially FCM, which brings Firebase.
  s.default_subspec = "nopush"

  # The default: no push provider. The plugin still needs the MessagingPush module at runtime.
  s.subspec 'nopush' do |ss|
  end

  # FCM: MessagingPushFCM and CioFirebaseWrapper, plus Google's FirebaseMessaging pod, which customerio-ios's
  # CioFirebaseWrapper pod brought before (FlutterFire's firebase_messaging installs the same pod).
  s.subspec 'fcm' do |ss|
    ss.dependency "FirebaseMessaging", ">= 8.7.0", "< 14.0.0"
  end

  # FCM without the FirebaseMessaging pod, for apps that get Firebase another way (for example from Swift Package
  # Manager). CioFirebaseWrapper finds FirebaseMessaging at runtime. Replaces customerio-ios's `CioFirebaseWrapper/Core` pod.
  s.subspec 'fcm-core' do |ss|
  end

  # Optional modules, opt in by adding the subspec. The plugin's Swift compiles each one's code only when its module
  # can be imported and, outside Swift Package Manager, when its subspec's condition is set: every customerio-ios
  # module builds into one shared folder, so a module another target (or an earlier build) put there must not switch
  # the code on. Geofence includes Location, since geofence reacts to location fixes published by it.
  s.subspec 'location' do |ss|
    ss.pod_target_xcconfig = { 'OTHER_SWIFT_FLAGS' => '-DCIO_LOCATION_ENABLED' }
  end

  s.subspec 'geofence' do |ss|
    ss.pod_target_xcconfig = { 'OTHER_SWIFT_FLAGS' => '-DCIO_LOCATION_ENABLED -DCIO_GEOFENCE_ENABLED' }
  end

  # Live Activities. Kept out of the default on purpose: the Templates product ships SwiftUI widget UI, which is dead
  # weight for the majority of apps that never run a Live Activity.
  s.subspec 'liveactivities' do |ss|
    ss.pod_target_xcconfig = { 'OTHER_SWIFT_FLAGS' => '-DCIO_LIVEACTIVITIES_ENABLED' }
  end

  # CUSTOMERIO_IOS_VERSION records the pin in the spec, so CocoaPods' incremental installation regenerates the target
  # (and its package) when native_sdk_version changes.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'CUSTOMERIO_IOS_VERSION' => native_sdk_version }
  s.swift_version = '5.0'

  CustomerIOFlutter::SwiftPackages.register(s,
    version: native_sdk_version,
    products: %w[DataPipelines MessagingInApp MessagingInbox],
    subspecs: {
      'nopush' => %w[MessagingPush],
      'fcm' => %w[MessagingPushFCM CioFirebaseWrapper],
      'fcm-core' => %w[MessagingPushFCM CioFirebaseWrapper],
      'location' => %w[Location],
      'geofence' => %w[Location LocationGeofence],
      'liveactivities' => %w[LiveActivities LiveActivities_Attributes LiveActivities_Templates],
    }
  )
end
