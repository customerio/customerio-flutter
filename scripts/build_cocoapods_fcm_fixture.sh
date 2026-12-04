#!/bin/bash

# Builds a fresh `flutter create` iOS app that installs this plugin with CocoaPods and FCM, for the simulator in Debug.
# The CocoaPods sample gets FirebaseMessaging from FlutterFire's pods, so this is what builds the setup in
# doc/fcm-firebase-13.md, where the app adds Firebase's Swift package itself, and the `customer_io/fcm` subspec, which
# installs the FirebaseMessaging pod. It prints the FirebaseMessaging version the app got.
#
# Usage: ./scripts/build_cocoapods_fcm_fixture.sh <fixture-dir> <firebase-package|fcm>
#   firebase-package  `customer_io/fcm-core`, and FirebaseMessaging from Firebase's Swift package on the Runner target
#                     (Up to Next Major Version from 13.0.0, Firestore trait off)
#   fcm               `customer_io/fcm`, and no Swift package
#
# CocoaPods comes from the CocoaPods sample's Gemfile (run `bundle install` in apps/flutter_sample_cocoapods first).
# Firebase 13 needs Xcode 26.2 or later, and the package's traits Xcode 26.4 or later.

set -euo pipefail
export LANG=en_US.UTF-8

if [ $# -ne 2 ] || [[ "$2" != "firebase-package" && "$2" != "fcm" ]]; then
  echo "Usage: $0 <fixture-dir> <firebase-package|fcm>" >&2
  exit 2
fi

repository_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fixture_dir="$1"
setup="$2"
subspec=$([ "$setup" = firebase-package ] && echo fcm-core || echo fcm)
export BUNDLE_GEMFILE="$repository_root/apps/flutter_sample_cocoapods/Gemfile"

rm -rf "$fixture_dir"
flutter create --org io.customer.ci --project-name cio_fcm_fixture --platforms ios "$fixture_dir"
cd "$fixture_dir"
flutter pub add "customer_io:{path: $repository_root}"
perl -0pi -e 's/^flutter:\n/flutter:\n  config:\n    enable-swift-package-manager: false\n/m or die "no flutter section\n"' pubspec.yaml
flutter pub get

# The Podfile `flutter pub get` wrote, with the plugin's subspec and the deployment-target helper the README asks for.
perl -0pi -e "
  s/^# platform :ios, '13.0'/platform :ios, '15.0'/m or die 'no platform line';
  s/^(  use_frameworks!\n)/\$1  pod 'customer_io\/$subspec', :path => '.symlinks\/plugins\/customer_io\/ios'\n/m or die 'no use_frameworks!';
  s/^(post_install do \|installer\|\n)/require File.expand_path(File.join('.symlinks', 'plugins', 'customer_io', 'ios', 'cocoapods_deployment_target'), __dir__)\n\n\$1/m or die 'no post_install';
  s/^(    flutter_additional_ios_build_settings\(target\)\n  end\n)/\$1  CustomerIO::CocoaPodsDeploymentTarget.normalize!(installer, minimum_ios_version: '15.0')\n/m or die 'no build settings loop';
" ios/Podfile

cat > ios/Runner/AppDelegate.swift <<'SWIFT'
import CioFirebaseWrapper
import CioMessagingPushFCM
import Flutter
import FirebaseCore
import FirebaseMessaging
import UIKit

@main
class AppDelegateWithCioIntegration: CioAppDelegateWrapper<AppDelegate> {}

@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    FirebaseApp.configure()
    // Stops the app when CioFirebaseWrapper can't find FirebaseMessaging.
    MessagingPushFCM.initialize(withConfig: MessagingPushConfigBuilder().build())
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}
SWIFT

# The first install integrates CocoaPods into Runner and raises its deployment target, rewriting the project. Xcodeproj
# drops package traits when it rewrites a project, so the package goes in afterwards, as the guide's steps do.
(cd ios && bundle exec pod install)

cp "$repository_root/apps/flutter_sample_cocoapods/ios/Runner/GoogleService-Info.plist" ios/Runner/
bundle exec ruby - "$setup" <<'RUBY'
require 'xcodeproj'

setup = ARGV.fetch(0)
path = 'ios/Runner.xcodeproj'
project = Xcodeproj::Project.open(path)
runner = project.targets.find { |t| t.name == 'Runner' }
runner.add_resources([project.main_group.find_subpath('Runner').new_file('GoogleService-Info.plist')])
if setup == 'firebase-package'
  package = project.new(Xcodeproj::Project::Object::XCRemoteSwiftPackageReference)
  package.repositoryURL = 'https://github.com/firebase/firebase-ios-sdk.git'
  package.requirement = { 'kind' => 'upToNextMajorVersion', 'minimumVersion' => '13.0.0' }
  project.root_object.package_references << package
  product = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
  product.package = package
  product.product_name = 'FirebaseMessaging'
  runner.package_product_dependencies << product
  runner.frameworks_build_phase.add_file_reference(nil).product_ref = product
end
project.save

if setup == 'firebase-package'
  # Firestore off, as Xcode writes it from Package Dependencies > Traits.
  pbxproj = File.join(path, 'project.pbxproj')
  text = File.read(pbxproj)
  text.sub!(/(repositoryURL = "https:\/\/github\.com\/firebase\/firebase-ios-sdk\.git";\n)/) { "#{$1}\t\t\ttraits = (\n\t\t\t);\n" } ||
    abort('no firebase-ios-sdk reference')
  File.write(pbxproj, text)
end
RUBY

# The install customers run after adding the package. It must not warn about FirebaseMessaging coming twice, and it must
# leave the traits alone.
install_log="$(mktemp)"
(cd ios && bundle exec pod install | tee "$install_log")
if grep -q 'gets FirebaseMessaging twice' "$install_log"; then
  echo "❌ pod install warned about FirebaseMessaging coming twice" >&2
  exit 1
fi
if [ "$setup" = firebase-package ] && ! grep -q 'traits = (' ios/Runner.xcodeproj/project.pbxproj; then
  echo "❌ pod install dropped the firebase-ios-sdk package's traits" >&2
  exit 1
fi

flutter build ios --simulator --debug

if [ "$setup" = firebase-package ]; then
  resolved=ios/Runner.xcworkspace/xcshareddata/swiftpm/Package.resolved
  version="$(ruby -rjson -e 'puts JSON.parse(File.read(ARGV[0]))["pins"].find { |p| p["identity"] == "firebase-ios-sdk" }.dig("state", "version")' "$resolved")"
  if grep -q '^  - FirebaseMessaging' ios/Podfile.lock; then
    echo "❌ the FirebaseMessaging pod is installed next to the Swift package" >&2
    exit 1
  fi
  echo "✅ FirebaseMessaging $version from Firebase's Swift package"
else
  version="$(sed -n 's/^  - FirebaseMessaging (\([^)]*\)).*/\1/p' ios/Podfile.lock)"
  echo "✅ FirebaseMessaging $version from its pod"
fi
