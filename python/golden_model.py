"""Bit-exact pure-integer golden reference model for the 784-16-10 MLP."""

from __future__ import annotations

import numpy as np

INT24_MIN = -(1 << 23)
INT24_MAX = (1 << 23) - 1
INT16_MIN = -(1 << 15)
INT16_MAX = (1 << 15) - 1


def _validate_params(
    w1_q: np.ndarray,
    b1_q: np.ndarray,
    s1_shift: int,
    w2_q: np.ndarray,
    b2_q: np.ndarray,
    w_bits: int,
) -> None:
    if w1_q.shape != (16, 784):
        raise ValueError(f"w1_q shape {w1_q.shape} != (16, 784)")
    if b1_q.shape != (16,):
        raise ValueError(f"b1_q shape {b1_q.shape} != (16,)")
    if w2_q.shape != (10, 16):
        raise ValueError(f"w2_q shape {w2_q.shape} != (10, 16)")
    if b2_q.shape != (10,):
        raise ValueError(f"b2_q shape {b2_q.shape} != (10,)")
    if not (0 <= s1_shift <= 23):
        raise ValueError(f"Invalid s1_shift: {s1_shift}")

    w_min = -(1 << (w_bits - 1))
    w_max = (1 << (w_bits - 1)) - 1
    if w1_q.min() < w_min or w1_q.max() > w_max:
        raise ValueError(f"w1_q out of {w_bits}-bit signed bounds [{w_min}, {w_max}]")
    if w2_q.min() < w_min or w2_q.max() > w_max:
        raise ValueError(f"w2_q out of {w_bits}-bit signed bounds [{w_min}, {w_max}]")
    if b1_q.min() < INT16_MIN or b1_q.max() > INT16_MAX:
        raise ValueError("b1_q out of signed 16-bit bounds")
    if b2_q.min() < INT16_MIN or b2_q.max() > INT16_MAX:
        raise ValueError("b2_q out of signed 16-bit bounds")


def infer_integer(
    x_bin: np.ndarray,
    w1_q: np.ndarray,
    b1_q: np.ndarray,
    s1_shift: int,
    w2_q: np.ndarray,
    b2_q: np.ndarray,
    w_bits: int = 8,
) -> tuple[int, np.ndarray, np.ndarray, np.ndarray]:
    """Run exact single-sample integer inference matching VHDL & C datapaths."""
    x = np.asarray(x_bin, dtype=np.int64).reshape(784)
    w1 = np.asarray(w1_q, dtype=np.int64)
    b1 = np.asarray(b1_q, dtype=np.int64)
    w2 = np.asarray(w2_q, dtype=np.int64)
    b2 = np.asarray(b2_q, dtype=np.int64)

    _validate_params(w1, b1, s1_shift, w2, b2, w_bits)
    if np.any((x != 0) & (x != 1)):
        raise ValueError("x_bin must contain only 0 and 1")

    # Layer 1: conditional addition (binary input -> no multipliers)
    acc1 = np.zeros(16, dtype=np.int64)
    h = np.zeros(16, dtype=np.uint8)
    for j in range(16):
        s = int(b1[j])
        for i in range(784):
            if x[i] == 1:
                s += int(w1[j, i])
        if s < INT24_MIN or s > INT24_MAX:
            raise OverflowError(f"Layer 1 acc[{j}]={s} overflows signed 24-bit")
        acc1[j] = s
        if s <= 0:
            h[j] = 0
        else:
            shifted = s >> s1_shift
            h[j] = 255 if shifted > 255 else shifted

    # Layer 2: sequential MAC (uint8 activation * signed weight)
    scores = np.zeros(10, dtype=np.int64)
    for k in range(10):
        s = int(b2[k])
        for j in range(16):
            s += int(h[j]) * int(w2[k, j])
        if s < INT24_MIN or s > INT24_MAX:
            raise OverflowError(f"Layer 2 score[{k}]={s} overflows signed 24-bit")
        scores[k] = s

    # Argmax: strict '>' so lowest index wins ties
    pred_class = 0
    best_score = int(scores[0])
    for k in range(1, 10):
        val = int(scores[k])
        if val > best_score:
            best_score = val
            pred_class = k

    return (
        pred_class,
        scores.astype(np.int32),
        h,
        acc1.astype(np.int32),
    )


def infer_integer_batch(
    x_bin_batch: np.ndarray,
    w1_q: np.ndarray,
    b1_q: np.ndarray,
    s1_shift: int,
    w2_q: np.ndarray,
    b2_q: np.ndarray,
    w_bits: int = 8,
) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """Vectorized integer inference equivalent to infer_integer over a batch."""
    x = np.asarray(x_bin_batch, dtype=np.int64).reshape(-1, 784)
    w1 = np.asarray(w1_q, dtype=np.int64)
    b1 = np.asarray(b1_q, dtype=np.int64)
    w2 = np.asarray(w2_q, dtype=np.int64)
    b2 = np.asarray(b2_q, dtype=np.int64)

    _validate_params(w1, b1, s1_shift, w2, b2, w_bits)
    if np.any((x != 0) & (x != 1)):
        raise ValueError("x_bin_batch must contain only 0 and 1")

    acc1 = x @ w1.T + b1[None, :]
    if acc1.min() < INT24_MIN or acc1.max() > INT24_MAX:
        raise OverflowError("Layer 1 accumulator overflowed signed 24-bit")

    relu1 = np.maximum(0, acc1)
    h = np.clip(relu1 >> s1_shift, 0, 255).astype(np.int64)

    scores = h @ w2.T + b2[None, :]
    if scores.min() < INT24_MIN or scores.max() > INT24_MAX:
        raise OverflowError("Layer 2 score overflowed signed 24-bit")

    # np.argmax returns first occurrence of maximum, matching strict '>' scan
    preds = np.argmax(scores, axis=1).astype(np.int32)
    return preds, scores.astype(np.int32), h.astype(np.uint8)


def softmax_confidence(scores: np.ndarray, softmax_scale: float) -> np.ndarray:
    """Compute softmax probabilities from raw integer scores using C-equivalent formula."""
    s = np.asarray(scores, dtype=np.float64)
    m = np.max(s)
    exps = np.exp((s - m) * float(softmax_scale))
    return exps / np.sum(exps)
