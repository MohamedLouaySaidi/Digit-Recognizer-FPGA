#ifndef VGA_CANVAS_H
#define VGA_CANVAS_H

#include <stdint.h>

#define VGA_REG_R             0u
#define VGA_REG_G             1u
#define VGA_REG_B             2u
#define VGA_REG_MODE          3u
#define VGA_REG_STATUS        4u
#define VGA_REG_CURSOR_X      5u
#define VGA_REG_CURSOR_Y      6u
#define VGA_REG_CURSOR_CTRL   7u
#define VGA_REG_CANVAS_ROW(r) (16u + (uint32_t)(r))

#define VGA_MODE_SOLID        0u
#define VGA_MODE_BARS         1u
#define VGA_MODE_CHECKER      2u
#define VGA_MODE_CANVAS       3u

#define VGA_CUR_ENABLE        0x01u
#define VGA_CUR_ERASE         0x02u
#define VGA_CUR_GRID          0x04u

void vga_canvas_init(uint32_t base, uint32_t rows_buf[28]);
void vga_canvas_clear(uint32_t base, uint32_t rows_buf[28]);
void vga_canvas_write_row(uint32_t base, uint8_t row, uint32_t row_bits);
void vga_canvas_set_cursor(
    uint32_t base,
    uint16_t x_px,
    uint16_t y_px,
    uint8_t enable,
    uint8_t erase
);
void vga_canvas_draw_brush(
    uint32_t base,
    uint32_t rows_buf[28],
    uint16_t x_px,
    uint16_t y_px,
    uint8_t brush_2x2,
    uint8_t erase
);
void vga_canvas_load_packed(
    uint32_t base,
    uint32_t rows_buf[28],
    const uint32_t img_words[25]
);
void vga_canvas_to_packed(
    const uint32_t rows_buf[28],
    uint32_t img_words[25]
);

#endif /* VGA_CANVAS_H */
