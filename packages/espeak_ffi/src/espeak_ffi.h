// A narrow C surface over espeak-ng, exposing only what turning text into
// phonemes needs. Dart talks to these four functions, not to espeak's own
// API, so the FFI bindings stay small and stable.

#include <stdint.h>

#if _WIN32
#define FFI_PLUGIN_EXPORT __declspec(dllexport)
#else
#define FFI_PLUGIN_EXPORT
#endif

// Start espeak. `data_dir` is the directory CONTAINING espeak-ng-data.
// Returns the sample rate on success, or a negative value on failure.
FFI_PLUGIN_EXPORT int32_t grimmic_espeak_init(const char *data_dir);

// Choose a voice by espeak's own name, e.g. "gmw/en".
// Returns 0 on success, or espeak's error code.
FFI_PLUGIN_EXPORT int32_t grimmic_espeak_set_voice(const char *name);

// Phonemize `text` as IPA with stress marks, into a caller-supplied buffer.
// Returns the number of bytes written, not counting the terminator, or a
// negative value on failure.
FFI_PLUGIN_EXPORT int32_t grimmic_espeak_phonemize(const char *text,
                                                   char *out,
                                                   int32_t out_len);

// True when the library was built with espeak available at all.
FFI_PLUGIN_EXPORT int32_t grimmic_espeak_available(void);
