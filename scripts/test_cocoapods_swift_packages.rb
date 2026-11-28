# frozen_string_literal: true

# Unit tests for ios/cocoapods_swift_packages.rb against real Xcodeproj projects and stubbed CocoaPods targets, plus
# the two podspecs evaluated by CocoaPods.
# Usage: ruby scripts/test_cocoapods_swift_packages.rb (needs the xcodeproj gem; the podspec tests also need cocoapods,
# skipped without it). CI runs it with the CocoaPods sample's Gemfile, which pins a minitest that CocoaPods accepts.

require 'fileutils'
require 'json'
require 'securerandom'
require 'tmpdir'
require 'minitest/autorun'
require 'xcodeproj'
begin
  require 'cocoapods'
  COCOAPODS_LOADED = true
rescue LoadError, Gem::LoadError
  COCOAPODS_LOADED = false
  # The module only needs this from CocoaPods.
  module Pod
    class Informative < StandardError; end
  end
end
require_relative '../ios/cocoapods_swift_packages'

class CocoaPodsSwiftPackagesTest < Minitest::Test
  REPO_ROOT = File.expand_path('..', __dir__)
  URL = CustomerIO::SwiftPackages::CUSTOMERIO_IOS_URL
  BASE_PRODUCTS = %w[CioFirebaseWrapper DataPipelines MessagingInApp MessagingInbox MessagingPushFCM].freeze

  Spec = Struct.new(:name)
  PodTarget = Struct.new(:pod_name, :label, :specs, :product_module_name, :static) do
    def build_as_static_library?
      static
    end
  end
  InstallationResult = Struct.new(:native_target)
  InstallationResults = Struct.new(:pod_target_installation_results)
  Config = Struct.new(:installation_root)
  Installer = Struct.new(:pod_targets, :pods_project, :pod_target_subprojects, :target_installation_results,
                         :aggregate_targets, :generated_pod_targets, :config)
  XCConfig = Struct.new(:attributes, :saved_to) do
    def save_as(path)
      self.saved_to = path
    end
  end
  AggregateTarget = Struct.new(:xcconfigs) do
    def xcconfig_path(name)
      "Pods-Runner.#{name.downcase}.xcconfig"
    end
  end

  PLUGIN = {
    version: '5.3.2',
    products: %w[DataPipelines MessagingInApp MessagingInbox MessagingPushFCM CioFirebaseWrapper],
    subspecs: {
      'location' => %w[Location],
      'geofence' => %w[Location LocationGeofence],
      'liveactivities' => %w[LiveActivities LiveActivities_Attributes LiveActivities_Templates],
    },
  }.freeze
  RICH_PUSH = { version: '5.3.2', products: %w[MessagingPushFCM], subspecs: {} }.freeze

  def setup
    @dir = Dir.mktmpdir
    @ios = File.join(@dir, 'ios')
    FileUtils.mkdir_p(@ios)
    registrations.clear
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def registrations
    CustomerIO::SwiftPackages.registrations
  end

  def project(name = 'Pods')
    Xcodeproj::Project.new(File.join(@dir, "#{name}.xcodeproj"))
  end

  def library(project, name)
    project.new_target(:static_library, name, :ios, '15.0')
  end

  def framework(project, name)
    project.new_target(:framework, name, :ios, '15.0')
  end

  def installer(pod_targets, pods_project, subprojects: [], results: nil, aggregate: [], generated: nil)
    Installer.new(pod_targets, pods_project, subprojects, results && InstallationResults.new(results), aggregate,
                  generated, Config.new(@ios))
  end

  def pod_target(label, specs = ['customer_io'], pod_name: 'customer_io', static: true)
    PodTarget.new(pod_name, label, specs.map { |s| Spec.new(s) }, pod_name, static)
  end

  def packages(target)
    target.package_product_dependencies.group_by { |d| d.package.repositoryURL }
          .transform_values { |deps| deps.map(&:product_name).sort }
  end

  def write_plugins_dependencies(content)
    File.write(File.join(@dir, '.flutter-plugins-dependencies'), content)
  end

  # Wiring

  def test_links_products_and_builds_a_static_library_into_the_shared_products_folder
    registrations['customer_io'] = PLUGIN
    pods = project
    target = library(pods, 'customer_io')
    xcconfig = XCConfig.new({ 'OTHER_SWIFT_FLAGS' =>
      '-Xcc -fmodule-map-file="${PODS_CONFIGURATION_BUILD_DIR}/customer_io/customer_io.modulemap"' })
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customer_io')], pods,
                                               aggregate: [AggregateTarget.new({ 'Release' => xcconfig })]))

    assert_equal({ URL => BASE_PRODUCTS }, packages(target))
    package = pods.root_object.package_references.first
    assert_equal({ 'kind' => 'exactVersion', 'version' => '5.3.2' }, package.requirement)
    assert_equal ['${PODS_CONFIGURATION_BUILD_DIR}'],
                 target.build_configurations.map { |c| c.build_settings['CONFIGURATION_BUILD_DIR'] }.uniq
    assert_includes xcconfig.attributes['OTHER_SWIFT_FLAGS'], '"${PODS_CONFIGURATION_BUILD_DIR}/customer_io.modulemap"'
    assert_equal 'Pods-Runner.release.xcconfig', xcconfig.saved_to
  end

  # `flutter build ios` passes BUILD_DIR without SYMROOT; Swift packages build under BUILD_DIR.
  def test_a_framework_gets_the_build_dir_products_folder_on_its_swift_search_path
    registrations['customer_io'] = PLUGIN
    pods = project
    target = framework(pods, 'customer_io')
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customer_io', static: false)], pods))
    target.build_configurations.each do |config|
      assert_equal ['$(inherited)', '${PODS_CONFIGURATION_BUILD_DIR}'], config.build_settings['SWIFT_INCLUDE_PATHS']
      assert_nil config.build_settings['CONFIGURATION_BUILD_DIR']
    end
    refute_includes CustomerIO::SwiftPackages::SEARCH_PATH, 'SYMROOT'
  end

  def test_subspecs_add_their_products
    registrations['customer_io'] = PLUGIN
    pods = project
    target = library(pods, 'customer_io')
    specs = %w[customer_io customer_io/nopush customer_io/fcm customer_io/geofence customer_io/liveactivities]
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customer_io', specs)], pods))
    expected = (BASE_PRODUCTS + %w[LiveActivities LiveActivities_Attributes LiveActivities_Templates Location
                                   LocationGeofence]).sort
    assert_equal({ URL => expected }, packages(target))
  end

  def test_rerunning_without_a_subspec_removes_what_it_added
    registrations['customer_io'] = PLUGIN
    pods = project
    target = library(pods, 'customer_io')
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customer_io', %w[customer_io customer_io/location])], pods))
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customer_io')], pods))
    assert_equal({ URL => BASE_PRODUCTS }, packages(target))
    assert_equal [URL], pods.root_object.package_references.map(&:repositoryURL)
  end

  def test_a_new_pin_updates_the_existing_package_reference
    pods = project
    target = library(pods, 'customer_io')
    registrations['customer_io'] = PLUGIN.merge(version: '5.3.1')
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customer_io')], pods))
    registrations['customer_io'] = PLUGIN
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customer_io')], pods))
    assert_equal 1, pods.root_object.package_references.size
    assert_equal '5.3.2', pods.root_object.package_references.first.requirement['version']
    assert_equal({ URL => BASE_PRODUCTS }, packages(target))
  end

  def test_finds_targets_in_sub_projects_and_scoped_targets
    registrations['customer_io'] = PLUGIN
    pods = project
    sub = project('customer_io')
    static = library(sub, 'customer_io-library')
    dynamic = framework(sub, 'customer_io-framework')
    targets = [pod_target('customer_io-library'), pod_target('customer_io-framework', static: false)]
    CustomerIO::SwiftPackages.apply!(installer(targets, pods, subprojects: [sub]))
    [static, dynamic].each { |t| assert_equal BASE_PRODUCTS, packages(t)[URL] }
    assert_empty pods.root_object.package_references
    assert_equal 1, sub.root_object.package_references.size
  end

  def test_each_variant_gets_the_products_of_its_own_subspecs
    registrations['customer_io'] = PLUGIN
    pods = project
    plain = library(pods, 'customer_io-library')
    with_location = framework(pods, 'customer_io-framework')
    targets = [pod_target('customer_io-library'),
               pod_target('customer_io-framework', %w[customer_io customer_io/location], static: false)]
    CustomerIO::SwiftPackages.apply!(installer(targets, pods))
    assert_equal BASE_PRODUCTS, packages(plain)[URL]
    assert_equal (BASE_PRODUCTS + %w[Location]).sort, packages(with_location)[URL]
  end

  def test_two_static_variants_keep_their_own_folders
    registrations['customer_io'] = PLUGIN
    pods = project
    location = library(pods, 'customer_io-location')
    live = library(pods, 'customer_io-live')
    targets = [pod_target('customer_io-location', %w[customer_io customer_io/location]),
               pod_target('customer_io-live', %w[customer_io customer_io/liveactivities])]
    flags = '-fmodule-map-file="${PODS_CONFIGURATION_BUILD_DIR}/customer_io-location/customer_io.modulemap"'
    xcconfig = XCConfig.new({ 'OTHER_SWIFT_FLAGS' => flags })
    CustomerIO::SwiftPackages.apply!(installer(targets, pods, aggregate: [AggregateTarget.new({ 'Release' => xcconfig })]))
    [location, live].each do |target|
      assert_nil target.build_configurations.first.build_settings['CONFIGURATION_BUILD_DIR']
      assert_includes target.build_configurations.first.build_settings['SWIFT_INCLUDE_PATHS'],
                      CustomerIO::SwiftPackages::SEARCH_PATH
    end
    assert_equal flags, xcconfig.attributes['OTHER_SWIFT_FLAGS']
    assert_includes packages(location)[URL], 'Location'
    assert_includes packages(live)[URL], 'LiveActivities_Templates'
  end

  def test_uses_cocoapods_installation_results_when_present
    registrations['customer_io'] = PLUGIN
    elsewhere = library(project('Other'), 'customer_io')
    results = { 'customer_io' => InstallationResult.new(elsewhere) }
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customer_io')], project, results: results))
    assert_equal BASE_PRODUCTS, packages(elsewhere)[URL]
  end

  def test_a_missing_or_sourceless_target_fails_with_a_message
    registrations['customer_io'] = PLUGIN
    error = assert_raises(Pod::Informative) do
      CustomerIO::SwiftPackages.apply!(installer([pod_target('customer_io')], project))
    end
    assert_match(/couldn't find the Xcode target `customer_io`/, error.message)
    assert_match(%r{customerio-flutter/issues}, error.message)

    pods = project
    pods.new_aggregate_target('customer_io')
    assert_raises(Pod::Informative) { CustomerIO::SwiftPackages.apply!(installer([pod_target('customer_io')], pods)) }
  end

  def test_new_objects_never_reuse_an_id
    registrations['customer_io'] = PLUGIN
    pods = project
    target = library(pods, 'customer_io')
    taken = target.uuid
    ids = [taken, taken] + (1..9).map { |i| format('AAAAAAAAAAAAAAAAAAAAAAA%d', i) }
    pods.define_singleton_method(:generate_uuid) { ids.shift || SecureRandom.hex(12).upcase }
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customer_io')], pods))
    assert_equal target, pods.objects_by_uuid[taken]
    assert_equal BASE_PRODUCTS.size, target.package_product_dependencies.size
  end

  def test_rich_push_links_the_fcm_push_product
    registrations['customer_io_richpush'] = RICH_PUSH
    pods = project
    target = framework(pods, 'customer_io_richpush')
    specs = %w[customer_io_richpush/fcm]
    targets = [pod_target('customer_io_richpush', specs, pod_name: 'customer_io_richpush', static: false)]
    CustomerIO::SwiftPackages.apply!(installer(targets, pods))
    assert_equal({ URL => %w[MessagingPushFCM] }, packages(target))
  end

  def test_the_app_and_extension_pods_share_one_package_reference
    registrations['customer_io'] = PLUGIN
    registrations['customer_io_richpush'] = RICH_PUSH
    pods = project
    app = framework(pods, 'customer_io')
    extension = framework(pods, 'customer_io_richpush')
    targets = [pod_target('customer_io', static: false),
               pod_target('customer_io_richpush', %w[customer_io_richpush/fcm], pod_name: 'customer_io_richpush',
                                                                               static: false)]
    CustomerIO::SwiftPackages.apply!(installer(targets, pods))
    assert_equal 1, pods.root_object.package_references.size
    assert_equal BASE_PRODUCTS, packages(app)[URL]
    assert_equal %w[MessagingPushFCM], packages(extension)[URL]
  end

  def test_applies_once_per_install
    registrations['customer_io'] = PLUGIN
    pods = project
    target = library(pods, 'customer_io')
    install = installer([pod_target('customer_io')], pods)
    CustomerIO::SwiftPackages.apply!(install)
    target.package_product_dependencies.clear
    CustomerIO::SwiftPackages.apply!(install)
    assert_empty target.package_product_dependencies
  end

  def test_a_target_cocoapods_kept_from_the_last_install_is_left_as_is
    registrations['customer_io'] = PLUGIN
    pods = project
    kept = library(pods, 'customer_io')
    xcconfig = XCConfig.new({ 'OTHER_SWIFT_FLAGS' =>
      '-fmodule-map-file="${PODS_CONFIGURATION_BUILD_DIR}/customer_io/customer_io.modulemap"' })
    CustomerIO::SwiftPackages.apply!(installer([pod_target('customer_io')], pods, generated: [],
                                               aggregate: [AggregateTarget.new({ 'Release' => xcconfig })]))
    assert_empty kept.package_product_dependencies
    assert_includes xcconfig.attributes['OTHER_SWIFT_FLAGS'], '"${PODS_CONFIGURATION_BUILD_DIR}/customer_io.modulemap"'
  end

  # Refusals

  def test_refuses_customerio_ios_trunk_pods_and_says_what_replaces_them
    registrations['customer_io'] = PLUGIN
    pods = project
    library(pods, 'customer_io')
    targets = [pod_target('customer_io'),
               pod_target('CustomerIOLiveActivitiesAttributes', pod_name: 'CustomerIOLiveActivitiesAttributes'),
               pod_target('CustomerIOLiveActivitiesTemplates', pod_name: 'CustomerIOLiveActivitiesTemplates'),
               pod_target('CioFirebaseWrapper', pod_name: 'CioFirebaseWrapper')]
    error = assert_raises(Pod::Informative) { CustomerIO::SwiftPackages.apply!(installer(targets, pods)) }
    assert_match(/CocoaPods releases: CioFirebaseWrapper, CustomerIOLiveActivitiesAttributes, CustomerIOLiveActivitiesTemplates\./,
                 error.message)
    assert_includes error.message, "pod 'customer_io_richpush/fcm', :path => '.symlinks/plugins/customer_io/ios'"
    assert_includes error.message, '"Up to Next Major Version" from 5.0.0'
    assert_includes error.message, 'LiveActivities_Attributes and LiveActivities_Templates'
    assert_includes error.message, 'doc/migrate-5-to-6.md'
  end

  def test_the_widget_range_starts_at_the_pins_major_version
    registrations['customer_io'] = PLUGIN.merge(version: '6.1.4')
    targets = [pod_target('CustomerIOLiveActivitiesAttributes', pod_name: 'CustomerIOLiveActivitiesAttributes')]
    error = assert_raises(Pod::Informative) { CustomerIO::SwiftPackages.refuse_trunk_pods!(installer(targets, project)) }
    assert_includes error.message, '"Up to Next Major Version" from 6.0.0'
  end

  def test_other_pods_with_similar_names_are_not_refused
    targets = [pod_target('customer_io'), pod_target('customer_io_richpush', pod_name: 'customer_io_richpush'),
               pod_target('FirebaseMessaging', pod_name: 'FirebaseMessaging'),
               pod_target('CustomerSupportKit', pod_name: 'CustomerSupportKit')]
    CustomerIO::SwiftPackages.refuse_trunk_pods!(installer(targets, project))
  end

  def test_refuses_the_plugin_pod_when_flutter_uses_swift_package_manager
    write_plugins_dependencies(JSON.generate('swift_package_manager_enabled' => { 'ios' => true, 'macos' => false }))
    specs = %w[customer_io/fcm customer_io/geofence customer_io/liveactivities]
    error = assert_raises(Pod::Informative) do
      CustomerIO::SwiftPackages.refuse_unsupported_pods!(installer([pod_target('customer_io', specs)], project))
    end
    assert_includes error.message, 'Swift Package Manager is on for this app'
    assert_includes error.message, '(customer_io/fcm, customer_io/geofence, customer_io/liveactivities)'
    assert_includes error.message, "  customerio_geofence_enabled=true\n  customerio_live_activities_enabled=true"
    refute_includes error.message, 'customerio_location_enabled'
    assert_includes error.message, 'enable-swift-package-manager: false'
  end

  def test_the_swift_package_manager_refusal_names_no_gradle_keys_without_module_subspecs
    write_plugins_dependencies(JSON.generate('swift_package_manager_enabled' => { 'ios' => true }))
    error = assert_raises(Pod::Informative) do
      CustomerIO::SwiftPackages.refuse_unsupported_pods!(installer([pod_target('customer_io', %w[customer_io/fcm])],
                                                                   project))
    end
    refute_includes error.message, 'gradle.properties'
  end

  def test_rich_push_alone_is_fine_with_swift_package_manager
    write_plugins_dependencies(JSON.generate('swift_package_manager_enabled' => { 'ios' => true }))
    targets = [pod_target('customer_io_richpush', %w[customer_io_richpush/fcm], pod_name: 'customer_io_richpush')]
    CustomerIO::SwiftPackages.refuse_unsupported_pods!(installer(targets, project))
  end

  def test_the_plugin_pod_is_fine_without_swift_package_manager
    [nil, '{}', '{"swift_package_manager_enabled":{"ios":false}}', 'not json', '[]'].each do |content|
      FileUtils.rm_f(File.join(@dir, '.flutter-plugins-dependencies'))
      write_plugins_dependencies(content) if content
      CustomerIO::SwiftPackages.refuse_unsupported_pods!(installer([pod_target('customer_io')], project))
    end
  end

  # CocoaPods' installer

  class FakeInstaller
    attr_reader :pod_targets, :validated

    def initialize(pod_targets)
      @pod_targets = pod_targets
    end

    def aggregate_targets
      []
    end

    def config
      Config.new('/nonexistent/ios')
    end

    private

    def validate_targets
      @validated = true
    end

    def run_podfile_post_install_hooks; end
  end

  def test_trunk_pods_are_refused_before_cocoapods_validates_targets
    install = FakeInstaller.new([pod_target('CioFirebaseWrapper', pod_name: 'CioFirebaseWrapper')])
    install.singleton_class.prepend(CustomerIO::SwiftPackages::InstallerHook)
    error = assert_raises(Pod::Informative) { install.send(:validate_targets) }
    assert_match(/customer_io_richpush\/fcm/, error.message)
    assert_nil install.validated

    clean = FakeInstaller.new([pod_target('customer_io')])
    clean.singleton_class.prepend(CustomerIO::SwiftPackages::InstallerHook)
    clean.send(:validate_targets)
    assert clean.validated
  end

  def test_packages_are_added_after_the_podfiles_post_install
    registrations['customer_io'] = PLUGIN
    pods = project
    target = library(pods, 'customer_io')
    install = FakeInstaller.new([pod_target('customer_io')])
    install.define_singleton_method(:pods_project) { pods }
    install.define_singleton_method(:pod_target_subprojects) { [] }
    install.define_singleton_method(:target_installation_results) { nil }
    install.singleton_class.prepend(CustomerIO::SwiftPackages::InstallerHook)
    install.send(:run_podfile_post_install_hooks)
    assert_equal BASE_PRODUCTS.size, target.package_product_dependencies.size
  end

  # The real podspecs

  def podspec(name)
    skip 'needs the cocoapods gem' unless COCOAPODS_LOADED
    Pod::Specification.from_file(File.join(REPO_ROOT, 'ios', "#{name}.podspec"))
  end

  def native_sdk_version
    File.read(File.join(REPO_ROOT, 'pubspec.yaml'))[/^\s*native_sdk_version:\s*(\S+)/, 1]
  end

  def all_dependencies(spec)
    ([spec] + spec.recursive_subspecs).flat_map { |s| s.dependencies(Pod::Platform.ios) }.map(&:name).uniq
  end

  def test_the_plugin_podspec_installs_no_customer_io_pod_and_registers_the_pin
    spec = podspec('customer_io')
    names = all_dependencies(spec)
    assert_empty names.grep(CustomerIO::SwiftPackages::TRUNK_POD)
    assert_equal %w[FirebaseMessaging Flutter], names.sort
    assert_equal %w[fcm geofence liveactivities location nopush], spec.subspecs.map(&:base_name).sort
    assert_equal ['nopush'], spec.default_subspecs
    fcm = spec.subspecs.find { |s| s.base_name == 'fcm' }
    firebase = fcm.dependencies(Pod::Platform.ios).find { |d| d.name == 'FirebaseMessaging' }
    assert_equal ['< 14.0.0', '>= 8.7.0'], firebase.requirement.as_list.sort
    assert_equal native_sdk_version, spec.attributes_hash['pod_target_xcconfig']['CUSTOMERIO_IOS_VERSION']

    registration = registrations.fetch('customer_io')
    assert_equal native_sdk_version, registration[:version]
    assert_equal PLUGIN[:products], registration[:products]
    assert_equal PLUGIN[:subspecs], registration[:subspecs]
  end

  def test_the_rich_push_podspec_is_a_static_pod_with_a_source_file_in_its_subspec
    spec = podspec('customer_io_richpush')
    assert_empty all_dependencies(spec)
    assert spec.static_framework
    assert_equal ['fcm'], spec.default_subspecs
    fcm = spec.subspecs.find { |s| s.base_name == 'fcm' }
    pattern = fcm.attributes_hash['source_files']
    refute_empty Dir.glob(File.join(REPO_ROOT, 'ios', pattern))
    assert_equal native_sdk_version, spec.attributes_hash['pod_target_xcconfig']['CUSTOMERIO_IOS_VERSION']
    assert_equal({ version: native_sdk_version, products: %w[MessagingPushFCM], subspecs: {} },
                 registrations.fetch('customer_io_richpush'))
  end

  # Swift Package Manager mode links the same products as the CocoaPods path, at the same pin.
  def test_package_swift_matches_the_podspec
    podspec('customer_io')
    manifest = File.read(File.join(REPO_ROOT, 'ios', 'customer_io', 'Package.swift'))
    assert_equal native_sdk_version, manifest[/customerio-ios\.git", exact: "([^"]+)"/, 1]
    products = manifest.scan(/\.product\(name: "([^"]+)", package: "customerio-ios"\)/).flatten.uniq.sort
    registration = registrations.fetch('customer_io')
    assert_equal (registration[:products] + registration[:subspecs].values.flatten).uniq.sort, products
  end
end
