#if defined(__aarch64__) || defined(__arm__) || defined(_M_ARM64) || defined(_M_ARM)
#include "third_party/whisper.cpp/ggml/src/ggml-cpu/arch/arm/cpu-feats.cpp"
#elif defined(__x86_64__) || defined(__i386__) || defined(_M_X64) || defined(_M_IX86)
#include "third_party/whisper.cpp/ggml/src/ggml-cpu/arch/x86/cpu-feats.cpp"
#endif
