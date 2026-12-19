"""Phase 1: QAT training (784-16-10), pure-integer evaluation, and hardware/SW export."""

from __future__ import annotations

import json
import math
import os
import re
import time
from pathlib import Path

import numpy as np

from golden_model import infer_integer, infer_integer_batch
from preprocess import make_mouse_style_sample, pack_image_25x32, unpack_image_25x32

ROOT_DIR = Path(__file__).resolve().parent
DATA_PATH = ROOT_DIR / "data" / "mnist.npz"
EXPORT_DIR = ROOT_DIR / "export"
REPORT_PATH = ROOT_DIR / "phase1_report.md"


def sign_extend(val: int, bits: int) -> int:
    sign_bit = 1 << (bits - 1)
    mask = (1 << bits) - 1
    v = val & mask
    return v - (1 << bits) if (v & sign_bit) else v


def _quantize_sym_ste(w: np.ndarray, q_max: int) -> tuple[np.ndarray, float]:
    max_abs = float(np.max(np.abs(w)))
    scale = max(max_abs / q_max, 1e-8)
    w_q = np.clip(np.round(w / scale), -q_max, q_max)
    return w_q * scale, scale


def _softmax_cross_entropy(logits: np.ndarray, y: np.ndarray) -> tuple[float, np.ndarray]:
    shifted = logits - np.max(logits, axis=1, keepdims=True)
    exp_l = np.exp(shifted)
    probs = exp_l / np.sum(exp_l, axis=1, keepdims=True)
    n = y.shape[0]
    loss = float(-np.mean(np.log(probs[np.arange(n), y] + 1e-12)))
    dlogits = probs
    dlogits[np.arange(n), y] -= 1.0
    dlogits /= n
    return loss, dlogits


class AdamMLP:
    """784-16-10 MLP with NumPy Adam optimizer and optional STE QAT."""

    def __init__(self, seed: int = 42, hidden: int = 16) -> None:
        rng = np.random.default_rng(seed)
        self.params = {
            "W1": rng.normal(0.0, np.sqrt(2.0 / 784.0), size=(hidden, 784)).astype(np.float64),
            "b1": np.zeros(hidden, dtype=np.float64),
            "W2": rng.normal(0.0, np.sqrt(2.0 / hidden), size=(10, hidden)).astype(np.float64),
            "b2": np.zeros(10, dtype=np.float64),
        }
        self.m = {k: np.zeros_like(v) for k, v in self.params.items()}
        self.v = {k: np.zeros_like(v) for k, v in self.params.items()}
        self.t = 0

    def step(self, grads: dict[str, np.ndarray], lr: float, wd: float = 1e-4) -> None:
        self.t += 1
        beta1, beta2, eps = 0.9, 0.999, 1e-8
        for k in self.params:
            g = grads[k]
            if k.startswith("W"):
                g = g + wd * self.params[k]
            self.m[k] = beta1 * self.m[k] + (1.0 - beta1) * g
            self.v[k] = beta2 * self.v[k] + (1.0 - beta2) * (g * g)
            m_hat = self.m[k] / (1.0 - beta1**self.t)
            v_hat = self.v[k] / (1.0 - beta2**self.t)
            self.params[k] -= lr * m_hat / (np.sqrt(v_hat) + eps)


def train_float_model(
    x_train: np.ndarray,
    y_train: np.ndarray,
    x_test: np.ndarray,
    y_test: np.ndarray,
    epochs: int = 30,
    batch_size: int = 256,
    seed: int = 42,
) -> tuple[AdamMLP, float]:
    model = AdamMLP(seed=seed)
    rng = np.random.default_rng(seed)
    n = x_train.shape[0]
    lr_init = 3e-3

    for ep in range(epochs):
        lr = lr_init * 0.5 * (1.0 + math.cos(math.pi * ep / epochs))
        perm = rng.permutation(n)
        for i in range(0, n, batch_size):
            idx = perm[i : i + batch_size]
            xb = x_train[idx]
            yb = y_train[idx]

            z1 = xb @ model.params["W1"].T + model.params["b1"]
            h = np.maximum(0.0, z1)
            logits = h @ model.params["W2"].T + model.params["b2"]

            _, dlogits = _softmax_cross_entropy(logits, yb)
            grads = {
                "W2": dlogits.T @ h,
                "b2": np.sum(dlogits, axis=0),
            }
            dh = dlogits @ model.params["W2"]
            dz1 = dh * (z1 > 0.0)
            grads["W1"] = dz1.T @ xb
            grads["b1"] = np.sum(dz1, axis=0)
            model.step(grads, lr=lr, wd=1e-4)

    z1_t = x_test @ model.params["W1"].T + model.params["b1"]
    h_t = np.maximum(0.0, z1_t)
    logits_t = h_t @ model.params["W2"].T + model.params["b2"]
    acc = float(np.mean(np.argmax(logits_t, axis=1) == y_test))
    return model, acc


