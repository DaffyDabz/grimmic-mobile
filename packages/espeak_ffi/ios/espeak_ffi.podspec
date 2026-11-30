#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint espeak_ffi.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'espeak_ffi'
  s.version          = '0.0.1'
  s.summary          = 'A new Flutter FFI plugin project.'
  s.description      = <<-DESC
A new Flutter FFI plugin project.
                       DESC
  s.homepage         = 'http://example.com'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Your Company' => 'email@example.com' }

  # This will ensure the source files in Classes/ are included in the native
  # builds of apps using this FFI plugin. Podspec does not support relative
  # paths, so Classes contains a forwarder C file that relatively imports
  # `../src/*` so that the C sources can be shared among all target platforms.
  s.source           = { :path => '.' }
  s.source_files = 'Classes/**/*'
  s.dependency 'Flutter'
  s.platform = :ios, '16.0'

  # Flutter.framework does not contain a i386 slice.
  # CocoaPods compiles the shim in Classes/, but espeak-ng itself is a
  # CMake project that CocoaPods cannot build. Without this the shim went
  # in with HAVE_ESPEAK undefined — every function returning -1 — and the
  # app quietly read in the system voice instead.
  s.script_phase = {
    :name => 'Build espeak-ng',
    :script => 'bash "${PODS_TARGET_SRCROOT}/build_espeak.sh"',
    :execution_position => :before_compile,
    :output_files => ['${PODS_TARGET_SRCROOT}/.espeak-build/${PLATFORM_NAME}/lib/libespeak-ng.a'],
  }

  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386',
    # the shim needs espeak's headers, and needs to know it HAS espeak
    'GCC_PREPROCESSOR_DEFINITIONS' => '$(inherited) HAVE_ESPEAK=1',
    'HEADER_SEARCH_PATHS' =>
      '$(inherited) "${PODS_TARGET_SRCROOT}/../native/espeak-ng/src/include"',
    'LIBRARY_SEARCH_PATHS' =>
      '$(inherited) "${PODS_TARGET_SRCROOT}/.espeak-build/${PLATFORM_NAME}/lib"',
    'OTHER_LDFLAGS' => '$(inherited) -lespeak-ng',
  }
  # PODS_TARGET_SRCROOT exists only inside the POD's own target. Spelling
  # it in the app's config resolved to nothing and the linker reported
  # "Library 'espeak-ng' not found" — so the app is pointed at the same
  # place through PODS_ROOT, which it does have.
  s.user_target_xcconfig = {
    'LIBRARY_SEARCH_PATHS' =>
      '$(inherited) "${PODS_ROOT}/../.symlinks/plugins/espeak_ffi/ios/.espeak-build/${PLATFORM_NAME}/lib"',
    'OTHER_LDFLAGS' => '$(inherited) -lespeak-ng',
  }
  s.swift_version = '5.0'
end
