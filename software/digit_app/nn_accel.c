#include "nn_accel.h"
#include "io.h"

static float nn_expf(float x) {
    const float ln2 = 0.69314718f;
    const float inv_ln2 = 1.44269504f;
    int k;
    float r;
    float poly;
    int i;

    if (x < -80.0f) {
        return 0.0f;
    }
    if (x > 0.0f) {
        x = 0.0f;
    }

    k = (int)(x * inv_ln2 - 0.5f);
    r = x - (float)k * ln2;

    poly = 1.0f + r * (1.0f + r * (0.5f + r * (0.16666667f +
           r * (0.04166667f + r * 0.00833333f))));

    if (k < 0) {
        for (i = 0; i < -k; i++) {
            poly *= 0.5f;
        }
    } else if (k > 0) {
        for (i = 0; i < k; i++) {
            poly *= 2.0f;
        }
    }
    return poly;
}

void nn_hw_read_config(uint32_t base, uint8_t *p, uint8_t *w_bits, uint8_t *s1_shift) {
    uint32_t cfg = IORD_32DIRECT(base, NN_REG_CONFIG_INFO * 4u);
    if (p != 0) {
        *p = (uint8_t)(cfg & 0xFFu);
    }
    if (w_bits != 0) {
        *w_bits = (uint8_t)((cfg >> 8) & 0xFFu);
    }
    if (s1_shift != 0) {
        *s1_shift = (uint8_t)((cfg >> 16) & 0xFFu);
    }
}

uint8_t nn_hw_infer(
    uint32_t base,
    const uint32_t img_words[25],
    int32_t scores[10],
    uint32_t *hw_cycles
) {
    uint32_t w;
    uint32_t k;
    uint32_t status;
    uint8_t pred;

    for (w = 0u; w < 25u; w++) {
        IOWR_32DIRECT(base, NN_REG_IMG_BUF(w) * 4u, img_words[w]);
    }

    IOWR_32DIRECT(base, NN_REG_CTRL * 4u, NN_CTRL_START);

    do {
        status = IORD_32DIRECT(base, NN_REG_STATUS * 4u);
    } while ((status & NN_STATUS_DONE) == 0u);

    pred = (uint8_t)(IORD_32DIRECT(base, NN_REG_PRED_CLASS * 4u) & 0x0Fu);

    if (hw_cycles != 0) {
        *hw_cycles = IORD_32DIRECT(base, NN_REG_CYCLE_COUNT * 4u);
    }

    if (scores != 0) {
        for (k = 0u; k < 10u; k++) {
            scores[k] = (int32_t)IORD_32DIRECT(base, NN_REG_SCORE(k) * 4u);
        }
    }

    return pred;
}

uint8_t nn_softmax_pct(const int32_t scores[10], float scale, uint8_t *pred_out) {
    int32_t max_s;
    uint8_t best_k;
    uint32_t k;
    float exps[10];
    float sum_exp;
    int32_t pct;

    max_s = scores[0];
    best_k = 0u;
    for (k = 1u; k < 10u; k++) {
        if (scores[k] > max_s) {
            max_s = scores[k];
            best_k = (uint8_t)k;
        }
    }

    sum_exp = 0.0f;
    for (k = 0u; k < 10u; k++) {
        exps[k] = nn_expf((float)(scores[k] - max_s) * scale);
        sum_exp += exps[k];
    }

    if (pred_out != 0) {
        *pred_out = best_k;
    }

    if (sum_exp <= 0.0f) {
        return 0u;
    }

    pct = (int32_t)((exps[best_k] / sum_exp) * 100.0f + 0.5f);
    if (pct < 0) {
        pct = 0;
    } else if (pct > 100) {
        pct = 100;
    }
    return (uint8_t)pct;
}

uint8_t de1_digit_to_hex7(uint8_t digit) {
    /* Active-low 7-segment encoding (gfedcba) for Terasic DE1 HEX0..HEX3 */
    static const uint8_t lut[10] = {
        0x40u, /* 0 */
        0x79u, /* 1 */
        0x24u, /* 2 */
        0x30u, /* 3 */
        0x19u, /* 4 */
        0x12u, /* 5 */
        0x02u, /* 6 */
        0x78u, /* 7 */
        0x00u, /* 8 */
        0x10u  /* 9 */
    };
    if (digit < 10u) {
        return lut[digit];
    }
    return 0x7Fu;
}