def train_qat_model(
    x_train: np.ndarray,
    y_train: np.ndarray,
    w_bits: int,
    input_is_binary: bool,
    epochs: int = 40,
    batch_size: int = 256,
    seed: int = 42,
    wd: float = 2e-4,
) -> dict[str, object]:
    """Train 784-16-10 with STE weight quantization + hardware right-shift S1."""
    model = AdamMLP(seed=seed)
    rng = np.random.default_rng(seed)
    n = x_train.shape[0]
    q_max = (1 << (w_bits - 1)) - 1
    lr_init = 3.5e-3 if w_bits == 8 else 4.5e-3
    s_x = 1.0 if input_is_binary else (1.0 / 255.0)

    # Warm-up shift before S1 calibration settles
    s1_shift = 4 if input_is_binary else 11
    if w_bits == 4 and input_is_binary:
        s1_shift = 1

    freeze_shift_epoch = epochs - 12

    for ep in range(epochs):
        lr = lr_init * (0.2 + 0.8 * 0.5 * (1.0 + math.cos(math.pi * ep / epochs)))
        perm = rng.permutation(n)

        # Calibrate S1 from Layer-1 positive accumulator distribution before freezing
        if ep <= freeze_shift_epoch and ep in (2, 5, 10, 15, 20, freeze_shift_epoch):
            sub = perm[:4096]
            _, s_w1 = _quantize_sym_ste(model.params["W1"], q_max)
            b1_scale = s_x * s_w1
            b1_q = np.clip(np.round(model.params["b1"] / b1_scale), -32768, 32767)
            w1_q = np.clip(np.round(model.params["W1"] / s_w1), -q_max, q_max)
            acc1_int = x_train[sub].astype(np.int64) @ w1_q.astype(np.int64).T + b1_q.astype(np.int64)
            pos = acc1_int[acc1_int > 0]
            if pos.size > 0:
                p995 = float(np.percentile(pos, 99.5))
                cand = 0
                while cand < 20 and (p995 / (1 << cand)) > 220.0:
                    cand += 1
                s1_shift = cand

        for i in range(0, n, batch_size):
            idx = perm[i : i + batch_size]
            xb_int = x_train[idx]
            xb_f = xb_int.astype(np.float64) * s_x
            yb = y_train[idx]

            w1_hat, s_w1 = _quantize_sym_ste(model.params["W1"], q_max)
            w2_hat, s_w2 = _quantize_sym_ste(model.params["W2"], q_max)
            b1_scale = s_x * s_w1
            b1_q = np.clip(np.round(model.params["b1"] / b1_scale), -32768, 32767)
            b1_hat = b1_q * b1_scale

            s_h = b1_scale * float(1 << s1_shift)
            h_max_float = 255.0 * s_h
            b2_scale = s_h * s_w2
            b2_q = np.clip(np.round(model.params["b2"] / b2_scale), -32768, 32767)
            b2_hat = b2_q * b2_scale

            if ep >= freeze_shift_epoch:
                # Exact integer forward pass with STE gradient
                w1_q = np.clip(np.round(model.params["W1"] / s_w1), -q_max, q_max).astype(np.int64)
                acc1_int = xb_int.astype(np.int64) @ w1_q.T + b1_q.astype(np.int64)
                h_int = np.clip(np.maximum(0, acc1_int) >> s1_shift, 0, 255)
                h_hat = h_int.astype(np.float64) * s_h
                z1 = acc1_int.astype(np.float64) * b1_scale
            else:
                z1 = xb_f @ w1_hat.T + b1_hat
                h_clamped = np.clip(z1, 0.0, h_max_float)
                h_int = np.clip(np.round(h_clamped / s_h), 0.0, 255.0)
                h_hat = h_int * s_h

            logits = h_hat @ w2_hat.T + b2_hat
            _, dlogits = _softmax_cross_entropy(logits, yb)

            grads = {
                "W2": dlogits.T @ h_hat,
                "b2": np.sum(dlogits, axis=0),
            }
            dh = dlogits @ w2_hat
            mask = (z1 > 0.0) & (z1 < h_max_float)
            dz1 = dh * mask
            grads["W1"] = dz1.T @ xb_f
            grads["b1"] = np.sum(dz1, axis=0)
            model.step(grads, lr=lr, wd=wd)

    # Final quantized export
    w1_hat, s_w1 = _quantize_sym_ste(model.params["W1"], q_max)
    w2_hat, s_w2 = _quantize_sym_ste(model.params["W2"], q_max)
    b1_scale = s_x * s_w1
    w1_q = np.clip(np.round(model.params["W1"] / s_w1), -q_max, q_max).astype(np.int8)
    b1_q = np.clip(np.round(model.params["b1"] / b1_scale), -32768, 32767).astype(np.int16)

    s_h = b1_scale * float(1 << s1_shift)
    b2_scale = s_h * s_w2
    w2_q = np.clip(np.round(model.params["W2"] / s_w2), -q_max, q_max).astype(np.int8)
    b2_q = np.clip(np.round(model.params["b2"] / b2_scale), -32768, 32767).astype(np.int16)

    return {
        "w1_q": w1_q,
        "b1_q": b1_q,
        "s1_shift": int(s1_shift),
        "w2_q": w2_q,
        "b2_q": b2_q,
        "softmax_scale": float(b2_scale),
        "w_bits": int(w_bits),
    }


