#ifndef PREPROCESS_H
#define PREPROCESS_H

#include <stdint.h>

/* Crop bounding box -> aspect-preserving 20x20 Q8 bilinear scale -> center by CoM in 28x28.
 * Returns 1 if canvas contains at least one lit pixel, 0 if blank. */
int preprocess_canvas_rows(const uint32_t canvas_rows[28], uint32_t out_packed[25]);

#endif /* PREPROCESS_H */
