#include "nn_sw.h"

#if USE_W4_MODEL
#include "nn_model_w4.h"
#else
#include "nn_model_w8.h"
#endif

uint8_t nn_sw_infer(const uint32_t img_words[25], int32_t scores[10]) {
    uint8_t h[16];
    uint32_t j;
    uint32_t w;
    uint32_t b;
    uint32_t k;
    int32_t acc;
    int32_t shifted;
    int32_t best_score;
    uint8_t best_class;

    /* Layer 1: conditional addition on 1-bit binary pixels + ReLU + right shift + uint8 clamp */
    for (j = 0u; j < 16u; j++) {
        acc = (int32_t)NN_B1[j];
        for (w = 0u; w < 25u; w++) {
            uint32_t bits = img_words[w];
            uint32_t limit = (w == 24u) ? 16u : 32u;
            uint32_t base_idx = w * 32u;
            for (b = 0u; b < limit; b++) {
                if ((bits & 1u) != 0u) {
                    acc += (int32_t)NN_W1[j][base_idx + b];
                }
                bits >>= 1;
            }
        }
        if (acc <= 0) {
            h[j] = 0u;
        } else {
            shifted = acc >> NN_S1_SHIFT;
            h[j] = (shifted > 255) ? 255u : (uint8_t)shifted;
        }
    }

    /* Layer 2: 16-input MAC -> 10 raw scores */
    for (k = 0u; k < 10u; k++) {
        acc = (int32_t)NN_B2[k];
        for (j = 0u; j < 16u; j++) {
            acc += (int32_t)h[j] * (int32_t)NN_W2[k][j];
        }
        scores[k] = acc;
    }

    /* Argmax: strict '>' so lowest class index wins ties */
    best_class = 0u;
    best_score = scores[0];
    for (k = 1u; k < 10u; k++) {
        if (scores[k] > best_score) {
            best_score = scores[k];
            best_class = (uint8_t)k;
        }
    }
    return best_class;
}

float nn_sw_softmax_scale(void) {
    return NN_SOFTMAX_SCALE;
}
