require 'xcodeproj'

project = Xcodeproj::Project.new('Check.xcodeproj')
tests = project.new_target(:ui_test_bundle, 'ReaderUITests', :ios, '17.0')
file = File.expand_path('ReaderUITests.swift', __dir__)
tests.source_build_phase.add_file_reference(project.main_group.new_file(file))
tests.build_configurations.each do |configuration|
  configuration.build_settings.merge!(
    'GENERATE_INFOPLIST_FILE' => 'YES',
    'PRODUCT_BUNDLE_IDENTIFIER' => 'dev.fpvtest.rnpdf.UITests',
    'SWIFT_VERSION' => '5.0',
    'TARGETED_DEVICE_FAMILY' => '1',
    'CODE_SIGN_IDENTITY' => '-'
  )
end
project.save
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(tests, false)
scheme.add_test_target(tests)
scheme.save_as(project.path, 'Check', true)
