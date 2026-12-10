// swift-tools-version: 5.9
import PackageDescription

let headerPaths = [
    ".",
    "opus_cfg",
    "third_party/whisper.cpp/include",
    "third_party/whisper.cpp/ggml/include",
    "third_party/whisper.cpp/ggml/src",
    "third_party/whisper.cpp/ggml/src/ggml-cpu",
    "third_party/whisper.cpp/src",
    "third_party/opus/include",
    "third_party/opus/celt",
    "third_party/opus/silk",
    "third_party/opus/silk/float",
    "third_party/opus/src",
]

let defines: [(String, String)] = [
    ("GGML_USE_CPU", "1"),
    ("GGML_USE_ACCELERATE", "1"),
    ("ACCELERATE_NEW_LAPACK", "1"),
    ("ACCELERATE_LAPACK_ILP64", "1"),
    ("WHISPER_VERSION", "\"1.9.6\""),
    ("HAVE_CONFIG_H", "1"),
]

let package = Package(
    name: "hairy_whisper",
    platforms: [
        .iOS("15.6"),
        .macOS("10.15"),
    ],
    products: [
        .library(name: "hairy-whisper", type: .dynamic, targets: ["hairy_whisper"]),
    ],
    targets: [
        .target(
            name: "hairy_whisper",
            exclude: [
                "third_party/whisper.cpp/LICENSE",
                "third_party/opus/COPYING",
                "hw_decode_android.cpp",
                "third_party/whisper.cpp/ggml/src/ggml-cpu/arch",
            ],
            publicHeadersPath: "include",
            cSettings: headerPaths.map { .headerSearchPath($0) }
                + defines.map { .define($0.0, to: $0.1) }
                + [.unsafeFlags(["-O3"])],
            cxxSettings: headerPaths.map { .headerSearchPath($0) }
                + defines.map { .define($0.0, to: $0.1) }
                + [.unsafeFlags(["-O3"])],
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("CoreFoundation"),
                .linkedLibrary("c++"),
            ]
        ),
    ],
    cxxLanguageStandard: .cxx20
)
