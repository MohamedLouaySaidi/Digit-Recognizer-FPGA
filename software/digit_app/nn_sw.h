#ifndef NN_SW_H
#define NN_SW_H

#include <stdint.h>

#ifndef USE_W4_MODEL
#define USE_W4_MODEL 0
#endif

uint8_t nn_sw_infer(const uint32_t img_words[25], int32_t scores[10]);

float nn_sw_softmax_scale(void);

#endif /* NN_SW_H */
