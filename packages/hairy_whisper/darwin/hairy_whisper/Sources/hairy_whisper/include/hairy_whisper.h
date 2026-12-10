#ifndef HAIRY_WHISPER_H
#define HAIRY_WHISPER_H

#include <stddef.h>
#include <stdint.h>

#if defined(_WIN32)
#define HW_API __declspec(dllexport)
#else
#define HW_API __attribute__((visibility("default"))) __attribute__((used))
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct hw_model hw_model;

#define HW_OK 0
#define HW_ERR_ARGS -1
#define HW_ERR_MODEL -2
#define HW_ERR_DECODE -3
#define HW_ERR_UNSUPPORTED -4
#define HW_ERR_CANCELLED -5
#define HW_ERR_INFERENCE -6
#define HW_ERR_MEMORY -7

HW_API const char* hw_version(void);

HW_API hw_model* hw_model_load(const char* path);
HW_API void hw_model_free(hw_model* model);

/*
 * Decodes an Ogg Opus stream to 16 kHz mono float PCM in [-1, 1].
 * On success *out is malloc'ed and must be released with hw_free.
 */
HW_API int hw_decode_ogg_opus(const uint8_t* data, size_t len, float** out,
                              size_t* out_samples);

/*
 * Decodes any container the operating system can read (AAC/M4A, MP3, WAV, ...)
 * to 16 kHz mono float PCM. Returns HW_ERR_UNSUPPORTED where the platform
 * has no such decoder.
 */
HW_API int hw_decode_platform(const char* path, float** out,
                              size_t* out_samples);

/*
 * language: NULL, "" or "auto" for detection, else an ISO 639-1 code.
 * audio_ctx: encoder positions to use (50 per second of audio, at most 1500);
 * 0 keeps the model default of 30 seconds, which is slow for short clips.
 * cancel: optional; transcription aborts soon after *cancel becomes non-zero.
 * progress: optional; receives 0..100.
 * On success *text is malloc'ed (UTF-8) and must be released with hw_free;
 * detected_language receives a NUL terminated code (at least 8 bytes).
 */
HW_API int hw_transcribe(hw_model* model, const float* pcm, size_t n_samples,
                         const char* language, int n_threads, int audio_ctx,
                         volatile int32_t* cancel, volatile int32_t* progress,
                         char** text, char* detected_language);

HW_API void hw_free(void* ptr);

#ifdef __cplusplus
}
#endif

#endif