def eval_8bit_input_integer(x_u8: np.ndarray, y: np.ndarray, params: dict[str, object]) -> float:
    w1 = params["w1_q"].astype(np.int64)
    b1 = params["b1_q"].astype(np.int64)
    w2 = params["w2_q"].astype(np.int64)
    b2 = params["b2_q"].astype(np.int64)
    s1 = int(params["s1_shift"])

    acc1 = x_u8.astype(np.int64) @ w1.T + b1[None, :]
    h = np.clip(np.maximum(0, acc1) >> s1, 0, 255)
    scores = h @ w2.T + b2[None, :]
    preds = np.argmax(scores, axis=1)
    return float(np.mean(preds == y))


def write_l1_mif(path: Path, w1_q: np.ndarray, p: int, w_bits: int) -> None:
    depth = (16 // p) * 784
    width = p * w_bits
    hex_digits = width // 4
    w_mask = (1 << w_bits) - 1

    lines = [
        f"-- Layer-1 banked weight ROM: P={p}, W_BITS={w_bits}",
        f"DEPTH = {depth};",
        f"WIDTH = {width};",
        "ADDRESS_RADIX = DEC;",
        "DATA_RADIX = HEX;",
        "CONTENT",
        "BEGIN",
    ]
    for pass_idx in range(16 // p):
        for i in range(784):
            addr = pass_idx * 784 + i
            word = 0
            for lane in range(p):
                neuron = pass_idx * p + lane
                val = int(w1_q[neuron, i]) & w_mask
                word |= val << (lane * w_bits)
            lines.append(f"    {addr} : {word:0{hex_digits}X};")
    lines.append("END;")
    path.write_text("\n".join(lines) + "\n", encoding="ascii")


def write_l2_mif(path: Path, w2_q: np.ndarray, w_bits: int) -> None:
    hex_digits = w_bits // 4
    w_mask = (1 << w_bits) - 1

    lines = [
        f"-- Layer-2 weight ROM: 10x16, W_BITS={w_bits}",
        "DEPTH = 160;",
        f"WIDTH = {w_bits};",
        "ADDRESS_RADIX = DEC;",
        "DATA_RADIX = HEX;",
        "CONTENT",
        "BEGIN",
    ]
    for k in range(10):
        for j in range(16):
            addr = k * 16 + j
            val = int(w2_q[k, j]) & w_mask
            lines.append(f"    {addr} : {val:0{hex_digits}X};")
    lines.append("END;")
    path.write_text("\n".join(lines) + "\n", encoding="ascii")


def write_vhdl_params_pkg(path: Path, params: dict[str, object]) -> None:
    w_bits = int(params["w_bits"])
    s1_shift = int(params["s1_shift"])
    b1_q = params["b1_q"]
    b2_q = params["b2_q"]
    pkg_name = f"nn_params_w{w_bits}_pkg"

    b1_str = ", ".join(f"to_signed({int(v)}, 16)" for v in b1_q)
    b2_str = ", ".join(f"to_signed({int(v)}, 16)" for v in b2_q)

    vhdl = f"""library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package {pkg_name} is
    constant C_W_BITS   : integer := {w_bits};
    constant C_S1_SHIFT : integer := {s1_shift};

    type t_bias1_arr is array (0 to 15) of signed(15 downto 0);
    type t_bias2_arr is array (0 to 9) of signed(15 downto 0);

    constant C_BIAS1 : t_bias1_arr := (
        {b1_str}
    );

    constant C_BIAS2 : t_bias2_arr := (
        {b2_str}
    );
end package {pkg_name};
"""
    path.write_text(vhdl, encoding="ascii")


def _format_c_1d(arr: np.ndarray, per_line: int = 16) -> str:
    vals = [str(int(v)) for v in arr]
    chunks = [", ".join(vals[i : i + per_line]) for i in range(0, len(vals), per_line)]
    return ",\n        ".join(chunks)


def write_c_model_header(path: Path, params: dict[str, object]) -> None:
    w_bits = int(params["w_bits"])
    s1_shift = int(params["s1_shift"])
    softmax_scale = float(params["softmax_scale"])
    w1_q = params["w1_q"]
    b1_q = params["b1_q"]
    w2_q = params["w2_q"]
    b2_q = params["b2_q"]
    guard = f"NN_MODEL_W{w_bits}_H"

    w1_rows = ",\n    ".join("{\n        " + _format_c_1d(w1_q[r], 16) + "\n    }" for r in range(16))
    w2_rows = ",\n    ".join("{" + ", ".join(str(int(v)) for v in w2_q[r]) + "}" for r in range(10))

    header = f"""#ifndef {guard}
#define {guard}

#include <stdint.h>

#define NN_W_BITS        {w_bits}
#define NN_S1_SHIFT      {s1_shift}
#define NN_SOFTMAX_SCALE {softmax_scale:.10e}f

static const int8_t NN_W1[16][784] = {{
    {w1_rows}
}};

static const int16_t NN_B1[16] = {{
    {", ".join(str(int(v)) for v in b1_q)}
}};

static const int8_t NN_W2[10][16] = {{
    {w2_rows}
}};

static const int16_t NN_B2[10] = {{
    {", ".join(str(int(v)) for v in b2_q)}
}};

#endif /* {guard} */
"""
    path.write_text(header, encoding="ascii")


def build_golden_vectors(
    x_test_bin: np.ndarray,
    x_test_mouse: np.ndarray,
    y_test: np.ndarray,
    params: dict[str, object],
) -> list[dict[str, object]]:
    w1_q = params["w1_q"]
    b1_q = params["b1_q"]
    s1_shift = int(params["s1_shift"])
    w2_q = params["w2_q"]
    b2_q = params["b2_q"]
    w_bits = int(params["w_bits"])

    selected: list[tuple[int, np.ndarray]] = []
    # 50 standard binarized test digits (5 per class 0..9)
    for digit in range(10):
        idxs = np.where(y_test == digit)[0][:5]
        for idx in idxs:
            selected.append((int(digit), x_test_bin[idx].reshape(28, 28)))

    # 10 mouse-preprocessed thick digits (1 per class 0..9)
    for digit in range(10):
        idx = int(np.where(y_test == digit)[0][10])
        selected.append((int(digit), x_test_mouse[idx].reshape(28, 28)))

    # 1 blank (all zeros) & 1 all ones
    selected.append((0, np.zeros((28, 28), dtype=np.uint8)))
    selected.append((8, np.ones((28, 28), dtype=np.uint8)))

    # 2 low-margin / ambiguous edge test images from the test set
    _, scores_all, _ = infer_integer_batch(x_test_bin[:1000], w1_q, b1_q, s1_shift, w2_q, b2_q, w_bits)
    sorted_scores = np.sort(scores_all, axis=1)
    margins = sorted_scores[:, -1] - sorted_scores[:, -2]
    low_margin_idxs = np.argsort(margins)[:2]
    for idx in low_margin_idxs:
        selected.append((int(y_test[idx]), x_test_bin[idx].reshape(28, 28)))

    assert len(selected) == 64

    vectors = []
    for vec_id, (true_label, img28) in enumerate(selected):
        words = pack_image_25x32(img28)
        pred_class, scores, h_vals, _ = infer_integer(
            img28.reshape(784), w1_q, b1_q, s1_shift, w2_q, b2_q, w_bits
        )
        vectors.append(
            {
                "id": vec_id,
                "true_label": true_label,
                "pred_class": int(pred_class),
                "words": words,
                "h": [int(v) for v in h_vals],
                "scores": [int(v) for v in scores],
            }
        )
    return vectors


def write_golden_vectors_txt(path: Path, vectors: list[dict[str, object]], w_bits: int) -> None:
    lines = [
        f"# Golden test vectors for W_BITS={w_bits} (N={len(vectors)})",
        "# Format: id true_label pred_class 25_hex_words 16_dec_h 10_dec_scores",
    ]
    for v in vectors:
        words_str = " ".join(f"{w:08X}" for w in v["words"])
        h_str = " ".join(str(x) for x in v["h"])
        s_str = " ".join(str(x) for x in v["scores"])
        lines.append(f"{v['id']} {v['true_label']} {v['pred_class']} {words_str} {h_str} {s_str}")
    path.write_text("\n".join(lines) + "\n", encoding="ascii")


def write_golden_vectors_h(path: Path, vectors: list[dict[str, object]], w_bits: int) -> None:
    # Pick 20 representative vectors: 10 standard (1 per digit), 8 mouse (digits 0..7), blank, all-ones
    picks = [vectors[d * 5] for d in range(10)] + vectors[50:58] + [vectors[60], vectors[61]]
    guard = f"GOLDEN_VECTORS_W{w_bits}_H"
    n = len(picks)

    img_rows = ",\n    ".join(
        "{" + ", ".join(f"0x{w:08X}u" for w in v["words"]) + "}" for v in picks
    )
    h_rows = ",\n    ".join("{" + ", ".join(str(x) for x in v["h"]) + "}" for v in picks)
    s_rows = ",\n    ".join("{" + ", ".join(str(x) for x in v["scores"]) + "}" for v in picks)

    header = f"""#ifndef {guard}
#define {guard}

#include <stdint.h>

#define NUM_GOLDEN_VECTORS {n}

static const uint8_t GOLDEN_TRUE_LABEL[NUM_GOLDEN_VECTORS] = {{
    {", ".join(str(v["true_label"]) for v in picks)}
}};

static const uint8_t GOLDEN_PRED_CLASS[NUM_GOLDEN_VECTORS] = {{
    {", ".join(str(v["pred_class"]) for v in picks)}
}};

static const uint32_t GOLDEN_IMG_WORDS[NUM_GOLDEN_VECTORS][25] = {{
    {img_rows}
}};

static const uint8_t GOLDEN_H[NUM_GOLDEN_VECTORS][16] = {{
    {h_rows}
}};

static const int32_t GOLDEN_SCORES[NUM_GOLDEN_VECTORS][10] = {{
    {s_rows}
}};

#endif /* {guard} */
"""
    path.write_text(header, encoding="ascii")


def _parse_mif(path: Path) -> tuple[int, int, dict[int, int]]:
    text = path.read_text(encoding="ascii")
    depth = int(re.search(r"DEPTH\s*=\s*(\d+)\s*;", text).group(1))
    width = int(re.search(r"WIDTH\s*=\s*(\d+)\s*;", text).group(1))
    data: dict[int, int] = {}
    in_body = False
    for line in text.splitlines():
        s = line.strip()
        if s == "BEGIN":
            in_body = True
            continue
        if s == "END;":
            break
        if in_body and ":" in s:
            addr_s, val_s = s.rstrip(";").split(":", 1)
            data[int(addr_s.strip())] = int(val_s.strip(), 16)
    return depth, width, data


def verify_round_trip(w_bits: int, params: dict[str, object]) -> None:
    """Reconstruct weights from .mif files and verify bit-exact match on all 64 golden vectors."""
    w2_depth, w2_width, w2_data = _parse_mif(EXPORT_DIR / f"w2_w{w_bits}.mif")
    assert w2_depth == 160 and w2_width == w_bits
    w2_rec = np.zeros((10, 16), dtype=np.int64)
    for k in range(10):
        for j in range(16):
            w2_rec[k, j] = sign_extend(w2_data[k * 16 + j], w_bits)
    assert np.array_equal(w2_rec, params["w2_q"])

    # Load golden vectors from text file
    vec_lines = [
        ln.strip()
        for ln in (EXPORT_DIR / f"golden_vectors_w{w_bits}.txt").read_text(encoding="ascii").splitlines()
        if ln.strip() and not ln.startswith("#")
    ]
    assert len(vec_lines) == 64

    for p in (1, 2, 4, 8):
        w1_depth, w1_width, w1_data = _parse_mif(EXPORT_DIR / f"w1_p{p}_w{w_bits}.mif")
        assert w1_depth == (16 // p) * 784 and w1_width == p * w_bits
        w1_rec = np.zeros((16, 784), dtype=np.int64)
        mask = (1 << w_bits) - 1
        for pass_idx in range(16 // p):
            for i in range(784):
                word = w1_data[pass_idx * 784 + i]
                for lane in range(p):
                    w1_rec[pass_idx * p + lane, i] = sign_extend((word >> (lane * w_bits)) & mask, w_bits)
        assert np.array_equal(w1_rec, params["w1_q"])

        for ln in vec_lines:
            toks = ln.split()
            assert len(toks) == 3 + 25 + 16 + 10
            exp_pred = int(toks[2])
            words = [int(h, 16) for h in toks[3:28]]
            exp_h = np.array([int(x) for x in toks[28:44]], dtype=np.uint8)
            exp_scores = np.array([int(x) for x in toks[44:54]], dtype=np.int32)

            img28 = unpack_image_25x32(words)
            pred, scores, h_vals, _ = infer_integer(
                img28.reshape(784),
                w1_rec,
                params["b1_q"],
                int(params["s1_shift"]),
                w2_rec,
                params["b2_q"],
                w_bits=w_bits,
            )
            assert pred == exp_pred
            assert np.array_equal(h_vals, exp_h)
            assert np.array_equal(scores, exp_scores)


def main() -> None:
    t_start = time.time()
    EXPORT_DIR.mkdir(parents=True, exist_ok=True)

    d = np.load(DATA_PATH)
    x_train_u8 = d["x_train"]
    y_train = d["y_train"].astype(np.int64)
    x_test_u8 = d["x_test"]
    y_test = d["y_test"].astype(np.int64)

    x_train_f = (x_train_u8.reshape(-1, 784) / 255.0).astype(np.float64)
    x_test_f = (x_test_u8.reshape(-1, 784) / 255.0).astype(np.float64)

    print("[1/5] Training Model A (Float32 baseline)...")
    _, acc_float = train_float_model(x_train_f, y_train, x_test_f, y_test, epochs=30, seed=42)
    print(f"      Model A (Float32) test accuracy: {acc_float * 100:.2f}%")

    print("[2/5] Training Model B (8-bit input + 8-bit weights QAT)...")
    params_b = train_qat_model(
        x_train_u8.reshape(-1, 784), y_train, w_bits=8, input_is_binary=False, epochs=35, seed=42
    )
    acc_8bit_in = eval_8bit_input_integer(x_test_u8.reshape(-1, 784), y_test, params_b)
    print(f"      Model B (8-bit in, 8-bit W) integer accuracy: {acc_8bit_in * 100:.2f}%")

    print("[3/5] Generating mouse-style augmented train/test splits...")
    rng = np.random.default_rng(42)
    x_train_std_bin = (x_train_u8 >= 64).astype(np.uint8).reshape(-1, 784)
    x_test_std_bin = (x_test_u8 >= 64).astype(np.uint8).reshape(-1, 784)

    # 50/50 mix of standard binarized MNIST and mouse-style preprocessed MNIST
    x_train_mix = x_train_std_bin.copy()
    aug_indices = rng.choice(60000, size=30000, replace=False)
    for idx in aug_indices:
        x_train_mix[idx] = make_mouse_style_sample(x_train_u8[idx], rng).reshape(784)

    x_test_mouse = np.zeros((10000, 784), dtype=np.uint8)
    for idx in range(10000):
        x_test_mouse[idx] = make_mouse_style_sample(x_test_u8[idx], rng).reshape(784)

    results = {}
    for w_bits, tag in ((8, "Model C"), (4, "Model D")):
        print(f"[4/5] Training {tag} (Binary 1-bit input + {w_bits}-bit weights QAT)...")
        params = train_qat_model(
            x_train_mix,
            y_train,
            w_bits=w_bits,
            input_is_binary=True,
            epochs=45 if w_bits == 4 else 40,
            seed=42,
            wd=1e-4 if w_bits == 4 else 2e-4,
        )

        preds_std, scores_std, _ = infer_integer_batch(
            x_test_std_bin,
            params["w1_q"],
            params["b1_q"],
            int(params["s1_shift"]),
            params["w2_q"],
            params["b2_q"],
            w_bits=w_bits,
        )
        acc_std = float(np.mean(preds_std == y_test))

        preds_mouse, scores_mouse, _ = infer_integer_batch(
            x_test_mouse,
            params["w1_q"],
            params["b1_q"],
            int(params["s1_shift"]),
            params["w2_q"],
            params["b2_q"],
            w_bits=w_bits,
        )
        acc_mouse = float(np.mean(preds_mouse == y_test))

        # Check batch vs single-sample equivalence on 50 samples
        for k in range(50):
            sp, ss, _sh, _ = infer_integer(
                x_test_std_bin[k],
                params["w1_q"],
                params["b1_q"],
                int(params["s1_shift"]),
                params["w2_q"],
                params["b2_q"],
                w_bits=w_bits,
            )
            assert sp == int(preds_std[k]) and np.array_equal(ss, scores_std[k])

        print(
            f"      {tag} (W_BITS={w_bits}, S1={params['s1_shift']}): "
            f"std-bin={acc_std*100:.2f}%, mouse-aug={acc_mouse*100:.2f}%"
        )

        # Export banked Layer-1 .mif (P=1,2,4,8), Layer-2 .mif, VHDL pkg, C header, golden vectors
        for p in (1, 2, 4, 8):
            write_l1_mif(EXPORT_DIR / f"w1_p{p}_w{w_bits}.mif", params["w1_q"], p=p, w_bits=w_bits)
        write_l2_mif(EXPORT_DIR / f"w2_w{w_bits}.mif", params["w2_q"], w_bits=w_bits)
        write_vhdl_params_pkg(EXPORT_DIR / f"nn_params_w{w_bits}_pkg.vhd", params)
        write_c_model_header(EXPORT_DIR / f"nn_model_w{w_bits}.h", params)

        vectors = build_golden_vectors(x_test_std_bin, x_test_mouse, y_test, params)
        write_golden_vectors_txt(EXPORT_DIR / f"golden_vectors_w{w_bits}.txt", vectors, w_bits=w_bits)
        write_golden_vectors_h(EXPORT_DIR / f"golden_vectors_w{w_bits}.h", vectors, w_bits=w_bits)

        verify_round_trip(w_bits, params)
        print(f"      Verified .mif + golden vectors round-trip (W_BITS={w_bits}): 0 mismatches across P=1,2,4,8")

        max_acc1 = int(
            np.max(
                np.abs(
                    x_test_std_bin.astype(np.int64) @ params["w1_q"].astype(np.int64).T
                    + params["b1_q"].astype(np.int64)
                )
            )
        )
        max_score = int(max(np.max(np.abs(scores_std)), np.max(np.abs(scores_mouse))))

        results[f"w{w_bits}"] = {
            "w_bits": w_bits,
            "s1_shift": int(params["s1_shift"]),
            "softmax_scale": float(params["softmax_scale"]),
            "acc_std_bin": acc_std,
            "acc_mouse_aug": acc_mouse,
            "max_abs_acc1": max_acc1,
            "max_abs_score": max_score,
        }

    metrics = {
        "architecture": "784-16-10",
        "acc_float32": acc_float,
        "acc_8bit_input_8bit_weight": acc_8bit_in,
        "binary_models": results,
        "elapsed_seconds": round(time.time() - t_start, 2),
    }
    (EXPORT_DIR / "phase1_metrics.json").write_text(json.dumps(metrics, indent=2) + "\n", encoding="ascii")

    # Estimate M4K blocks on Cyclone II (4096 data bits per M4K in ROM mode; ceil(width/M4K_width)*ceil(depth/M4K_depth))
    def est_m4k(p: int, w: int) -> int:
        l1_bits = (16 // p) * 784 * p * w
        l2_bits = 160 * w
        # Each M4K holds up to 4096 bits (with 1..36-bit width configurations; 64-bit at P=8,W=8 needs 2 M4Ks wide x depth)
        if p * w <= 36:
            l1_m4k = max(1, math.ceil(l1_bits / 4096))
        else:
            # 64-bit wide uses two 32-bit-wide banks in parallel
            l1_m4k = 2 * math.ceil(((16 // p) * 784 * 32) / 4096)
        return l1_m4k + 1

    r8 = results["w8"]
    r4 = results["w4"]
    report = f"""# Phase 1 Report: QAT Training & Bit-Exact Golden Reference (784-16-10)

## Accuracy Comparison (10,000 MNIST Test Images)

| Model Variant | Input Precision | Weight Precision | Test Set | Accuracy |
|---|---|---|---|---|
| Model A (Float32 baseline) | Float32 `[0, 1]` | Float32 | Standard MNIST | **{acc_float * 100:.2f}%** |
| Model B (8-bit integer) | `uint8 [0, 255]` | `int8 [-127, 127]` | Standard MNIST | **{acc_8bit_in * 100:.2f}%** |
| Model C (HW target, `W_BITS=8`) | 1-bit binary `{{0, 1}}` | `int8 [-127, 127]` | Standard binarized MNIST | **{r8['acc_std_bin'] * 100:.2f}%** |
| Model C (HW target, `W_BITS=8`) | 1-bit binary `{{0, 1}}` | `int8 [-127, 127]` | Mouse-style thick + preprocessed | **{r8['acc_mouse_aug'] * 100:.2f}%** |
| Model D (HW sweep, `W_BITS=4`) | 1-bit binary `{{0, 1}}` | `int4 [-7, 7]` | Standard binarized MNIST | **{r4['acc_std_bin'] * 100:.2f}%** |
| Model D (HW sweep, `W_BITS=4`) | 1-bit binary `{{0, 1}}` | `int4 [-7, 7]` | Mouse-style thick + preprocessed | **{r4['acc_mouse_aug'] * 100:.2f}%** |

## Quantization & Datapath Parameters

| Parameter | `W_BITS = 8` | `W_BITS = 4` |
|---|---|---|
| Layer-1 right shift `S1_SHIFT` | `{r8['s1_shift']}` | `{r4['s1_shift']}` |
| `NN_SOFTMAX_SCALE` | `{r8['softmax_scale']:.6e}` | `{r4['softmax_scale']:.6e}` |
| Max `|acc1|` observed (24-bit limit: 8,388,607) | `{r8['max_abs_acc1']}` | `{r4['max_abs_acc1']}` |
| Max `|score|` observed (24-bit limit: 8,388,607) | `{r8['max_abs_score']}` | `{r4['max_abs_score']}` |

## Weight ROM Size & Estimated Cyclone II M4K Blocks (52 M4K total)

| `P` | L1 Depth x Width | Total Weight Bits (`W=8` / `W=4`) | Est. Weight M4K (`W=8` / `W=4`) |
|---|---|---|---|
| 1 | 12544 x `W` | {16*784*8 + 160*8} / {16*784*4 + 160*4} | {est_m4k(1,8)} / {est_m4k(1,4)} |
| 2 | 6272 x `2W` | {16*784*8 + 160*8} / {16*784*4 + 160*4} | {est_m4k(2,8)} / {est_m4k(2,4)} |
| 4 | 3136 x `4W` | {16*784*8 + 160*8} / {16*784*4 + 160*4} | {est_m4k(4,8)} / {est_m4k(4,4)} |
| 8 | 1568 x `8W` | {16*784*8 + 160*8} / {16*784*4 + 160*4} | {est_m4k(8,8)} / {est_m4k(8,4)} |

## Verification

- All `.mif` files (`w1_p{{1,2,4,8}}_w{{8,4}}.mif`, `w2_w{{8,4}}.mif`) were parsed back from disk and verified bit-for-bit against all 64 golden test vectors in `golden_vectors_w8.txt` and `golden_vectors_w4.txt`.
"""
    REPORT_PATH.write_text(report, encoding="ascii")
    print(f"[5/5] Phase 1 complete in {time.time() - t_start:.1f}s! Report written to {REPORT_PATH}")


if __name__ == "__main__":
    main()
