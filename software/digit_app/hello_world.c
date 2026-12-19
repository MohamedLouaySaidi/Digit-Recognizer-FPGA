#include <stdio.h>
#include <stdint.h>
#include "system.h"
#include "io.h"
#include "altera_avalon_timer_regs.h"
#include "altera_avalon_pio_regs.h"

#include "nn_accel.h"
#include "nn_sw.h"
#include "vga_canvas.h"
#include "ps2_mouse.h"
#include "preprocess.h"

#if USE_W4_MODEL
#include "golden_vectors_w4.h"
#else
#include "golden_vectors_w8.h"
#endif

static void hw_timer_init(void) {
    IOWR_ALTERA_AVALON_TIMER_CONTROL(
        TIMER_0_BASE, ALTERA_AVALON_TIMER_CONTROL_STOP_MSK
    );
    IOWR_ALTERA_AVALON_TIMER_STATUS(TIMER_0_BASE, 0u);
    IOWR_ALTERA_AVALON_TIMER_PERIODL(TIMER_0_BASE, 0xFFFFu);
    IOWR_ALTERA_AVALON_TIMER_PERIODH(TIMER_0_BASE, 0xFFFFu);
    IOWR_ALTERA_AVALON_TIMER_CONTROL(
        TIMER_0_BASE,
        ALTERA_AVALON_TIMER_CONTROL_START_MSK | ALTERA_AVALON_TIMER_CONTROL_CONT_MSK
    );
}

static uint32_t hw_timer_now(void) {
    uint32_t lo;
    uint32_t hi;
    IOWR_ALTERA_AVALON_TIMER_SNAPL(TIMER_0_BASE, 0u);
    lo = (uint32_t)IORD_ALTERA_AVALON_TIMER_SNAPL(TIMER_0_BASE) & 0xFFFFu;
    hi = (uint32_t)IORD_ALTERA_AVALON_TIMER_SNAPH(TIMER_0_BASE) & 0xFFFFu;
    return 0xFFFFFFFFu - ((hi << 16) | lo);
}

static int32_t clamp_i32(int32_t v, int32_t lo, int32_t hi) {
    if (v < lo) {
        return lo;
    }
    if (v > hi) {
        return hi;
    }
    return v;
}

static void update_outputs(uint8_t pred, uint8_t conf_pct, uint8_t mouse_init) {
    uint32_t leds = 0u;
    if (pred < 10u) {
        leds = (1u << pred);
    }
    if (mouse_init != 0u) {
        leds |= 0x200u; /* LEDR[9] indicates PS/2 mouse initialized */
    }
#ifdef PIO_HEX0_BASE
    IOWR_ALTERA_AVALON_PIO_DATA(PIO_HEX0_BASE, de1_digit_to_hex7(pred));
#endif
#ifdef PIO_LEDR_BASE
    IOWR_ALTERA_AVALON_PIO_DATA(PIO_LEDR_BASE, leds);
#endif
#ifdef AVALON_PWM_0_BASE
    IOWR_32DIRECT(AVALON_PWM_0_BASE, 0u, 999u);
    IOWR_32DIRECT(AVALON_PWM_0_BASE, 4u, (uint32_t)conf_pct * 10u);
#endif
}

static void clear_outputs(uint8_t mouse_init) {
    uint32_t leds = (mouse_init != 0u) ? 0x200u : 0u;
#ifdef PIO_HEX0_BASE
    IOWR_ALTERA_AVALON_PIO_DATA(PIO_HEX0_BASE, 0x7Fu);
#endif
#ifdef PIO_LEDR_BASE
    IOWR_ALTERA_AVALON_PIO_DATA(PIO_LEDR_BASE, leds);
#endif
#ifdef AVALON_PWM_0_BASE
    IOWR_32DIRECT(AVALON_PWM_0_BASE, 0u, 999u);
    IOWR_32DIRECT(AVALON_PWM_0_BASE, 4u, 0u);
#endif
}

