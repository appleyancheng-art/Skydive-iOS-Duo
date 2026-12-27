#import "SkydiveAudio.h"
#include <stdbool.h>
#include <stdint.h>

// Fixed app choices only, served by the current paired screenshot loop.
uint64_t skydive_launch_begin(uint32_t target);
int32_t skydive_launch_poll(uint64_t request, bool clear);
bool skydive_launch_available(void);
int32_t skydive_launch_ms(uint64_t request, bool service);

#include <stddef.h>
// One bounded UTF-8 write. Poll reports status only, never clipboard contents.
uint64_t skydive_text_stage(const uint8_t *bytes, size_t length);
int32_t skydive_text_poll(uint64_t request, bool clear);
bool skydive_text_available(void);
