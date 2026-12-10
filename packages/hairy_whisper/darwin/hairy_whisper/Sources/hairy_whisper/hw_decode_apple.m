#ifdef __APPLE__

#import <AudioToolbox/AudioToolbox.h>
#import <CoreFoundation/CoreFoundation.h>
#include <stdlib.h>
#include <string.h>

#include "include/hairy_whisper.h"

#define HW_RATE 16000
#define HW_MAX_SAMPLES ((size_t)HW_RATE * 3600)
#define HW_CHUNK 16000

int hw_decode_platform(const char* path, float** out, size_t* out_samples) {
  if (path == NULL || out == NULL || out_samples == NULL) return HW_ERR_ARGS;
  CFURLRef url = CFURLCreateFromFileSystemRepresentation(
      NULL, (const UInt8*)path, (CFIndex)strlen(path), false);
  if (url == NULL) return HW_ERR_DECODE;
  ExtAudioFileRef file = NULL;
  OSStatus status = ExtAudioFileOpenURL(url, &file);
  CFRelease(url);
  if (status != noErr || file == NULL) return HW_ERR_DECODE;

  AudioStreamBasicDescription fmt;
  memset(&fmt, 0, sizeof(fmt));
  fmt.mSampleRate = HW_RATE;
  fmt.mFormatID = kAudioFormatLinearPCM;
  fmt.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
  fmt.mBitsPerChannel = 32;
  fmt.mChannelsPerFrame = 1;
  fmt.mFramesPerPacket = 1;
  fmt.mBytesPerFrame = 4;
  fmt.mBytesPerPacket = 4;
  status = ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat,
                                   sizeof(fmt), &fmt);
  if (status != noErr) {
    ExtAudioFileDispose(file);
    return HW_ERR_DECODE;
  }

  float* data = NULL;
  size_t len = 0;
  size_t cap = 0;
  int rc = HW_OK;
  for (;;) {
    if (len + HW_CHUNK > cap) {
      size_t ncap = cap ? cap * 2 : (size_t)HW_RATE * 30;
      float* p = (float*)realloc(data, ncap * sizeof(float));
      if (p == NULL) {
        rc = HW_ERR_MEMORY;
        break;
      }
      data = p;
      cap = ncap;
    }
    AudioBufferList list;
    list.mNumberBuffers = 1;
    list.mBuffers[0].mNumberChannels = 1;
    list.mBuffers[0].mDataByteSize = HW_CHUNK * sizeof(float);
    list.mBuffers[0].mData = data + len;
    UInt32 frames = HW_CHUNK;
    status = ExtAudioFileRead(file, &frames, &list);
    if (status != noErr) {
      rc = HW_ERR_DECODE;
      break;
    }
    if (frames == 0) break;
    len += frames;
    if (len > HW_MAX_SAMPLES) {
      rc = HW_ERR_UNSUPPORTED;
      break;
    }
  }
  ExtAudioFileDispose(file);
  if (rc == HW_OK && len == 0) rc = HW_ERR_DECODE;
  if (rc != HW_OK) {
    free(data);
    return rc;
  }
  *out = data;
  *out_samples = len;
  return HW_OK;
}

#endif