static void print_ps2_diag(void) {
    uint32_t st = IORD_32DIRECT(PS2_MOUSE_0_BASE, PS2_REG_STATUS * 4u);
    printf("PS/2 status=0x%08lX (init=%u err=%u state=%u last_rx=0x%02X)\n",
           (unsigned long)st,
           (unsigned)((st >> 1) & 1u),
           (unsigned)((st >> 5) & 1u),
           (unsigned)((st >> 16) & 0x0Fu),
           (unsigned)((st >> 8) & 0xFFu));
    fflush(stdout);
}

static void run_startup_self_test(void) {
    uint32_t v;
    uint32_t k;
    uint32_t t0;
    uint32_t t1;
    uint32_t sw_total_cyc = 0u;
    uint32_t sw_mismatches = 0u;
    int32_t sw_scores[10];
    uint8_t sw_pred;

#ifdef NN_ACCEL_0_BASE
    uint8_t hw_p = 0u;
    uint8_t hw_w = 0u;
    uint8_t hw_s1 = 0u;
    uint32_t hw_core_total_cyc = 0u;
    uint32_t hw_wall_total_cyc = 0u;
    uint32_t hw_mismatches = 0u;
    uint32_t hw_cyc = 0u;
    int32_t hw_scores[10];
    uint8_t hw_pred;
#endif

    printf("Running 20-vector SW baseline self-test...\n");
    fflush(stdout);

    for (v = 0u; v < NUM_GOLDEN_VECTORS; v++) {
        t0 = hw_timer_now();
        sw_pred = nn_sw_infer(GOLDEN_IMG_WORDS[v], sw_scores);
        t1 = hw_timer_now();
        sw_total_cyc += (t1 - t0);

        if (sw_pred != GOLDEN_PRED_CLASS[v]) {
            sw_mismatches++;
        }
        for (k = 0u; k < 10u; k++) {
            if (sw_scores[k] != GOLDEN_SCORES[v][k]) {
                sw_mismatches++;
            }
        }
    }

    printf("SW self-test: %lu/%lu OK (%lu mismatches), avg %lu cyc\n",
           (unsigned long)(NUM_GOLDEN_VECTORS - sw_mismatches),
           (unsigned long)NUM_GOLDEN_VECTORS,
           (unsigned long)sw_mismatches,
           (unsigned long)(sw_total_cyc / NUM_GOLDEN_VECTORS));
    fflush(stdout);

#ifdef NN_ACCEL_0_BASE
    nn_hw_read_config(NN_ACCEL_0_BASE, &hw_p, &hw_w, &hw_s1);
    printf("HW config: P=%u, W_BITS=%u, S1_SHIFT=%u\n",
           (unsigned)hw_p, (unsigned)hw_w, (unsigned)hw_s1);
    fflush(stdout);

    for (v = 0u; v < NUM_GOLDEN_VECTORS; v++) {
        t0 = hw_timer_now();
        hw_pred = nn_hw_infer(NN_ACCEL_0_BASE, GOLDEN_IMG_WORDS[v], hw_scores, &hw_cyc);
        t1 = hw_timer_now();
        hw_core_total_cyc += hw_cyc;
        hw_wall_total_cyc += (t1 - t0);

        if (hw_pred != GOLDEN_PRED_CLASS[v]) {
            hw_mismatches++;
        }
        for (k = 0u; k < 10u; k++) {
            if (hw_scores[k] != GOLDEN_SCORES[v][k]) {
                hw_mismatches++;
            }
        }
    }

    printf("HW self-test: %lu/%lu OK (%lu mismatches) | core=%lu cyc | total=%lu cyc\n",
           (unsigned long)(NUM_GOLDEN_VECTORS - hw_mismatches),
           (unsigned long)NUM_GOLDEN_VECTORS,
           (unsigned long)hw_mismatches,
           (unsigned long)(hw_core_total_cyc / NUM_GOLDEN_VECTORS),
           (unsigned long)(hw_wall_total_cyc / NUM_GOLDEN_VECTORS));
    printf("Inference speedup: SW/HW_core = %.2fx | SW/HW_total = %.2fx\n",
           (double)sw_total_cyc / (double)hw_core_total_cyc,
           (double)sw_total_cyc / (double)hw_wall_total_cyc);
    fflush(stdout);
#endif
}

