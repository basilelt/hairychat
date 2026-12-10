cmake_minimum_required(VERSION 3.10)
project(hairy_whisper LANGUAGES C CXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_C_VISIBILITY_PRESET hidden)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)

find_package(Threads REQUIRED)

set(S ${CMAKE_CURRENT_SOURCE_DIR}/../darwin/hairy_whisper/Sources/hairy_whisper)
set(W ${S}/third_party/whisper.cpp)
set(O ${S}/third_party/opus)

set(GGML_SRC
  ${W}/ggml/src/ggml.c
  ${W}/ggml/src/ggml.cpp
  ${W}/ggml/src/ggml-alloc.c
  ${W}/ggml/src/ggml-backend.cpp
  ${W}/ggml/src/ggml-backend-dl.cpp
  ${W}/ggml/src/ggml-backend-meta.cpp
  ${W}/ggml/src/ggml-backend-reg.cpp
  ${W}/ggml/src/ggml-opt.cpp
  ${W}/ggml/src/ggml-quants.c
  ${W}/ggml/src/ggml-threading.cpp
  ${W}/ggml/src/gguf.cpp
  ${W}/ggml/src/ggml-cpu/ggml-cpu.c
  ${W}/ggml/src/ggml-cpu/ggml-cpu.cpp
  ${W}/ggml/src/ggml-cpu/binary-ops.cpp
  ${W}/ggml/src/ggml-cpu/hbm.cpp
  ${W}/ggml/src/ggml-cpu/ops.cpp
  ${W}/ggml/src/ggml-cpu/quants.c
  ${W}/ggml/src/ggml-cpu/repack.cpp
  ${W}/ggml/src/ggml-cpu/traits.cpp
  ${W}/ggml/src/ggml-cpu/unary-ops.cpp
  ${W}/ggml/src/ggml-cpu/vec.cpp
  ${W}/ggml/src/ggml-cpu/amx/amx.cpp
  ${W}/ggml/src/ggml-cpu/amx/mmq.cpp
  ${W}/ggml/src/ggml-cpu/tiled/tiled.cpp
  ${W}/ggml/src/ggml-cpu/tiled/tiled-kernel.cpp
  ${W}/src/whisper.cpp
  ${W}/src/aneforge/whisper-aneforge.cpp
)

if(CMAKE_SYSTEM_PROCESSOR MATCHES "^(arm|aarch64|ARM64)")
  list(APPEND GGML_SRC
    ${W}/ggml/src/ggml-cpu/arch/arm/quants.c
    ${W}/ggml/src/ggml-cpu/arch/arm/repack.cpp
    ${W}/ggml/src/ggml-cpu/arch/arm/cpu-feats.cpp)
elseif(CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|amd64|AMD64|i[3-6]86|x86)")
  list(APPEND GGML_SRC
    ${W}/ggml/src/ggml-cpu/arch/x86/quants.c
    ${W}/ggml/src/ggml-cpu/arch/x86/repack.cpp
    ${W}/ggml/src/ggml-cpu/arch/x86/cpu-feats.cpp)
endif()

option(HAIRY_WHISPER_LLAMAFILE "Use the tinyBLAS matmul kernels" ON)
if(HAIRY_WHISPER_LLAMAFILE AND CMAKE_SYSTEM_PROCESSOR MATCHES "^(aarch64|ARM64|x86_64|amd64|AMD64)")
  list(APPEND GGML_SRC ${W}/ggml/src/ggml-cpu/llamafile/sgemm.cpp)
  set(HW_USE_LLAMAFILE ON)
endif()

file(GLOB OPUS_SRC
  ${O}/celt/*.c ${O}/silk/*.c ${O}/silk/float/*.c
  ${O}/src/opus.c ${O}/src/opus_decoder.c ${O}/src/opus_encoder.c
  ${O}/src/extensions.c ${O}/src/repacketizer.c ${O}/src/analysis.c
  ${O}/src/mlp.c ${O}/src/mlp_data.c)

add_library(hairy_whisper SHARED
  ${S}/hairy_whisper.cpp ${S}/hw_ogg_opus.c ${S}/hw_decode_stub.c
  ${GGML_SRC} ${OPUS_SRC})

if(ANDROID)
  target_sources(hairy_whisper PRIVATE ${S}/hw_decode_android.cpp)
  target_link_libraries(hairy_whisper PRIVATE mediandk log android)
endif()

target_include_directories(hairy_whisper PRIVATE
  ${S}
  ${W}/include ${W}/ggml/include ${W}/ggml/src ${W}/ggml/src/ggml-cpu ${W}/src
  ${S}/opus_cfg
  ${O}/include ${O}/celt ${O}/silk ${O}/silk/float ${O}/src)
target_compile_definitions(hairy_whisper PRIVATE
  GGML_USE_CPU _GNU_SOURCE
  WHISPER_VERSION="1.9.6" HAVE_CONFIG_H)
target_compile_options(hairy_whisper PRIVATE -O3 -ffunction-sections -fdata-sections)

if(HW_USE_LLAMAFILE)
  target_compile_definitions(hairy_whisper PRIVATE GGML_USE_LLAMAFILE=1)
endif()

if(CMAKE_SYSTEM_NAME STREQUAL "Linux" AND NOT ANDROID
   AND CMAKE_SYSTEM_PROCESSOR MATCHES "x86_64|amd64|AMD64")
  target_compile_options(hairy_whisper PRIVATE -mavx2 -mfma -mf16c)
endif()

target_link_libraries(hairy_whisper PRIVATE Threads::Threads)
if(NOT APPLE)
  target_link_options(hairy_whisper PRIVATE -Wl,--gc-sections)
  target_link_libraries(hairy_whisper PRIVATE m)
endif()
if(ANDROID)
  target_link_options(hairy_whisper PRIVATE -Wl,-z,max-page-size=16384)
endif()
