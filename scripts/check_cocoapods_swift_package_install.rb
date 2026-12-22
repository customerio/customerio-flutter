# frozen_string_literal: true

# Checks an app's `pod install` result for the CocoaPods path: no customerio-ios CocoaPods pod was installed, and the
# customer_io and customer_io_richpush pods' Xcode targets (one per variant) link the customerio-ios products their
# installed subspecs call for, at pubspec.yaml's native_sdk_version.
# Usage: ruby scripts/check_cocoapods_swift_package_install.rb <app>/ios (needs the cocoapods gem)

require 'cocoapods'
require_relative '../ios/cocoapods_swift_packages'

ios = File.expand_path(ARGV.fetch(0) { abort "usage: #{$PROGRAM_NAME} <app>/ios" })
repo = File.expand_path('..', __dir__)
# Evaluating the podspecs registers each pod's products and subspecs.
%w[customer_io customer_io_richpush].each { |name| Pod::Specification.from_file(File.join(repo, 'ios', "#{name}.podspec")) }
registrations = CustomerIOFlutter::SwiftPackages.registrations
url = CustomerIOFlutter::SwiftPackages::CUSTOMERIO_IOS_URL
failures = []

lock = Pod::Lockfile.from_file(Pathname(File.join(ios, 'Podfile.lock')))
pods = lock.pod_names
trunk = pods.map { |name| name.split('/').first }.uniq.grep(CustomerIOFlutter::SwiftPackages::TRUNK_POD)
failures << "customerio-ios CocoaPods pods installed: #{trunk.join(', ')}" unless trunk.empty?

project = Xcodeproj::Project.open(File.join(ios, 'Pods', 'Pods.xcodeproj'))
registrations.each do |pod, registration|
  next unless pods.include?(pod) || pods.any? { |name| name.start_with?("#{pod}/") }

  subspecs = pods.select { |name| name.start_with?("#{pod}/") }.map { |name| name.split('/', 2)[1] }
  # When app targets name different subspecs, CocoaPods builds one variant of the pod per subspec, such as
  # customer_io_richpush-fcm and customer_io_richpush-carousel.
  targets = project.targets.select do |t|
    (t.name == pod || t.name.start_with?("#{pod}-")) && t.respond_to?(:package_product_dependencies)
  end
  # Subspec lines without the root pod (a Swift Package Manager app) give customer_io no sources, so CocoaPods makes no
  # buildable target for it and nothing to link.
  if pod == CustomerIOFlutter::SwiftPackages::PLUGIN_POD && !pods.include?(pod) && targets.empty?
    puts "#{pod} (#{subspecs.join(', ')}): nothing built (subspec lines only)"
    next
  end
  failures << "#{pod}: no Xcode target with package dependencies in the Pods project" if targets.empty?
  targets.each do |target|
    built = target.name == pod ? subspecs : [target.name.delete_prefix("#{pod}-")]
    expected = (registration[:products] + built.flat_map { |s| registration[:subspecs].fetch(s, []) }).uniq.sort
    linked = target.package_product_dependencies.select { |d| d.package&.repositoryURL == url }
    actual = linked.map(&:product_name).sort
    failures << "#{target.name}: links #{actual.inspect}, expected #{expected.inspect}" unless actual == expected
    requirements = linked.map { |d| d.package.requirement }.uniq
    unless requirements == [{ 'kind' => 'exactVersion', 'version' => registration[:version] }]
      failures << "#{target.name}: customerio-ios requirement #{requirements.inspect}, expected exactly #{registration[:version]}"
    end
    puts "#{target.name} (#{built.join(', ')}): #{actual.join(', ')}"
  end
end

abort "FAILED\n- #{failures.join("\n- ")}" unless failures.empty?
puts 'OK: no customerio-ios CocoaPods pods; customerio-ios linked from its Swift package at native_sdk_version'
