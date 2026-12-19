Pod::Spec.new do |s|
  s.name             = 'OpenRUM'
  s.version          = '0.1.0'
  s.summary          = 'Native iOS Real User Monitoring (RUM) SDK for OpenRUM.'
  s.description      = <<-DESC
    Lightweight, zero-dependency Swift SDK for monitoring crashes, hangs,
    MetricKit diagnostics, URLSession API calls, Mobile Vitals, logs, and
    custom business events with self-hosted OpenRUM.
  DESC
  s.homepage         = 'https://openrum.dev/docs/sdk/ios/'
  s.license          = { :type => 'Apache-2.0', :file => 'LICENSE' }
  s.author           = { 'OpenRUM' => 'hello@openrum.dev' }
  s.source           = { :git => 'https://github.com/open-rum/openrum-ios.git', :tag => s.version.to_s }

  s.ios.deployment_target = '15.0'
  s.swift_version         = '5.9'

  s.source_files = [
    'Sources/OpenRUMCore/**/*.swift',
    'Sources/OpenRUM/**/*.swift',
    'Sources/OpenRUMSwiftUI/**/*.swift'
  ]
  s.resource_bundles = {
    'OpenRUMPrivacy' => ['Sources/OpenRUM/Resources/PrivacyInfo.xcprivacy']
  }
  s.libraries = 'z'
  s.frameworks = 'Foundation', 'UIKit', 'SwiftUI', 'Network', 'MetricKit', 'QuartzCore'
end
