#ifndef NN_ACCEL_H
#define NN_ACCEL_H

#include <stdint.h>

/* Word offsets for nn_accel_avalon (32-bit Avalon-MM slave) */
#define NN_REG_CTRL        0u
#define NN_REG_STATUS      1u
#define NN_REG_PRED_CLASS  2u
#define NN_REG_CYCLE_COUNT 3u
#define NN_REG_SCORE(k)    (4u + (uint32_t)(k))
#define NN_REG_CONFIG_INFO 14u
#define NN_REG_IMG_BUF(w)  (16u + (uint32_t)(w))

#define NN_CTRL_START      0x01u
#define NN_CTRL_SOFT_RESET 0x02u

#define NN_STATUS_BUSY     0x01u
#define NN_STATUS_DONE     0x02u

void nn_hw_read_config(uint32_t base, uint8_t *p, uint8_t *w_bits, uint8_t *s1_shift);

uint8_t nn_hw_infer(
    uint32_t base,
    const uint32_t img_words[25],
    int32_t scores[10],
    uint32_t *hw_cycles
);

uint8_t nn_softmax_pct(const int32_t scores[10], float scale, uint8_t *pred_out);

uint8_t de1_digit_to_hex7(uint8_t digit);

#endif /* NN_ACCEL_H */
