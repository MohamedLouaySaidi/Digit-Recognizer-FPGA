#include "preprocess.h"

int preprocess_canvas_rows(const uint32_t canvas_rows[28], uint32_t out_packed[25]) {
    uint8_t scaled[20][20];
    int32_t r_min = 28;
    int32_t r_max = -1;
    int32_t c_min = 28;
    int32_t c_max = -1;
    int32_t r;
    int32_t c;
    int32_t bh;
    int32_t bw;
    int32_t scale_den;
    int32_t out_h;
    int32_t out_w;
    int32_t max_sr;
    int32_t max_sc;
    int32_t dr;
    int32_t dc;
    int32_t sum_r = 0;
    int32_t sum_c = 0;
    int32_t cnt = 0;
    int32_t com_r;
    int32_t com_c;
    int32_t offset_r;
    int32_t offset_c;
    uint32_t w;

    for (w = 0u; w < 25u; w++) {
        out_packed[w] = 0u;
    }

    for (r = 0; r < 28; r++) {
        uint32_t row_bits = canvas_rows[r] & 0x0FFFFFFFu;
        if (row_bits != 0u) {
            if (r < r_min) {
                r_min = r;
            }
            if (r > r_max) {
                r_max = r;
            }
            for (c = 0; c < 28; c++) {
                if (((row_bits >> (uint32_t)c) & 1u) != 0u) {
                    if (c < c_min) {
                        c_min = c;
                    }
                    if (c > c_max) {
                        c_max = c;
                    }
                }
            }
        }
    }

    if (r_max < 0) {
        return 0;
    }

    bh = r_max - r_min + 1;
    bw = c_max - c_min + 1;
    scale_den = (bh > bw) ? bh : bw;

    out_h = (bh * 20 + scale_den / 2) / scale_den;
    if (out_h < 1) {
        out_h = 1;
    } else if (out_h > 20) {
        out_h = 20;
    }

    out_w = (bw * 20 + scale_den / 2) / scale_den;
    if (out_w < 1) {
        out_w = 1;
    } else if (out_w > 20) {
        out_w = 20;
    }

    max_sr = (bh - 1) * 256;
    max_sc = (bw - 1) * 256;

    for (dr = 0; dr < out_h; dr++) {
        int32_t sr_q8 = ((dr * 2 + 1) * bh * 128) / out_h - 128;
        int32_t r0;
        int32_t fr;
        int32_t r1;
        int32_t w_r0;
        int32_t w_r1;

        if (sr_q8 < 0) {
            sr_q8 = 0;
        } else if (sr_q8 > max_sr) {
            sr_q8 = max_sr;
        }
        r0 = sr_q8 >> 8;
        fr = sr_q8 & 255;
        r1 = (r0 + 1 < bh) ? (r0 + 1) : r0;
        w_r0 = 256 - fr;
        w_r1 = fr;

        for (dc = 0; dc < out_w; dc++) {
            int32_t sc_q8 = ((dc * 2 + 1) * bw * 128) / out_w - 128;
            int32_t c0;
            int32_t fc;
            int32_t c1;
            int32_t w_c0;
            int32_t w_c1;
            int32_t p00;
            int32_t p01;
            int32_t p10;
            int32_t p11;
            int32_t val;

            if (sc_q8 < 0) {
                sc_q8 = 0;
            } else if (sc_q8 > max_sc) {
                sc_q8 = max_sc;
            }
            c0 = sc_q8 >> 8;
            fc = sc_q8 & 255;
            c1 = (c0 + 1 < bw) ? (c0 + 1) : c0;
            w_c0 = 256 - fc;
            w_c1 = fc;

            p00 = (int32_t)((canvas_rows[r_min + r0] >> (uint32_t)(c_min + c0)) & 1u);
            p01 = (int32_t)((canvas_rows[r_min + r0] >> (uint32_t)(c_min + c1)) & 1u);
            p10 = (int32_t)((canvas_rows[r_min + r1] >> (uint32_t)(c_min + c0)) & 1u);
            p11 = (int32_t)((canvas_rows[r_min + r1] >> (uint32_t)(c_min + c1)) & 1u);

            val = p00 * w_r0 * w_c0
                + p01 * w_r0 * w_c1
                + p10 * w_r1 * w_c0
                + p11 * w_r1 * w_c1;

            if (val >= 32768) {
                scaled[dr][dc] = 1u;
                sum_r += dr;
                sum_c += dc;
                cnt++;
            } else {
                scaled[dr][dc] = 0u;
            }
        }
    }

    if (cnt == 0) {
        return 0;
    }

    com_r = (sum_r + cnt / 2) / cnt;
    com_c = (sum_c + cnt / 2) / cnt;
    offset_r = 14 - com_r;
    offset_c = 14 - com_c;

    for (dr = 0; dr < out_h; dr++) {
        int32_t dst_r = dr + offset_r;
        if (dst_r >= 0 && dst_r < 28) {
            for (dc = 0; dc < out_w; dc++) {
                if (scaled[dr][dc] != 0u) {
                    int32_t dst_c = dc + offset_c;
                    if (dst_c >= 0 && dst_c < 28) {
                        uint32_t idx = (uint32_t)dst_r * 28u + (uint32_t)dst_c;
                        out_packed[idx >> 5] |= (1u << (idx & 31u));
                    }
                }
            }
        }
    }

    return 1;
}
