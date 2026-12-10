#include "include/hairy_whisper.h"

#include <cctype>
#include <cstdlib>
#include <cstring>
#include <string>

#include "whisper.h"

struct hw_model {
  whisper_context* ctx;
};

static void silent_log(enum ggml_log_level, const char*, void*) {}

static const int kMaxThreads = 16;

const char* hw_version(void) { return whisper_version(); }

hw_model* hw_model_load(const char* path) {
  if (path == nullptr) return nullptr;
  whisper_log_set(silent_log, nullptr);
  whisper_context_params cparams = whisper_context_default_params();
  cparams.use_gpu = false;
  whisper_context* ctx = whisper_init_from_file_with_params(path, cparams);
  if (ctx == nullptr) return nullptr;
  hw_model* model = static_cast<hw_model*>(std::malloc(sizeof(hw_model)));
  if (model == nullptr) {
    whisper_free(ctx);
    return nullptr;
  }
  model->ctx = ctx;
  return model;
}

void hw_model_free(hw_model* model) {
  if (model == nullptr) return;
  whisper_free(model->ctx);
  std::free(model);
}

namespace {
struct RunState {
  volatile int32_t* cancel;
  volatile int32_t* progress;
};

bool abort_cb(void* user) {
  const RunState* state = static_cast<const RunState*>(user);
  return state->cancel != nullptr && *state->cancel != 0;
}

void progress_cb(whisper_context*, whisper_state*, int progress, void* user) {
  const RunState* state = static_cast<const RunState*>(user);
  if (state->progress != nullptr) *state->progress = progress;
}

std::string trim(const std::string& s) {
  size_t a = 0;
  size_t b = s.size();
  while (a < b && std::isspace(static_cast<unsigned char>(s[a]))) a++;
  while (b > a && std::isspace(static_cast<unsigned char>(s[b - 1]))) b--;
  return s.substr(a, b - a);
}
}  // namespace

int hw_transcribe(hw_model* model, const float* pcm, size_t n_samples,
                  const char* language, int n_threads, int audio_ctx,
                  volatile int32_t* cancel, volatile int32_t* progress,
                  char** text, char* detected_language) {
  if (model == nullptr || pcm == nullptr || text == nullptr ||
      n_samples == 0 || n_samples > 0x7fffffff) {
    return HW_ERR_ARGS;
  }
  if (n_threads < 1) n_threads = 1;
  if (n_threads > kMaxThreads) n_threads = kMaxThreads;

  RunState state = {cancel, progress};
  whisper_full_params params =
      whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
  params.n_threads = n_threads;
  params.audio_ctx = audio_ctx > 0 && audio_ctx < 1500 ? audio_ctx : 0;
  params.print_progress = false;
  params.print_realtime = false;
  params.print_special = false;
  params.print_timestamps = false;
  params.translate = false;
  params.suppress_nst = true;
  params.no_context = true;
  params.language = (language == nullptr || language[0] == '\0') ? "auto"
                                                                 : language;
  params.detect_language = false;
  params.abort_callback = abort_cb;
  params.abort_callback_user_data = &state;
  params.progress_callback = progress_cb;
  params.progress_callback_user_data = &state;

  if (progress != nullptr) *progress = 0;
  const int rc = whisper_full(model->ctx, params, pcm,
                              static_cast<int>(n_samples));
  if (cancel != nullptr && *cancel != 0) return HW_ERR_CANCELLED;
  if (rc != 0) return HW_ERR_INFERENCE;

  std::string result;
  const int n = whisper_full_n_segments(model->ctx);
  for (int i = 0; i < n; i++) {
    const char* seg = whisper_full_get_segment_text(model->ctx, i);
    if (seg == nullptr) continue;
    const std::string part = trim(seg);
    if (part.empty()) continue;
    if (!result.empty()) result += ' ';
    result += part;
  }

  if (detected_language != nullptr) {
    detected_language[0] = '\0';
    const char* lang = whisper_lang_str(whisper_full_lang_id(model->ctx));
    if (lang != nullptr) {
      std::strncpy(detected_language, lang, 7);
      detected_language[7] = '\0';
    }
  }

  char* out = static_cast<char*>(std::malloc(result.size() + 1));
  if (out == nullptr) return HW_ERR_MEMORY;
  std::memcpy(out, result.c_str(), result.size() + 1);
  *text = out;
  if (progress != nullptr) *progress = 100;
  return HW_OK;
}

void hw_free(void* ptr) { std::free(ptr); }
