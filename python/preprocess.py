"""Pure-integer canvas preprocessing, mouse-style augmentation, and 25x32-bit packing."""

from __future__ import annotations

import numpy as np


def preprocess_canvas(bin_img: np.ndarray) -> np.ndarray:
    """Crop bounding box, scale to 20x20 (Q8 bilinear), and center by CoM in 28x28."""
    img = np.asarray(bin_img, dtype=np.uint8)
    if img.shape != (28, 28):
        raise ValueError(f"Expected (28, 28) image, got {img.shape}")

    ys, xs = np.nonzero(img)
    if ys.size == 0:
        return np.zeros((28, 28), dtype=np.uint8)

    r_min = int(ys.min())
    r_max = int(ys.max())
    c_min = int(xs.min())
    c_max = int(xs.max())

    bh = r_max - r_min + 1
    bw = c_max - c_min + 1
    scale_den = max(bh, bw)

    out_h = max(1, min(20, (bh * 20 + scale_den // 2) // scale_den))
    out_w = max(1, min(20, (bw * 20 + scale_den // 2) // scale_den))

    crop = img[r_min : r_max + 1, c_min : c_max + 1]
    scaled = np.zeros((out_h, out_w), dtype=np.uint8)

    max_sr = (bh - 1) * 256
    max_sc = (bw - 1) * 256

    for dr in range(out_h):
        sr_q8 = ((dr * 2 + 1) * bh * 128) // out_h - 128
        if sr_q8 < 0:
            sr_q8 = 0
        elif sr_q8 > max_sr:
            sr_q8 = max_sr
        r0 = sr_q8 >> 8
        fr = sr_q8 & 255
        r1 = r0 + 1 if r0 + 1 < bh else r0
        w_r0 = 256 - fr
        w_r1 = fr

        for dc in range(out_w):
            sc_q8 = ((dc * 2 + 1) * bw * 128) // out_w - 128
            if sc_q8 < 0:
                sc_q8 = 0
            elif sc_q8 > max_sc:
                sc_q8 = max_sc
            c0 = sc_q8 >> 8
            fc = sc_q8 & 255
            c1 = c0 + 1 if c0 + 1 < bw else c0
            w_c0 = 256 - fc
            w_c1 = fc

            p00 = int(crop[r0, c0])
            p01 = int(crop[r0, c1])
            p10 = int(crop[r1, c0])
            p11 = int(crop[r1, c1])

            val = (
                p00 * w_r0 * w_c0
                + p01 * w_r0 * w_c1
                + p10 * w_r1 * w_c0
                + p11 * w_r1 * w_c1
            )
            if val >= 32768:
                scaled[dr, dc] = 1

    s_ys, s_xs = np.nonzero(scaled)
    cnt = int(s_ys.size)
    if cnt == 0:
        return np.zeros((28, 28), dtype=np.uint8)

    sum_r = int(s_ys.sum())
    sum_c = int(s_xs.sum())
    com_r = (sum_r + cnt // 2) // cnt
    com_c = (sum_c + cnt // 2) // cnt

    offset_r = 14 - com_r
    offset_c = 14 - com_c

    out = np.zeros((28, 28), dtype=np.uint8)
    for dr in range(out_h):
        dst_r = dr + offset_r
        if 0 <= dst_r < 28:
            for dc in range(out_w):
                if scaled[dr, dc]:
                    dst_c = dc + offset_c
                    if 0 <= dst_c < 28:
                        out[dst_r, dst_c] = 1
    return out


def _dilate_binary(img: np.ndarray, mode: int) -> np.ndarray:
    """Apply 2x2 or 3x3 cross binary dilation to mimic thick mouse strokes."""
    if mode == 0:
        return img
    padded = np.pad(img, 1, mode="constant", constant_values=0)
    if mode == 1:
        # 2x2 brush footprint (right & down)
        return (
            img
            | padded[1:29, 2:30]
            | padded[2:30, 1:29]
            | padded[2:30, 2:30]
        ).astype(np.uint8)
    # 3x3 cross dilation
    return (
        img
        | padded[0:28, 1:29]
        | padded[2:30, 1:29]
        | padded[1:29, 0:28]
        | padded[1:29, 2:30]
    ).astype(np.uint8)


def _shift_binary(img: np.ndarray, dr: int, dc: int) -> np.ndarray:
    """Shift a 28x28 binary image with zero-padding."""
    if dr == 0 and dc == 0:
        return img
    out = np.zeros_like(img)
    r_src_s = max(0, -dr)
    r_src_e = min(28, 28 - dr)
    c_src_s = max(0, -dc)
    c_src_e = min(28, 28 - dc)
    out[r_src_s + dr : r_src_e + dr, c_src_s + dc : c_src_e + dc] = img[
        r_src_s:r_src_e, c_src_s:c_src_e
    ]
    return out


def make_mouse_style_sample(
    gray_28x28: np.ndarray, rng: np.random.Generator
) -> np.ndarray:
    """Simulate DE1 mouse drawing (threshold, stroke dilation, shift, preprocess)."""
    thresh = int(rng.integers(40, 121))
    bin_img = (np.asarray(gray_28x28) >= thresh).astype(np.uint8)

    # Randomly simulate 1x1 or 2x2/cross mouse brush thickness
    dil_mode = int(rng.choice([0, 1, 2], p=[0.25, 0.55, 0.20]))
    bin_img = _dilate_binary(bin_img, dil_mode)

    dr = int(rng.integers(-2, 3))
    dc = int(rng.integers(-2, 3))
    bin_img = _shift_binary(bin_img, dr, dc)

    out = preprocess_canvas(bin_img)
    if out.sum() == 0:
        # Fallback to fixed threshold if high threshold erased a faint stroke
        out = preprocess_canvas((np.asarray(gray_28x28) >= 64).astype(np.uint8))
    return out


def pack_image_25x32(bin_img: np.ndarray) -> list[int]:
    """Pack a 28x28 binary image into 25 uint32 words (row-major, LSB-first)."""
    flat = np.asarray(bin_img, dtype=np.uint8).reshape(784)
    words = [0] * 25
    for idx in range(784):
        if flat[idx]:
            words[idx >> 5] |= 1 << (idx & 31)
    return words


def unpack_image_25x32(words: list[int] | np.ndarray) -> np.ndarray:
    """Unpack 25 uint32 words (row-major, LSB-first) into a 28x28 binary array."""
    if len(words) != 25:
        raise ValueError(f"Expected 25 words, got {len(words)}")
    flat = np.zeros(784, dtype=np.uint8)
    for idx in range(784):
        if (int(words[idx >> 5]) >> (idx & 31)) & 1:
            flat[idx] = 1
    return flat.reshape(28, 28)
