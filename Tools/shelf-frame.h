// Private optional libmpv render parameter. Borrowed buffers are valid only
// during the callback. Never expose mpv internal structs across the dylib ABI.
#pragma once
#include <stdbool.h>
#include <stdint.h>
#define SHELF_FRAME_V1 0x534801
struct shelf_frame {
    void *owner;
    int width, height;
    bool (*display)(void *, void *pixel, int x, int y, int width, int height);
    bool (*begin_overlay)(void *, int64_t revision);
    void (*bitmap)(void *, const void *bgra, int stride, int w, int h,
                   int left, int top, int dw, int dh);
    bool presented;
};
