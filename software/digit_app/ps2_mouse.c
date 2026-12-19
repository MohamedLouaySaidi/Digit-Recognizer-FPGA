#include "ps2_mouse.h"
#include "io.h"

uint8_t ps2_mouse_poll(
    uint32_t base,
    int16_t *dx,
    int16_t *dy,
    uint8_t *buttons,
    uint8_t *init_done
) {
    uint32_t st = IORD_32DIRECT(base, PS2_REG_STATUS * 4u);
    uint32_t delta;

    if (buttons != 0) {
        *buttons = (uint8_t)((st >> 2) & 0x07u);
    }
    if (init_done != 0) {
        *init_done = (uint8_t)((st & PS2_STATUS_INIT_DONE) != 0u ? 1u : 0u);
    }

    if ((st & PS2_STATUS_PKT_READY) != 0u) {
        delta = IORD_32DIRECT(base, PS2_REG_DELTA * 4u);
        if (dx != 0) {
            *dx = (int16_t)(delta & 0xFFFFu);
        }
        if (dy != 0) {
            *dy = (int16_t)((delta >> 16) & 0xFFFFu);
        }
        return 1u;
    }

    if (dx != 0) {
        *dx = 0;
    }
    if (dy != 0) {
        *dy = 0;
    }
    return 0u;
}

void ps2_mouse_reinit(uint32_t base) {
    IOWR_32DIRECT(base, PS2_REG_CTRL * 4u, 0x03u);
}
