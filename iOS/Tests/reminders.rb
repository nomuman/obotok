require 'fileutils'
require 'json'
require 'tmpdir'
require 'xcodeproj'

phone, bundle, record = ARGV
abort 'Expected the Obotok test app' unless bundle == 'jp.nomuman.obotok'
devices = JSON.parse(IO.popen(%w[xcrun simctl list devices -j], &:read)).fetch('devices')
runtime = devices.find { |_, list| list.any? { |d| d['udid'] == phone && d['name'] == 'ObotokCheck' } }&.first
abort 'Expected the disposable simulator' unless runtime
data = IO.popen(['xcrun', 'simctl', 'get_app_container', phone, bundle, 'data'], &:read).strip
fixture = File.join(data, 'Library/Application Support/Obotok/CC707670-1859-43CC-AB82-2D414DD871B5')
abort 'Expected the simulator fixture' unless File.identical?(record, fixture)

if runtime.end_with?('.iOS-27-0')
  system('xcrun', 'simctl', 'shutdown', phone, exception: true)
  system('xcrun', 'simctl', 'boot', phone, exception: true)
  system('xcrun', 'simctl', 'bootstatus', phone, '-b', exception: true)
  loaded = IO.popen(['xcrun', 'simctl', 'get_app_container', phone, bundle, 'data'], &:read).strip
  abort 'Expected to retain the same app container' unless File.identical?(loaded, data)
end

Dir.mktmpdir('ObotokReminder') do |dir|
  name = 'ReminderProbe'
  FileUtils.cp(File.join(__dir__, name + '.swift'), dir)
  project = Xcodeproj::Project.new(File.join(dir, name + '.xcodeproj'))
  target = project.new_target(:ui_test_bundle, name, :ios, '18.0', nil, :swift)
  target.add_file_references([project.main_group.new_file(name + '.swift')])
  target.build_configurations.each do |config|
    config.build_settings.merge!('GENERATE_INFOPLIST_FILE' => 'YES', 'SWIFT_VERSION' => '5.0',
                                 'PRODUCT_BUNDLE_IDENTIFIER' => bundle + '.tests.simulator',
                                 'TARGETED_DEVICE_FAMILY' => '1', 'SDKROOT' => 'iphonesimulator')
  end
  project.save
  scheme = Xcodeproj::XCScheme.new
  scheme.add_build_target(target, false)
  scheme.add_test_target(target)
  scheme.save_as(project.path, name)
  build = ['xcodebuild', '-jobs', '2', '-project', project.path.to_s, '-scheme', name,
           '-configuration', 'Debug', '-derivedDataPath', File.join(dir, 'build'),
           '-destination', "id=#{phone}", '-parallel-testing-enabled', 'NO']
  system(*build, 'build-for-testing', exception: true)
  system(*build, 'test-without-building', "-only-testing:#{name}/#{name}/testDocumentHome",
         "-only-testing:#{name}/#{name}/testSearchAndCancelShare", exception: true)
  if runtime.end_with?('.iOS-27-0')
    system('xcrun', 'simctl', 'spawn', phone, 'launchctl', 'kickstart', '-k',
           'user/foreground/com.apple.dasd', exception: true)
  end
  system(*build, 'test-without-building', "-only-testing:#{name}/#{name}/testAllowNotifications", exception: true)
  system(*build, 'test-without-building', "-only-testing:#{name}/#{name}/testOpenDeliveredReminder", exception: true)
end
