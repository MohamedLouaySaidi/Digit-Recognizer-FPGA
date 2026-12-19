#ifndef PS2_MOUSE_H
#define PS2_MOUSE_H

#include <stdint.h>

#define PS2_REG_STATUS       0u
#define PS2_REG_DELTA        1u
#define PS2_REG_CTRL         2u

#define PS2_STATUS_PKT_READY 0x01u
#define PS2_STATUS_INIT_DONE 0x02u
#define PS2_STATUS_ERR_FLAG  0x20u

#define PS2_BTN_LEFT         0x01u
#define PS2_BTN_RIGHT        0x02u
#define PS2_BTN_MID          0x04u

uint8_t ps2_mouse_poll(
    uint32_t base,
    int16_t *dx,
    int16_t *dy,
    uint8_t *buttons,
    uint8_t *init_done
);

void ps2_mouse_reinit(uint32_t base);

#endif /* PS2_MOUSE_H */
