#include "include/hairy_whisper.h"

#if !defined(__APPLE__) && !defined(__ANDROID__)
int hw_decode_platform(const char* path, float** out, size_t* out_samples) {
  (void)path;
  (void)out;
  (void)out_samples;
  return HW_ERR_UNSUPPORTED;
}
#endif
