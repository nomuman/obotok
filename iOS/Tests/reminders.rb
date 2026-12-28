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
  navigation = %w[
    testFamilyPlanInvitationAndRecovery testCorrectFamilyCodeAndBrowse testResumeAddingPage
    testDocumentHome testFirstTapAfterClosingCameraReachesHome testThemeSelectionPersists
    testSearchAndCancelShare testCancellingDeletionKeepsTheRecord testEditFromSearchWithoutLeavingResults
    testZoomedPhotoPansBeforeSwipeBack testPullDownPhotoCancelsOrReturnsToSamePosition testPinchStaysInPhoto
    testBackFromAddingPageKeepsOriginalSearch testSwipeBackPreservesSearch
  ]
  selectors = navigation.map { |test| "-only-testing:#{name}/#{name}/#{test}" }
  system(*build, 'test-without-building', *selectors, exception: true)
  manifest = File.join(fixture, 'record.json')
  original = File.read(manifest)
  sample = JSON.parse(original)
  bring = Time.now.utc + 14 * 86_400
  line = bring.strftime('持参日 %Y/%m/%d')
  page = sample.fetch('pages').first
  page['text'] = "冬の工作\n#{line}\n牛乳パックを洗って乾かす"
  page['dates'] = [{
    'id' => '6726D229-9F48-4D89-B34B-5243ECAE89FE', 'date' => bring - Time.utc(2001),
    'source' => line, 'label' => '持参日', 'explicitYear' => true, 'confident' => true
  }]
  begin
    File.write(manifest, JSON.generate(sample))
    system(*build, 'test-without-building', "-only-testing:#{name}/#{name}/testPreparationDateIsOnlyAProposalUntilBooked", exception: true)
    abort 'Cancelling the proposal saved a reminder' if JSON.parse(File.read(manifest))['reminder']
  ensure
    File.write(manifest, original)
  end
  if runtime.end_with?('.iOS-27-0')
    system('xcrun', 'simctl', 'spawn', phone, 'launchctl', 'kickstart', '-k',
           'user/foreground/com.apple.dasd', exception: true)
  end
  system(*build, 'test-without-building', "-only-testing:#{name}/#{name}/testAllowNotifications", exception: true)
  notice = JSON.parse(File.read(manifest))
  pages = notice.fetch('pages')
  abort 'Expected one recovered school page' unless pages.length == 1 && !pages.first.fetch('pending')
  front = '6B859074-6059-423E-90E6-B83055240151'
  FileUtils.cp(File.expand_path('../../webptest/fixtures/device.jpg', __dir__), File.join(fixture, front + '.jpg'))
  pages.first['dates'] = [{
    'id' => 'DF81E180-EAFF-48F2-893D-E51F92C26C15', 'date' => Time.utc(2026, 6, 18) - Time.utc(2001),
    'source' => '提出期限 2026/06/18', 'label' => '提出期限', 'explicitYear' => true, 'confident' => true
  }]
  pages.unshift('id' => front, 'recordID' => notice.fetch('id'), 'format' => 'jpg',
                'createdAt' => pages.first.fetch('createdAt') - 1, 'text' => '取扱説明書',
                'dates' => [], 'tags' => [], 'pending' => false, 'failed' => false)
  date = pages.last.fetch('dates').first
  future = Time.now.utc + 14 * 86_400
  begin
    pages.last['dates'] = [date.merge('date' => future - Time.utc(2001), 'confident' => false,
                                     'source' => future.strftime('提出期限 %Y/%m/%d'))]
    File.write(manifest, JSON.generate(notice))
    system(*build, 'test-without-building', "-only-testing:#{name}/#{name}/testDatePreviewKeepsReadingPosition",
           "-only-testing:#{name}/#{name}/testReviewPhotoWhileChoosingReminder", exception: true)
    abort 'Reviewing the photo saved a reminder' if JSON.parse(File.read(manifest))['reminder']
  ensure
    pages.last['dates'] = [date]
    File.write(manifest, JSON.generate(notice))
  end
  system(*build, 'test-without-building', "-only-testing:#{name}/#{name}/testListOpensDeadlineSource",
         "-only-testing:#{name}/#{name}/testOpenDeliveredReminder", exception: true)
end
