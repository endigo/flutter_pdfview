require 'json'

# Discovery only. Community CLI 21 requires a root podspec, and Codegen reads the platform.
Pod::Spec.new do |s|
  s.name = 'RNPdfView'
  s.version = JSON.parse(File.read(File.join(__dir__, 'package.json')))['version']
  s.platform = :ios, '15.1'
end
