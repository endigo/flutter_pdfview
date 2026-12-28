Pod::Spec.new do |s|
  s.name = 'RNPdfView'
  s.version = '0.0.1'
  s.summary = 'Fabric PDF viewer using the repository Rust engine'
  s.license = 'MIT'
  s.authors = 'flutter_pdfview contributors'
  s.homepage = 'https://github.com/endigo/flutter_pdfview'
  s.source = { :git => "#{s.homepage}.git" }
  s.platform = :ios, '15.1'
  s.swift_version = '5.0'
  s.source_files = 'ios/*.{swift,mm}'
  s.preserve_paths = 'ios/EngineABI/module.modulemap', 'ios/build-engine.sh'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'SWIFT_INCLUDE_PATHS' => '"$(PODS_TARGET_SRCROOT)/ios/EngineABI"',
    'ENABLE_USER_SCRIPT_SANDBOXING' => 'NO'
  }
  if ENV['PDFVIEW_BUILD_FROM_SOURCE'] == '1'
    s.libraries = 'flutter_pdfview_engine'
    s.resource_bundles = { 'RNPdfViewPrivacy' => 'ios/PrivacyInfo.xcprivacy' }
    s.script_phase = {
      :name => 'Build PDF engine',
      :script => 'bash "$PODS_TARGET_SRCROOT/ios/build-engine.sh"',
      :execution_position => :before_compile,
      :always_out_of_date => '1',
      :output_files => ['$(BUILT_PRODUCTS_DIR)/libflutter_pdfview_engine.a']
    }
  else
    script = File.join(__dir__, 'ios/framework.cjs')
    raise 'Failed to prepare FpvEngine' unless system('node', script)
    s.vendored_frameworks = 'ios/Engine/FpvEngine.xcframework'
  end
  install_modules_dependencies(s)
end
