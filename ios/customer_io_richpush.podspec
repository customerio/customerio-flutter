#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Validate changes with the CocoaPods sample app (apps/flutter_sample_cocoapods) and
# scripts/check_cocoapods_swift_package_install.rb, as the Validate CocoaPods integration workflow does.
#
# Used by customers to link native push modules into their app extension targets: the Notification Service Extension
# (NSE) for rich push, and the Notification Content Extension that draws push carousels:
#   target 'NotificationServiceExtension' do
#     pod 'customer_io_richpush/fcm', :path => '.symlinks/plugins/customer_io/ios'
#   end
#   target 'PushCarouselContentExtension' do
#     pod 'customer_io_richpush/carousel', :path => '.symlinks/plugins/customer_io/ios'
#   end
# It works whether or not the app itself uses Swift Package Manager. The module comes from customerio-ios's Swift
# package on GitHub, pinned to native_sdk_version: cocoapods_swift_packages.rb adds the package to this pod's Xcode
# target during `pod install`. No Customer.io pod is installed.
#
require 'yaml'
require_relative 'cocoapods_swift_packages'

podspec_config = YAML.load_file(File.join(__dir__, '..', 'pubspec.yaml'))
# The native_sdk_version is the version of iOS native SDK that the Flutter plugin is compatible with.
native_sdk_version = podspec_config['flutter']['plugin']['platforms']['ios']['native_sdk_version'].to_s

Pod::Spec.new do |s|
  s.name        = "customer_io_richpush"
  s.version     = podspec_config['version']
  s.summary     = podspec_config['description']
  s.homepage    = podspec_config['homepage']
  s.license     = { :file => '../LICENSE' }
  s.author      = { "CustomerIO Team" => "win@customer.io" }
  s.source      = { :path => '.' }
  s.platform = :ios, '15.0'

  # A static pod passes its Swift package products on to the extension that links it. A dynamic framework built from
  # the one placeholder file below would contain none of customerio-ios (React Native's CocoaPods path hit exactly that).
  s.static_framework = true

  # `pod 'customer_io_richpush'` alone installs `fcm` too. The source file sits in the subspec because CocoaPods leaves
  # the root spec's own files out when a Podfile names only a subspec, and CocoaPods creates an Xcode target (which the
  # Swift package is added to) only for a pod with sources.
  s.default_subspec = 'fcm'
  %w[fcm carousel].each do |name|
    s.subspec(name) { |ss| ss.source_files = 'customer_io_richpush/*.{h,m}' }
  end

  # CUSTOMERIO_IOS_VERSION records the pin in the spec, so CocoaPods' incremental installation regenerates the target
  # (and its package) when native_sdk_version changes.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'CUSTOMERIO_IOS_VERSION' => native_sdk_version }

  CustomerIOFlutter::SwiftPackages.register(s,
    version: native_sdk_version,
    products: [],
    subspecs: { 'fcm' => %w[MessagingPushFCM], 'carousel' => %w[MessagingPushCarousel] }
  )
end
