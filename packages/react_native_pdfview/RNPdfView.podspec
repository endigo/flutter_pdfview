# Discovery only. Community CLI 21 requires a root podspec, and Codegen reads the platform.
Pod::Spec.new do |s|
  s.name = 'RNPdfView'
  s.version = '0.0.1'
  s.platform = :ios, '15.1'
end
