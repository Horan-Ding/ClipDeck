#ifndef XT_PINYIN_BRIDGE_H
#define XT_PINYIN_BRIDGE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// All entry points are called on the keyboard's main actor. No network or
// document-context access is performed by this decoder adapter.
bool xt_pinyin_open(const char *system_dictionary, const char *user_dictionary);
void xt_pinyin_close(void);
void xt_pinyin_reset(void);
size_t xt_pinyin_search(const char *spelling, size_t length);
size_t xt_pinyin_candidate_count(void);
size_t xt_pinyin_candidate(size_t index, uint16_t *buffer, size_t capacity);
size_t xt_pinyin_choose(size_t index);
size_t xt_pinyin_fixed_length(void);
size_t xt_pinyin_consumed_spelling(void);
void xt_pinyin_flush(void);

// Predictions are continuation text, not the supplied history. They are copied
// into fixed-width, NUL-terminated rows owned by the caller. These calls refuse
// to run while a spelling search is active and never reset a spelling search.
size_t xt_pinyin_prediction_width(void);
size_t xt_pinyin_predict(const uint16_t *history, size_t history_length,
                        uint16_t *buffer, size_t buffer_capacity,
                        size_t max_results);

#ifdef __cplusplus
}
#endif

#endif
