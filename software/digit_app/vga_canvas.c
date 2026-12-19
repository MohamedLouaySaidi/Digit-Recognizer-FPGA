#include "vga_canvas.h"
#include "io.h"

void vga_canvas_write_row(uint32_t base, uint8_t row, uint32_t row_bits) {
    if (row < 28u) {
        IOWR_32DIRECT(base, VGA_REG_CANVAS_ROW(row) * 4u, row_bits & 0x0FFFFFFFu);
    }
}

void vga_canvas_clear(uint32_t base, uint32_t rows_buf[28]) {
    uint8_t r;
    for (r = 0u; r < 28u; r++) {
        rows_buf[r] = 0u;
        vga_canvas_write_row(base, r, 0u);
    }
}

void vga_canvas_set_cursor(
    uint32_t base,
    uint16_t x_px,
    uint16_t y_px,
    uint8_t enable,
    uint8_t erase
) {
    uint32_t ctrl = VGA_CUR_GRID;
    if (x_px > 447u) {
        x_px = 447u;
    }
    if (y_px > 447u) {
        y_px = 447u;
    }
    if (enable != 0u) {
        ctrl |= VGA_CUR_ENABLE;
    }
    if (erase != 0u) {
        ctrl |= VGA_CUR_ERASE;
    }
    IOWR_32DIRECT(base, VGA_REG_CURSOR_X * 4u, (uint32_t)x_px);
    IOWR_32DIRECT(base, VGA_REG_CURSOR_Y * 4u, (uint32_t)y_px);
    IOWR_32DIRECT(base, VGA_REG_CURSOR_CTRL * 4u, ctrl);
}

void vga_canvas_init(uint32_t base, uint32_t rows_buf[28]) {
    IOWR_32DIRECT(base, VGA_REG_MODE * 4u, VGA_MODE_CANVAS);
    vga_canvas_clear(base, rows_buf);
    vga_canvas_set_cursor(base, 224u, 224u, 1u, 0u);
}

void vga_canvas_draw_brush(
    uint32_t base,
    uint32_t rows_buf[28],
    uint16_t x_px,
    uint16_t y_px,
    uint8_t brush_2x2,
    uint8_t erase
) {
    uint8_t c0;
    uint8_t r0;
    uint8_t dr;
    uint8_t dc;
    uint8_t size;

    if (x_px > 447u) {
        x_px = 447u;
    }
    if (y_px > 447u) {
        y_px = 447u;
    }

    c0 = (uint8_t)(x_px >> 4);
    r0 = (uint8_t)(y_px >> 4);
    size = (brush_2x2 != 0u) ? 2u : 1u;

    for (dr = 0u; dr < size; dr++) {
        uint8_t r = (uint8_t)(r0 + dr);
        uint32_t row_val;
        if (r >= 28u) {
            continue;
        }
        row_val = rows_buf[r];
        for (dc = 0u; dc < size; dc++) {
            uint8_t c = (uint8_t)(c0 + dc);
            if (c < 28u) {
                if (erase != 0u) {
                    row_val &= ~(1u << c);
                } else {
                    row_val |= (1u << c);
                }
            }
        }
        if (row_val != rows_buf[r]) {
            rows_buf[r] = row_val;
            vga_canvas_write_row(base, r, row_val);
        }
    }
}

void vga_canvas_load_packed(
    uint32_t base,
    uint32_t rows_buf[28],
    const uint32_t img_words[25]
) {
    uint8_t r;
    uint8_t c;
    for (r = 0u; r < 28u; r++) {
        uint32_t row_bits = 0u;
        for (c = 0u; c < 28u; c++) {
            uint32_t idx = (uint32_t)r * 28u + (uint32_t)c;
            if (((img_words[idx >> 5] >> (idx & 31u)) & 1u) != 0u) {
                row_bits |= (1u << c);
            }
        }
        rows_buf[r] = row_bits;
        vga_canvas_write_row(base, r, row_bits);
    }
}

void vga_canvas_to_packed(
    const uint32_t rows_buf[28],
    uint32_t img_words[25]
) {
    uint32_t w;
    uint8_t r;
    uint8_t c;
    for (w = 0u; w < 25u; w++) {
        img_words[w] = 0u;
    }
    for (r = 0u; r < 28u; r++) {
        uint32_t row_bits = rows_buf[r];
        for (c = 0u; c < 28u; c++) {
            if (((row_bits >> c) & 1u) != 0u) {
                uint32_t idx = (uint32_t)r * 28u + (uint32_t)c;
                img_words[idx >> 5] |= (1u << (idx & 31u));
            }
        }
    }
}