static void classify_canvas(
    const uint32_t canvas_rows[28],
    uint8_t raw_mode,
    uint8_t bench_sw,
    uint8_t mouse_init,
    const char *source_tag
) {
    uint32_t img_words[25];
    int32_t scores[10];
    int32_t sw_scores[10];
    uint32_t t0;
    uint32_t t1;
    uint32_t t2;
    uint32_t t3;
    uint32_t prep_cyc;
    uint32_t hw_core_cyc = 0u;
    uint32_t hw_wall_cyc;
    uint32_t sm_cyc;
    uint32_t sw_cyc = 0u;
    uint32_t k;
    int non_empty = 0;
    uint8_t pred = 0u;
    uint8_t sm_pred = 0u;
    uint8_t conf_pct = 0u;

    t0 = hw_timer_now();
    if (raw_mode != 0u) {
        vga_canvas_to_packed(canvas_rows, img_words);
        for (k = 0u; k < 25u; k++) {
            if (img_words[k] != 0u) {
                non_empty = 1;
                break;
            }
        }
    } else {
        non_empty = preprocess_canvas_rows(canvas_rows, img_words);
    }
    t1 = hw_timer_now();
    prep_cyc = t1 - t0;

    if (non_empty == 0) {
        printf("[%s] Canvas is blank.\n", source_tag);
        fflush(stdout);
        clear_outputs(mouse_init);
        return;
    }

#ifdef NN_ACCEL_0_BASE
    pred = nn_hw_infer(NN_ACCEL_0_BASE, img_words, scores, &hw_core_cyc);
#else
    pred = nn_sw_infer(img_words, scores);
#endif
    t2 = hw_timer_now();
    hw_wall_cyc = t2 - t1;

    conf_pct = nn_softmax_pct(scores, nn_sw_softmax_scale(), &sm_pred);
    t3 = hw_timer_now();
    sm_cyc = t3 - t2;

    update_outputs(pred, conf_pct, mouse_init);

    printf("[%s] Pred=%u  Conf=%u%%  | prep=%lu  hw_core=%lu  hw_wall=%lu  softmax=%lu cyc\n",
           source_tag,
           (unsigned)pred,
           (unsigned)conf_pct,
           (unsigned long)prep_cyc,
           (unsigned long)hw_core_cyc,
           (unsigned long)hw_wall_cyc,
           (unsigned long)sm_cyc);

    printf("    Scores:");
    for (k = 0u; k < 10u; k++) {
        printf(" %lu:%ld", (unsigned long)k, (long)scores[k]);
    }
    printf("\n");

    if (bench_sw != 0u) {
        uint32_t sw_t0 = hw_timer_now();
        uint8_t sw_pred = nn_sw_infer(img_words, sw_scores);
        uint32_t sw_t1 = hw_timer_now();
        uint32_t e2e_hw = prep_cyc + hw_wall_cyc + sm_cyc;
        uint32_t e2e_sw;
        sw_cyc = sw_t1 - sw_t0;
        e2e_sw = prep_cyc + sw_cyc + sm_cyc;
        printf("    SW check: pred=%u, sw_cyc=%lu | E2E speedup = %.2fx\n",
               (unsigned)sw_pred,
               (unsigned long)sw_cyc,
               (double)e2e_sw / (double)e2e_hw);
    }
    fflush(stdout);
}

static void draw_stroke(
    uint32_t vga_base,
    uint32_t canvas_rows[28],
    int32_t x0,
    int32_t y0,
    int32_t x1,
    int32_t y1,
    uint8_t brush_2x2,
    uint8_t erase
) {
    int32_t dx = x1 - x0;
    int32_t dy = y1 - y0;
    int32_t adx = (dx < 0) ? -dx : dx;
    int32_t ady = (dy < 0) ? -dy : dy;
    int32_t max_d = (adx > ady) ? adx : ady;
    int32_t steps = (max_d / 8) + 1;
    int32_t s;

    if (steps > 32) {
        steps = 32;
    }
    for (s = 0; s <= steps; s++) {
        int32_t px = x0 + (dx * s) / steps;
        int32_t py = y0 + (dy * s) / steps;
        vga_canvas_draw_brush(
            vga_base, canvas_rows, (uint16_t)px, (uint16_t)py, brush_2x2, erase
        );
    }
}

