#include <math.h>
#include <stdlib.h>
#include <string.h>

#include "include/hairy_whisper.h"
#include "opus.h"

#define HW_RATE 16000
#define HW_MAX_FRAME 1920
#define HW_MAX_SAMPLES ((size_t)HW_RATE * 3600)

typedef struct {
  float* data;
  size_t len;
  size_t cap;
} FloatBuf;

typedef struct {
  uint8_t* data;
  size_t len;
  size_t cap;
} ByteBuf;

static int float_buf_append(FloatBuf* b, const float* src, size_t n) {
  if (b->len + n > HW_MAX_SAMPLES) return HW_ERR_UNSUPPORTED;
  if (b->len + n > b->cap) {
    size_t cap = b->cap ? b->cap : (size_t)HW_RATE * 30;
    while (cap < b->len + n) cap *= 2;
    float* p = (float*)realloc(b->data, cap * sizeof(float));
    if (p == NULL) return HW_ERR_MEMORY;
    b->data = p;
    b->cap = cap;
  }
  memcpy(b->data + b->len, src, n * sizeof(float));
  b->len += n;
  return HW_OK;
}

static int byte_buf_append(ByteBuf* b, const uint8_t* src, size_t n) {
  if (b->len + n > b->cap) {
    size_t cap = b->cap ? b->cap : 4096;
    while (cap < b->len + n) cap *= 2;
    uint8_t* p = (uint8_t*)realloc(b->data, cap);
    if (p == NULL) return HW_ERR_MEMORY;
    b->data = p;
    b->cap = cap;
  }
  memcpy(b->data + b->len, src, n);
  b->len += n;
  return HW_OK;
}

typedef struct {
  OpusDecoder* dec;
  FloatBuf pcm;
  size_t skip;
  float gain;
  int packet_index;
  int status;
} Decoder;

static int handle_packet(Decoder* d, const uint8_t* pkt, size_t len) {
  if (d->packet_index == 0) {
    d->packet_index++;
    if (len < 19 || memcmp(pkt, "OpusHead", 8) != 0) return HW_ERR_DECODE;
    if (pkt[8] != 1) return HW_ERR_UNSUPPORTED;
    if (pkt[9] < 1 || pkt[9] > 2 || pkt[18] != 0) return HW_ERR_UNSUPPORTED;
    const unsigned pre_skip = pkt[10] | (pkt[11] << 8);
    const int gain_q8 = (int16_t)(pkt[16] | (pkt[17] << 8));
    d->skip = pre_skip / 3;
    d->gain = gain_q8 == 0 ? 1.0f : powf(10.0f, gain_q8 / (20.0f * 256.0f));
    int err = 0;
    d->dec = opus_decoder_create(HW_RATE, 1, &err);
    return d->dec == NULL || err != OPUS_OK ? HW_ERR_DECODE : HW_OK;
  }
  if (d->packet_index == 1) {
    d->packet_index++;
    return len >= 8 && memcmp(pkt, "OpusTags", 8) == 0 ? HW_OK : HW_ERR_DECODE;
  }
  float frame[HW_MAX_FRAME];
  const int n = opus_decode_float(d->dec, pkt, (opus_int32)len, frame,
                                  HW_MAX_FRAME, 0);
  if (n < 0) return HW_ERR_DECODE;
  size_t start = 0;
  if (d->skip > 0) {
    start = d->skip < (size_t)n ? d->skip : (size_t)n;
    d->skip -= start;
  }
  if (d->gain != 1.0f) {
    for (int i = 0; i < n; i++) frame[i] *= d->gain;
  }
  return float_buf_append(&d->pcm, frame + start, (size_t)n - start);
}

int hw_decode_ogg_opus(const uint8_t* data, size_t len, float** out,
                       size_t* out_samples) {
  if (data == NULL || out == NULL || out_samples == NULL) return HW_ERR_ARGS;
  Decoder d;
  memset(&d, 0, sizeof(d));
  ByteBuf packet = {0};
  uint32_t serial = 0;
  int have_serial = 0;
  int rc = HW_OK;
  size_t pos = 0;

  while (rc == HW_OK && pos + 27 <= len) {
    if (memcmp(data + pos, "OggS", 4) != 0) {
      rc = HW_ERR_DECODE;
      break;
    }
    const uint8_t type = data[pos + 5];
    const uint32_t page_serial = data[pos + 14] | (data[pos + 15] << 8) |
                                 (data[pos + 16] << 16) |
                                 ((uint32_t)data[pos + 17] << 24);
    const size_t nseg = data[pos + 26];
    if (pos + 27 + nseg > len) {
      rc = HW_ERR_DECODE;
      break;
    }
    const uint8_t* table = data + pos + 27;
    size_t body = 0;
    for (size_t i = 0; i < nseg; i++) body += table[i];
    const size_t body_start = pos + 27 + nseg;
    if (body_start + body > len) {
      rc = HW_ERR_DECODE;
      break;
    }
    pos = body_start + body;

    if (!have_serial) {
      if (!(type & 0x02)) continue;
      serial = page_serial;
      have_serial = 1;
    } else if (page_serial != serial) {
      continue;
    }

    size_t off = body_start;
    for (size_t i = 0; i < nseg && rc == HW_OK; i++) {
      rc = byte_buf_append(&packet, data + off, table[i]);
      off += table[i];
      if (rc == HW_OK && table[i] < 255) {
        rc = handle_packet(&d, packet.data ? packet.data : (const uint8_t*)"",
                           packet.len);
        packet.len = 0;
      }
    }
    if (type & 0x04) break;
  }

  free(packet.data);
  if (d.dec != NULL) opus_decoder_destroy(d.dec);
  if (rc == HW_OK && (d.packet_index < 2 || d.pcm.len == 0)) rc = HW_ERR_DECODE;
  if (rc != HW_OK) {
    free(d.pcm.data);
    return rc;
  }
  *out = d.pcm.data;
  *out_samples = d.pcm.len;
  return HW_OK;
}
