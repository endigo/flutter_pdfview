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
  s.libraries = 'flutter_pdfview_engine'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'SWIFT_INCLUDE_PATHS' => '"$(PODS_TARGET_SRCROOT)/ios/EngineABI"',
    'ENABLE_USER_SCRIPT_SANDBOXING' => 'NO'
  }
  s.script_phase = {
    :name => 'Build PDF engine',
    :script => 'bash "$PODS_TARGET_SRCROOT/ios/build-engine.sh"',
    :execution_position => :before_compile,
    :always_out_of_date => '1',
    :output_files => ['$(BUILT_PRODUCTS_DIR)/libflutter_pdfview_engine.a']
  }
  install_modules_dependencies(s)
end
