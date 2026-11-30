#include "espeak_ffi.h"

#include <stdlib.h>
#include <string.h>

#if HAVE_ESPEAK
#include <espeak-ng/speak_lib.h>

// espeak's phoneme-mode flags. The low byte selects the alphabet: 0x02 is
// IPA. The high byte is the separator between phonemes; 0 leaves them
// joined, which is what the Kokoro tokenizer expects.
#define PHONEME_MODE_IPA 0x02

FFI_PLUGIN_EXPORT int32_t grimmic_espeak_init(const char *data_dir) {
  // AUDIO_OUTPUT_SYNCHRONOUS: never open an audio device. This library is
  // only ever asked what a sentence sounds like, never to say it.
  int rate = espeak_Initialize(AUDIO_OUTPUT_SYNCHRONOUS, 0, data_dir, 0);
  return (int32_t)rate;
}

FFI_PLUGIN_EXPORT int32_t grimmic_espeak_set_voice(const char *name) {
  return (int32_t)espeak_SetVoiceByName(name);
}

FFI_PLUGIN_EXPORT int32_t grimmic_espeak_phonemize(const char *text,
                                                   char *out,
                                                   int32_t out_len) {
  if (text == NULL || out == NULL || out_len <= 1) return -1;
  out[0] = '\0';

  const void *ptr = (const void *)text;
  int32_t written = 0;

  // espeak returns one clause at a time and advances `ptr`, so it has to be
  // called until the pointer comes back null.
  while (ptr != NULL) {
    const char *chunk =
        espeak_TextToPhonemes(&ptr, espeakCHARS_UTF8, PHONEME_MODE_IPA);
    if (chunk == NULL) break;
    int32_t len = (int32_t)strlen(chunk);
    if (len == 0) continue;
    // a space between clauses, as the phonemizer does
    if (written > 0 && written + 1 < out_len) {
      out[written++] = ' ';
    }
    if (written + len >= out_len) {
      len = out_len - written - 1;
      if (len <= 0) break;
    }
    memcpy(out + written, chunk, (size_t)len);
    written += len;
  }
  out[written] = '\0';
  return written;
}

FFI_PLUGIN_EXPORT int32_t grimmic_espeak_available(void) { return 1; }

#else  // built without espeak

FFI_PLUGIN_EXPORT int32_t grimmic_espeak_init(const char *data_dir) {
  (void)data_dir;
  return -1;
}
FFI_PLUGIN_EXPORT int32_t grimmic_espeak_set_voice(const char *name) {
  (void)name;
  return -1;
}
FFI_PLUGIN_EXPORT int32_t grimmic_espeak_phonemize(const char *text,
                                                   char *out,
                                                   int32_t out_len) {
  (void)text;
  if (out != NULL && out_len > 0) out[0] = '\0';
  return -1;
}
FFI_PLUGIN_EXPORT int32_t grimmic_espeak_available(void) { return 0; }

#endif
