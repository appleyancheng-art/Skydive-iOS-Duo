#pragma once
#include <stdatomic.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>

// A short phrase added to the microphone's PCM. One thread fills it, then the
// capture callback alone reads it. Nobody waits: a phrase in use is never replaced.
enum { VoiceCapacity = 48000 * 6 };
typedef struct {
    int16_t samples[VoiceCapacity];
    size_t position;
    atomic_size_t length;
} VoiceMix;

static inline bool voiceStart(VoiceMix *voice, const int16_t *samples, size_t count) {
    if (count == 0 || count > VoiceCapacity || atomic_load_explicit(&voice->length,memory_order_acquire)) return false;
    memcpy(voice->samples,samples,count*sizeof(int16_t));
    voice->position = 0;
    atomic_store_explicit(&voice->length,count,memory_order_release);
    return true;
}

static inline void voiceAdd(VoiceMix *voice, int16_t *pcm, size_t count) {
    size_t length = atomic_load_explicit(&voice->length,memory_order_acquire);
    if (!length) return;
    size_t i = 0;
    for (; i < count && voice->position < length; ++i, ++voice->position) {
        int32_t sum = (int32_t)pcm[i] + voice->samples[voice->position];
        pcm[i] = (int16_t)(sum > INT16_MAX ? INT16_MAX : (sum < INT16_MIN ? INT16_MIN : sum));
    }
    if (voice->position == length) atomic_store_explicit(&voice->length,0,memory_order_release);
}
