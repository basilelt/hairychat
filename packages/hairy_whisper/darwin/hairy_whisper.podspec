Pod::Spec.new do |s|
  s.name             = 'hairy_whisper'
  s.version          = '1.0.0'
  s.summary          = 'On-device speech recognition for HairyChat.'
  s.description      = 'whisper.cpp and libopus bound through dart:ffi.'
  s.homepage         = 'https://github.com/basilelt/hairychat'
  s.license          = { :type => 'AGPL-3.0-or-later' }
  s.author           = { 'HairyChat' => 'https://github.com/basilelt/hairychat' }
  s.source           = { :path => '.' }

  root = 'hairy_whisper/Sources/hairy_whisper'
  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'
  s.source_files = "#{root}/**/*.{c,cpp,h,hpp,m}"
  s.exclude_files = ["#{root}/hw_decode_android.cpp", "#{root}/third_party/whisper.cpp/ggml/src/ggml-cpu/arch/**/*"]
  s.public_header_files = "#{root}/include/hairy_whisper.h"
  s.ios.deployment_target = '15.6'
  s.osx.deployment_target = '10.15'
  s.library = 'c++'
  s.frameworks = 'Accelerate', 'AudioToolbox', 'CoreFoundation'

  hdr = %w[. opus_cfg third_party/whisper.cpp/include third_party/whisper.cpp/ggml/include
           third_party/whisper.cpp/ggml/src third_party/whisper.cpp/ggml/src/ggml-cpu
           third_party/whisper.cpp/src third_party/opus/include third_party/opus/celt
           third_party/opus/silk third_party/opus/silk/float third_party/opus/src]
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'CLANG_CXX_LANGUAGE_STANDARD' => 'c++20',
    'HEADER_SEARCH_PATHS' => hdr.map { |h| "\"$(PODS_TARGET_SRCROOT)/#{root}/#{h}\"" }.join(' '),
    'GCC_PREPROCESSOR_DEFINITIONS' => '$(inherited) GGML_USE_CPU=1 GGML_USE_ACCELERATE=1 ACCELERATE_NEW_LAPACK=1 ACCELERATE_LAPACK_ILP64=1 WHISPER_VERSION=\"1.9.6\" HAVE_CONFIG_H=1',
    'GCC_OPTIMIZATION_LEVEL' => '3',
  }
  s.swift_version = '5.0'
end
