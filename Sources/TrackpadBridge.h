// Raw input from the built-in trackpad, via Apple's private MultitouchSupport.
#ifndef TRACKPAD_BRIDGE_H
#define TRACKPAD_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Called once per frame, on a framework-owned thread (never the main thread).
//
// activeCount  0: no finger is touching (lift). May repeat.
//              1: contactID, x and y are valid. x runs 0 (left) to 1 (right),
//                 y runs 0 (bottom) to 1 (top).
//             >1: several fingers are touching.
//             -1: the frame failed validation. Cancel any gesture; do not
//                 treat this as a lift.
// contactID, x and y are 0 unless activeCount is 1. IDs are reused after lift.
typedef void (*TEVFrameCallback)(int32_t activeCount, int32_t contactID,
                                 float x, float y, void *context);

// Returns NULL on success, otherwise a static string saying what failed.
// Frames may arrive before this returns. Success does not prove that frames
// will arrive: macOS may withhold them without reporting an error.
const char *TEVStart(TEVFrameCallback callback, void *context);

// Safe to call from any thread, and when already stopped. Once it returns, the
// callback is not running and will not run again, so context may be freed.
//
// It waits for a callback in progress, so the callback must not wait on the
// thread calling TEVStop (use dispatch_async to reach the main thread, not
// dispatch_sync). If called from inside the callback, delivery ends when that
// callback returns, but the device stays open until the next TEVStart or
// TEVStop from another thread.
void TEVStop(void);

// Built-in trackpad clicks. The numbers are Apple's, and undocumented.
static const int32_t TEVTickLight = 4, TEVTickStrong = 6;

// Plays one click while input is running. Does nothing if the trackpad can't.
// Don't call it from the frame callback.
void TEVTick(int32_t click);

#ifdef __cplusplus
}
#endif

#endif
