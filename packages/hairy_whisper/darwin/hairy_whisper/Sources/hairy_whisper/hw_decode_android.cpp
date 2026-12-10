#ifdef __ANDROID__

#include <fcntl.h>
#include <media/NdkMediaCodec.h>
#include <media/NdkMediaExtractor.h>
#include <media/NdkMediaFormat.h>
#include <unistd.h>

#include <cstdlib>
#include <cstring>
#include <vector>

#include "include/hairy_whisper.h"

namespace {
const int kRate = 16000;
const size_t kMaxSamples = static_cast<size_t>(kRate) * 3600;
const int64_t kTimeoutUs = 10000;

struct Fd {
  int fd;
  ~Fd() {
    if (fd >= 0) close(fd);
  }
};
}  // namespace

int hw_decode_platform(const char* path, float** out, size_t* out_samples) {
  if (path == nullptr || out == nullptr || out_samples == nullptr) {
    return HW_ERR_ARGS;
  }
  Fd file{open(path, O_RDONLY)};
  if (file.fd < 0) return HW_ERR_DECODE;
  const off64_t size = lseek64(file.fd, 0, SEEK_END);
  if (size <= 0) return HW_ERR_DECODE;
  lseek64(file.fd, 0, SEEK_SET);

  AMediaExtractor* extractor = AMediaExtractor_new();
  if (extractor == nullptr) return HW_ERR_DECODE;
  if (AMediaExtractor_setDataSourceFd(extractor, file.fd, 0, size) !=
      AMEDIA_OK) {
    AMediaExtractor_delete(extractor);
    return HW_ERR_DECODE;
  }

  AMediaFormat* format = nullptr;
  const char* mime = nullptr;
  const size_t tracks = AMediaExtractor_getTrackCount(extractor);
  for (size_t i = 0; i < tracks; i++) {
    AMediaFormat* candidate = AMediaExtractor_getTrackFormat(extractor, i);
    const char* m = nullptr;
    if (candidate != nullptr &&
        AMediaFormat_getString(candidate, AMEDIAFORMAT_KEY_MIME, &m) &&
        m != nullptr && std::strncmp(m, "audio/", 6) == 0) {
      AMediaExtractor_selectTrack(extractor, i);
      format = candidate;
      mime = m;
      break;
    }
    if (candidate != nullptr) AMediaFormat_delete(candidate);
  }
  if (format == nullptr) {
    AMediaExtractor_delete(extractor);
    return HW_ERR_DECODE;
  }

  AMediaCodec* codec = AMediaCodec_createDecoderByType(mime);
  if (codec == nullptr ||
      AMediaCodec_configure(codec, format, nullptr, nullptr, 0) != AMEDIA_OK ||
      AMediaCodec_start(codec) != AMEDIA_OK) {
    if (codec != nullptr) AMediaCodec_delete(codec);
    AMediaFormat_delete(format);
    AMediaExtractor_delete(extractor);
    return HW_ERR_UNSUPPORTED;
  }

  int32_t channels = 1;
  int32_t rate = kRate;
  AMediaFormat_getInt32(format, AMEDIAFORMAT_KEY_CHANNEL_COUNT, &channels);
  AMediaFormat_getInt32(format, AMEDIAFORMAT_KEY_SAMPLE_RATE, &rate);

  std::vector<float> mono;
  int rc = HW_OK;
  bool input_done = false;
  bool output_done = false;
  while (!output_done && rc == HW_OK) {
    if (!input_done) {
      const ssize_t idx = AMediaCodec_dequeueInputBuffer(codec, kTimeoutUs);
      if (idx >= 0) {
        size_t cap = 0;
        uint8_t* buf = AMediaCodec_getInputBuffer(codec, idx, &cap);
        const ssize_t n = buf == nullptr
                              ? -1
                              : AMediaExtractor_readSampleData(extractor, buf, cap);
        if (n < 0) {
          AMediaCodec_queueInputBuffer(codec, idx, 0, 0, 0,
                                       AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM);
          input_done = true;
        } else {
          AMediaCodec_queueInputBuffer(
              codec, idx, 0, n, AMediaExtractor_getSampleTime(extractor), 0);
          AMediaExtractor_advance(extractor);
        }
      }
    }
    AMediaCodecBufferInfo info;
    const ssize_t out_idx = AMediaCodec_dequeueOutputBuffer(codec, &info, kTimeoutUs);
    if (out_idx >= 0) {
      size_t cap = 0;
      const uint8_t* buf = AMediaCodec_getOutputBuffer(codec, out_idx, &cap);
      if (buf != nullptr && info.size > 0 &&
          static_cast<size_t>(info.offset) + info.size <= cap) {
        const int16_t* pcm =
            reinterpret_cast<const int16_t*>(buf + info.offset);
        const size_t frames = info.size / (sizeof(int16_t) * channels);
        if (mono.size() + frames > kMaxSamples * 4) {
          rc = HW_ERR_UNSUPPORTED;
        } else {
          for (size_t f = 0; f < frames; f++) {
            float sum = 0;
            for (int c = 0; c < channels; c++) sum += pcm[f * channels + c];
            mono.push_back(sum / channels / 32768.0f);
          }
        }
      }
      if (info.flags & AMEDIACODEC_BUFFER_FLAG_END_OF_STREAM) output_done = true;
      AMediaCodec_releaseOutputBuffer(codec, out_idx, false);
    } else if (out_idx == AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED) {
      AMediaFormat* of = AMediaCodec_getOutputFormat(codec);
      if (of != nullptr) {
        AMediaFormat_getInt32(of, AMEDIAFORMAT_KEY_CHANNEL_COUNT, &channels);
        AMediaFormat_getInt32(of, AMEDIAFORMAT_KEY_SAMPLE_RATE, &rate);
        AMediaFormat_delete(of);
      }
    }
  }

  AMediaCodec_stop(codec);
  AMediaCodec_delete(codec);
  AMediaFormat_delete(format);
  AMediaExtractor_delete(extractor);
  if (rc != HW_OK) return rc;
  if (mono.empty() || channels < 1 || rate < 8000) return HW_ERR_DECODE;

  const double ratio = static_cast<double>(rate) / kRate;
  const size_t n_out = static_cast<size_t>(mono.size() / ratio);
  if (n_out == 0 || n_out > kMaxSamples) return HW_ERR_UNSUPPORTED;
  float* data = static_cast<float*>(std::malloc(n_out * sizeof(float)));
  if (data == nullptr) return HW_ERR_MEMORY;
  for (size_t i = 0; i < n_out; i++) {
    const double a = i * ratio;
    const double b = (i + 1) * ratio;
    size_t from = static_cast<size_t>(a);
    size_t to = static_cast<size_t>(b);
    if (to <= from) to = from + 1;
    if (to > mono.size()) to = mono.size();
    if (from >= to) from = to - 1;
    float sum = 0;
    for (size_t j = from; j < to; j++) sum += mono[j];
    data[i] = sum / static_cast<float>(to - from);
  }
  *out = data;
  *out_samples = n_out;
  return HW_OK;
}

#endif
