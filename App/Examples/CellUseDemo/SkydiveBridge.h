#import "SkydiveAudio.h"
#include <stdbool.h>
#include <stdint.h>

// Fixed app choices only, served by the current paired screenshot loop.
uint64_t skydive_launch_begin(uint32_t target);
int32_t skydive_launch_poll(uint64_t request, bool clear);
bool skydive_launch_available(void);
int32_t skydive_launch_ms(uint64_t request, bool service);

// Drive the CarPlay display instead of the phone's. Status is one while CarPlay
// images arrive, zero while waiting and negative when it isn't connected.
void skydive_carplay_select(bool on);
int32_t skydive_carplay_status(void);

// Pauses screenshots while the VPN changes networks, so that the phone connection
// survives the moment without an address. Always release it again.
void skydive_capture_hold(bool on);

// Degrees the latest phone image is turned: 0, 90 or 270. Negative means a wide
// image whose direction is unknown. Touches always use the image's own axes.
int32_t skydive_screen_turn(void);

// Call with true for every frame of a screen recording. Screenshots pause while
// frames keep coming, and return after a second without one, or at once with false.
void skydive_screen_recorded(bool on);

// Puts text on the phone's clipboard, then returns the original after Command-V.
// Poll gives zero while pending, one when ready to paste, two once restored and
// a negative number on failure.
uint64_t skydive_paste_begin(const uint8_t *bytes, uintptr_t count);
int32_t skydive_paste_poll(uint64_t request);
void skydive_paste_finish(uint64_t request, bool sent);
bool skydive_paste_available(void);

// Several fingers on the phone's screen, as rows of contacts 16 ms apart. x and
// y span the screen. Poll gives zero while running, one when finished and a
// negative number if it was refused or stopped. Every finger is always lifted.
typedef struct { uint16_t x, y, down; } SkydiveContact;
uint64_t skydive_touches_begin(const SkydiveContact *contacts, uintptr_t fingers, uintptr_t steps);
int32_t skydive_touches_poll(uint64_t request);
void skydive_touches_cancel(uint64_t request);
bool skydive_touches_available(void);
