require 'fileutils'
require 'xcodeproj'
require 'json'

phone, dir = ARGV
devices = JSON.parse(IO.popen(%w[xcrun simctl list devices -j], &:read))['devices'].values.flatten
abort 'Use an isolated ObotokStoreReview simulator' unless devices.any? { |d| d['udid'] == phone && d['name'] == 'ObotokStoreReview' }
root = File.expand_path('..', __dir__)
dir = File.expand_path(dir)
FileUtils.mkdir_p(dir)
%w[App Backup Camera Core Family Locked Resources Share Shared Support Tests Widgets].each do |folder|
  FileUtils.ln_sf(File.join(root, folder), File.join(dir, folder)) unless File.exist?(File.join(dir, folder))
end
project_path = File.join(dir, 'Obotok.xcodeproj')
FileUtils.mkdir_p(project_path)
FileUtils.cp(File.join(root, 'Obotok.xcodeproj/project.pbxproj'), project_path)
project = Xcodeproj::Project.open(project_path)
app = project.targets.find { |target| target.name == 'Obotok' }
app.build_configurations.each do |config|
  flags = config.build_settings.fetch('SWIFT_ACTIVE_COMPILATION_CONDITIONS', '$(inherited)')
  config.build_settings['SWIFT_ACTIVE_COMPILATION_CONDITIONS'] = [*flags, 'OBOTOK_PURCHASE_TESTS'].join(' ')
end
target = project.new_target(:unit_test_bundle, 'PlusChecks', :ios, '18.0', nil, :swift)
target.add_dependency(app)
target.add_file_references(%w[PlusChecks ArchiveStoreChecks CameraChecks HouseAppChecks].map { |name| project.main_group.new_file("Tests/#{name}.swift") })
target.resources_build_phase.add_file_reference(project.main_group.new_file('Tests/Plus.storekit'))
target.build_configurations.each do |config|
  config.build_settings.merge!('GENERATE_INFOPLIST_FILE' => 'YES', 'SWIFT_VERSION' => '5.0',
    'PRODUCT_BUNDLE_IDENTIFIER' => 'jp.nomuman.obotok.tests.plus', 'TARGETED_DEVICE_FAMILY' => '1',
    'PRODUCT_NAME' => 'PlusChecks', 'SDKROOT' => 'iphonesimulator', 'TEST_HOST' => '$(BUILT_PRODUCTS_DIR)/Obotok.app/Obotok',
    'BUNDLE_LOADER' => '$(TEST_HOST)')
end
project.save
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app)
scheme.add_build_target(target, false)
scheme.add_test_target(target)
scheme.set_launch_target(app)
scheme.save_as(project.path, 'PlusChecks')
exec('xcodebuild','-jobs','2','-project',project_path,'-scheme','PlusChecks','-configuration','Debug',
     '-derivedDataPath',File.join(dir,'Derived'),'-destination',"id=#{phone}",'-parallel-testing-enabled','NO','OBOTOK_SHARE_HOST=',ENV.fetch('PLUS_ACTION','test'))