static void print_controls(void) {
    printf("Controls:\n");
    printf("  Mouse (SW[0]=0): Left=Draw, Right=Erase, Mid/KEY[1]=Classify\n");
    printf("  Fallback(SW[0]=1): SW[4..7]=U/D/L/R, SW[2]=Draw, SW[3]=Erase\n");
    printf("  KEY[1]=Classify | KEY[2]=Clear | KEY[3]=Next ROM Digit\n");
    printf("  SW[1]=1x1 brush | SW[8]=Raw(no prep) | SW[9]=Print E2E SW compare\n");
    fflush(stdout);
}

int main(void) {
    uint32_t canvas_rows[28];
    int32_t cur_x = 224;
    int32_t cur_y = 224;
    uint32_t rom_idx = 0u;
    uint32_t last_tick;
    uint8_t prev_keys = 0u;
    uint8_t prev_mid = 0u;
    uint8_t prev_sw0 = 0u;
    uint8_t prev_mouse_init = 0u;
    uint8_t mouse_init = 0u;

    hw_timer_init();

    /* Immediate visual indicator on board that Nios II entered main() */
    IOWR_ALTERA_AVALON_PIO_DATA(PIO_LEDR_BASE, 0x155u);
    IOWR_ALTERA_AVALON_PIO_DATA(PIO_HEX0_BASE, de1_digit_to_hex7(0u));

    printf("\n=== DE1 Handwritten Digit Recognizer (Phase 6) ===\n");
    printf("CPU clock: %lu Hz\n", (unsigned long)TIMER_0_FREQ);
    fflush(stdout);

    run_startup_self_test();
    print_ps2_diag();
    print_controls();

    vga_canvas_init(VGA_MODULE_0_BASE, canvas_rows);
    clear_outputs(0u);
    last_tick = hw_timer_now();

    for (;;) {
        uint32_t now = hw_timer_now();
        uint32_t sw = IORD_ALTERA_AVALON_PIO_DATA(PIO_SWITCHES_BASE);
        uint8_t fallback_mode = (uint8_t)(sw & 0x001u);
        uint8_t brush_2x2 = (uint8_t)(((sw & 0x002u) == 0u) ? 1u : 0u);
        uint8_t raw_mode = (uint8_t)(((sw & 0x100u) != 0u) ? 1u : 0u);
        uint8_t bench_sw = (uint8_t)(((sw & 0x200u) != 0u) ? 1u : 0u);
        uint8_t erase_mode = 0u;

        /* Re-init PS/2 mouse if returning from fallback mode */
        if (prev_sw0 != 0u && fallback_mode == 0u) {
            ps2_mouse_reinit(PS2_MOUSE_0_BASE);
            printf("[PS/2] Re-init triggered.\n");
            fflush(stdout);
        }
        prev_sw0 = fallback_mode;

        /* 1. PS/2 mouse polling (active when SW[0]=0) */
        if (fallback_mode == 0u) {
            int16_t dx = 0;
            int16_t dy = 0;
            uint8_t btns = 0u;
            uint8_t got_pkt = ps2_mouse_poll(PS2_MOUSE_0_BASE, &dx, &dy, &btns, &mouse_init);

            if (mouse_init != prev_mouse_init) {
                prev_mouse_init = mouse_init;
                print_ps2_diag();
            }

            if (got_pkt != 0u) {
                int32_t new_x = clamp_i32(cur_x + (int32_t)dx, 0, 447);
                int32_t new_y = clamp_i32(cur_y - (int32_t)dy, 0, 447);
                uint8_t draw_btn = (uint8_t)(btns & PS2_BTN_LEFT);
                uint8_t erase_btn = (uint8_t)(btns & PS2_BTN_RIGHT);
                uint8_t mid_btn = (uint8_t)((btns & PS2_BTN_MID) != 0u ? 1u : 0u);

                erase_mode = (erase_btn != 0u) ? 1u : 0u;
                if (draw_btn != 0u || erase_btn != 0u) {
                    draw_stroke(
                        VGA_MODULE_0_BASE,
                        canvas_rows,
                        cur_x, cur_y, new_x, new_y,
                        brush_2x2, erase_mode
                    );
                }
                cur_x = new_x;
                cur_y = new_y;
                vga_canvas_set_cursor(
                    VGA_MODULE_0_BASE, (uint16_t)cur_x, (uint16_t)cur_y, 1u, erase_mode
                );

                if (mid_btn != 0u && prev_mid == 0u) {
                    classify_canvas(canvas_rows, raw_mode, bench_sw, mouse_init, "MOUSE");
                }
                prev_mid = mid_btn;
            }
        }

        /* 2. 20 ms tick (1,000,000 cycles @ 50 MHz): debounced keys + switch fallback */
        if ((uint32_t)(now - last_tick) >= 1000000u) {
            uint8_t keys = (uint8_t)((~IORD_ALTERA_AVALON_PIO_DATA(PIO_KEYS_BASE)) & 0x07u);
            uint8_t rising_keys = (uint8_t)(keys & (uint8_t)(~prev_keys));
            last_tick = now;
            prev_keys = keys;

            if (fallback_mode != 0u) {
                int32_t step = 8;
                int32_t nx = cur_x;
                int32_t ny = cur_y;
                uint8_t sw_draw = (uint8_t)((sw & 0x004u) != 0u ? 1u : 0u);
                uint8_t sw_erase = (uint8_t)((sw & 0x008u) != 0u ? 1u : 0u);

                if ((sw & 0x010u) != 0u) { ny -= step; } /* SW[4]: Up */
                if ((sw & 0x020u) != 0u) { ny += step; } /* SW[5]: Down */
                if ((sw & 0x040u) != 0u) { nx -= step; } /* SW[6]: Left */
                if ((sw & 0x080u) != 0u) { nx += step; } /* SW[7]: Right */

                nx = clamp_i32(nx, 0, 447);
                ny = clamp_i32(ny, 0, 447);
                erase_mode = sw_erase;

                if (sw_draw != 0u || sw_erase != 0u) {
                    draw_stroke(
                        VGA_MODULE_0_BASE,
                        canvas_rows,
                        cur_x, cur_y, nx, ny,
                        brush_2x2, erase_mode
                    );
                }
                cur_x = nx;
                cur_y = ny;
                vga_canvas_set_cursor(
                    VGA_MODULE_0_BASE, (uint16_t)cur_x, (uint16_t)cur_y, 1u, erase_mode
                );
            }

            /* KEY[1]: Classify current canvas */
            if ((rising_keys & 0x01u) != 0u) {
                classify_canvas(canvas_rows, raw_mode, bench_sw, mouse_init, "CANVAS");
            }

            /* KEY[2]: Clear canvas */
            if ((rising_keys & 0x02u) != 0u) {
                vga_canvas_clear(VGA_MODULE_0_BASE, canvas_rows);
                clear_outputs(mouse_init);
                printf("[CLEAR] Canvas cleared.\n");
                fflush(stdout);
            }

            /* KEY[3]: Load next ROM golden test digit & classify */
            if ((rising_keys & 0x04u) != 0u) {
                vga_canvas_load_packed(
                    VGA_MODULE_0_BASE, canvas_rows, GOLDEN_IMG_WORDS[rom_idx]
                );
                printf("[ROM #%lu] true=%u (golden_pred=%u)\n",
                       (unsigned long)rom_idx,
                       (unsigned)GOLDEN_TRUE_LABEL[rom_idx],
                       (unsigned)GOLDEN_PRED_CLASS[rom_idx]);
                classify_canvas(canvas_rows, 1u, bench_sw, mouse_init, "ROM");
                rom_idx = (rom_idx + 1u) % NUM_GOLDEN_VECTORS;
            }
        }
    }

    return 0;
}
