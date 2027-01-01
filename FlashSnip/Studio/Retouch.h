#ifndef PINLOOM_RETOUCH_H
#define PINLOOM_RETOUCH_H
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// Reconstruct the masked samples of a premultiplied RGBA8 crop in place.
// Pixel rows and single-channel mask rows are tightly packed.
int32_t pinloomRepair(uint8_t *rgba,const uint8_t *mask,int32_t width,int32_t height);
#ifdef __cplusplus
}
#endif

#endif
