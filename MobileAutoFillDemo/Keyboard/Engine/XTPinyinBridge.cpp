#include "XTPinyinBridge.h"
#include "pinyinime.h"

#include <algorithm>

namespace {
bool opened = false;
size_t candidate_count = 0;
bool search_active = false;

bool is_bmp_hanzi(uint16_t value) {
    return (value >= 0x3400 && value <= 0x4dbf) ||
           (value >= 0x4e00 && value <= 0x9fff);
}
}

bool xt_pinyin_open(const char *system_dictionary, const char *user_dictionary) {
    xt_pinyin_close();
    if (!system_dictionary || !user_dictionary) return false;
    opened = ime_pinyin::im_open_decoder(system_dictionary, user_dictionary);
    if (opened) ime_pinyin::im_set_max_lens(39, 39);
    else ime_pinyin::im_close_decoder();
    return opened;
}

void xt_pinyin_close(void) {
    if (opened) ime_pinyin::im_close_decoder();
    opened = false;
    candidate_count = 0;
    search_active = false;
}

void xt_pinyin_reset(void) {
    if (opened) ime_pinyin::im_reset_search();
    candidate_count = 0;
    search_active = false;
}

size_t xt_pinyin_search(const char *spelling, size_t length) {
    if (!opened || !spelling || length > 39) return 0;
    search_active = length != 0;
    candidate_count = ime_pinyin::im_search(spelling, length);
    return candidate_count;
}

size_t xt_pinyin_candidate_count(void) { return candidate_count; }

size_t xt_pinyin_candidate(size_t index, uint16_t *buffer, size_t capacity) {
    if (!opened || !buffer || capacity < 2 || index >= candidate_count) return 0;
    buffer[0] = 0;
    auto *value = ime_pinyin::im_get_candidate(index,
        reinterpret_cast<ime_pinyin::char16 *>(buffer), capacity);
    if (!value) return 0;
    size_t length = 0;
    while (length < capacity && buffer[length] != 0) ++length;
    return length < capacity ? length : 0;
}

size_t xt_pinyin_choose(size_t index) {
    if (!opened || index >= candidate_count) return 0;
    candidate_count = ime_pinyin::im_choose(index);
    return candidate_count;
}

size_t xt_pinyin_fixed_length(void) {
    return opened ? ime_pinyin::im_get_fixed_len() : 0;
}

size_t xt_pinyin_consumed_spelling(void) {
    if (!opened) return 0;
    const ime_pinyin::uint16 *starts = nullptr;
    const size_t syllables = ime_pinyin::im_get_spl_start_pos(starts);
    const size_t fixed = ime_pinyin::im_get_fixed_len();
    return starts && fixed <= syllables ? starts[fixed] : 0;
}

void xt_pinyin_flush(void) {
    if (opened) ime_pinyin::im_flush_cache();
}

size_t xt_pinyin_prediction_width(void) {
    return ime_pinyin::kMaxPredictSize + 1;
}

size_t xt_pinyin_predict(const uint16_t *history, size_t history_length,
                        uint16_t *buffer, size_t buffer_capacity,
                        size_t max_results) {
    const size_t width = xt_pinyin_prediction_width();
    if (!opened || search_active || !history || !buffer ||
        history_length == 0 || history_length > ime_pinyin::kMaxPredictSize ||
        buffer_capacity < width || max_results == 0) return 0;

    ime_pinyin::char16 terminated_history[ime_pinyin::kMaxPredictSize + 1] = {};
    for (size_t i = 0; i < history_length; ++i) {
        if (!is_bmp_hanzi(history[i])) return 0;
        terminated_history[i] = history[i];
    }

    // The upstream API returns a decoder-owned 500-row array. Its long-history
    // truncation variable is unused, so this adapter passes at most seven Hanzi
    // instead of relying on that path. No internal pointer escapes this call.
    ime_pinyin::char16 (*predicted)[ime_pinyin::kMaxPredictSize + 1] = nullptr;
    const size_t count = ime_pinyin::im_get_predicts(terminated_history, predicted);
    if (!predicted || count > 500) return 0;
    const size_t capacity = std::min(std::min(max_results, size_t(32)),
                                     buffer_capacity / width);
    size_t copied = 0;
    for (size_t i = 0; i < count && copied < capacity; ++i) {
        size_t length = 0;
        bool valid = true;
        while (length < width && predicted[i][length] != 0) {
            if (!is_bmp_hanzi(predicted[i][length])) valid = false;
            ++length;
        }
        if (!valid || length == 0 || length == width) continue;
        uint16_t *row = buffer + copied * width;
        std::fill(row, row + width, uint16_t(0));
        for (size_t j = 0; j < length; ++j) row[j] = predicted[i][j];
        ++copied;
    }
    return copied;
}
