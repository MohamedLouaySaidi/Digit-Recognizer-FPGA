# Phase 1 Report: QAT Training & Bit-Exact Golden Reference (784-16-10)

## Accuracy Comparison (10,000 MNIST Test Images)

| Model Variant | Input Precision | Weight Precision | Test Set | Accuracy |
|---|---|---|---|---|
| Model A (Float32 baseline) | Float32 `[0, 1]` | Float32 | Standard MNIST | **95.42%** |
| Model B (8-bit integer) | `uint8 [0, 255]` | `int8 [-127, 127]` | Standard MNIST | **95.86%** |
| Model C (HW target, `W_BITS=8`) | 1-bit binary `{0, 1}` | `int8 [-127, 127]` | Standard binarized MNIST | **94.18%** |
| Model C (HW target, `W_BITS=8`) | 1-bit binary `{0, 1}` | `int8 [-127, 127]` | Mouse-style thick + preprocessed | **93.17%** |
| Model D (HW sweep, `W_BITS=4`) | 1-bit binary `{0, 1}` | `int4 [-7, 7]` | Standard binarized MNIST | **93.67%** |
| Model D (HW sweep, `W_BITS=4`) | 1-bit binary `{0, 1}` | `int4 [-7, 7]` | Mouse-style thick + preprocessed | **92.08%** |

## Quantization & Datapath Parameters

| Parameter | `W_BITS = 8` | `W_BITS = 4` |
|---|---|---|
| Layer-1 right shift `S1_SHIFT` | `3` | `0` |
| `NN_SOFTMAX_SCALE` | `1.121450e-03` | `4.603121e-02` |
| Max `|acc1|` observed (24-bit limit: 8,388,607) | `2498` | `152` |
| Max `|score|` observed (24-bit limit: 8,388,607) | `32095` | `862` |

## Weight ROM Size & Estimated Cyclone II M4K Blocks (52 M4K total)

| `P` | L1 Depth x Width | Total Weight Bits (`W=8` / `W=4`) | Est. Weight M4K (`W=8` / `W=4`) |
|---|---|---|---|
| 1 | 12544 x `W` | 101632 / 50816 | 26 / 14 |
| 2 | 6272 x `2W` | 101632 / 50816 | 26 / 14 |
| 4 | 3136 x `4W` | 101632 / 50816 | 26 / 14 |
| 8 | 1568 x `8W` | 101632 / 50816 | 27 / 14 |

## Verification

- All `.mif` files (`w1_p{1,2,4,8}_w{8,4}.mif`, `w2_w{8,4}.mif`) were parsed back from disk and verified bit-for-bit against all 64 golden test vectors in `golden_vectors_w8.txt` and `golden_vectors_w4.txt`.
