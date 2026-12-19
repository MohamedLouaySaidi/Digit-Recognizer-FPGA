# Handwritten Digit Recognizer on FPGA (Terasic DE1)

Draw any digit (`0`–`9`) with a PS/2 mouse on a live VGA canvas and let custom FPGA hardware recognize it in microseconds — running standalone on a **Terasic DE1** board (**Altera Cyclone II `EP2C20F484C7`**).

| Highlight | Value |
|---|---|
| **Test Accuracy** | **94.18%** on 10,000 binarized MNIST digits (`93.17%` on mouse-style thick strokes) |
| **Inference Time** | **~66 µs** (`3,319` clock cycles at 50 MHz) |
| **Logic Usage** | **21%** (`4,015 / 18,752` Logic Elements) |
| **Multipliers Used** | **1 / 52** embedded 9×9 hardware multipliers (`2%`) |
| **Platform & Tools** | Terasic DE1 (Cyclone II), Python, VHDL, Qsys, Quartus II 13.0sp1, ModelSim, Nios II C |

---

## How It Works

The project combines a **Nios II soft-core CPU** (for interaction, image cleanup, and display logic) with **custom VHDL hardware accelerators** (for neural network inference, video output, mouse decoding, and external memory access):

1. **Draw** — A PS/2 mouse tracks strokes onto a `28×28` drawing grid.
2. **Display** — A custom VGA controller shows the zoomed `28×28` canvas live on a `640×480` monitor.
3. **Center Image** — C software crops empty margins, resizes, and centers the digit to match how the model was trained.
4. **AI Guesses** — The custom neural network core scores all digits `0`–`9` in hardware in ~66 µs.
5. **Show Result** — `HEX0` displays the predicted digit, `LEDG[0]` reflects confidence via PWM brightness, and the PC terminal prints the scores and timing.

### Hardware–Software Split

- **Software (Nios II C):** Reads mouse input and draws lines, preprocesses and centers the `28×28` digit, launches the hardware accelerator, converts scores into confidence percentages, and updates displays and the JTAG UART console.
- **Custom Hardware (VHDL IPs):** Evaluates the neural network 4 hidden neurons at a time, drives the `640×480 @ 60 Hz` VGA monitor with zero flicker, decodes raw PS/2 mouse packets automatically, and bridges the CPU to the board's 512 KB external SRAM.

---

## System Architecture

![FPGA System Architecture](docs/fpga_soc_architecture.png)

| IP Block | Role |
|---|---|
| **Nios II CPU** | Runs the C application directly from external SRAM. |
| **SRAM Controller** | Connects the CPU to the DE1's 512 KB asynchronous SRAM chip so internal FPGA memory stays free for the AI model and video canvas. |
| **NN Accelerator Core** | Stores the quantized weights in on-chip memory and computes predictions for digits `0`–`9`. |
| **VGA Canvas** | Dual-clock (`50 MHz` CPU / `25 MHz` pixel clock) display controller that scales the `28×28` grid `16×` (`448×448` px) with grid lines and a live crosshair cursor. |
| **PS/2 Mouse Controller** | Auto-initializes the mouse (`0xF4`), filters input wires, and parses 3-byte movement/button packets. |
| **GPIOs, PWM & Timer** | Push buttons, slide switches, `HEX0` 7-segment display, red LEDs, confidence PWM on `LEDG[0]`, a 32-bit cycle counter for HW-vs-SW benchmarking, and JTAG UART for PC logs. |

---

## AI Model & Quantization

The Cyclone II FPGA has only ~29 KB of built-in M4K memory, while a standard 32-bit floating-point network needs ~50 KB just for weights. To fit comfortably with no accuracy cliff, the model uses **quantization-aware training (QAT)**:

- **1-bit binary inputs (`0` or `1`):** Pixels are black or white, so Layer 1 needs **no multipliers** — just conditional additions.
- **8-bit integer weights (`-127` to `+127`):** Cuts weight storage by `4×` down to ~12.4 KB, fitting easily in on-chip M4K RAM.
- **Power-of-2 scaling:** Dividing between layers is a simple bit shift (`>> 3` for 8-bit weights).

The Python pipeline automates three steps:
1. Trains the network in NumPy on 60,000 MNIST digits plus mouse-style thick/thin strokes.
2. Simulates exact FPGA integer arithmetic to catch rounding issues before synthesis.
3. Exports ready-to-use memory files (`.mif`), VHDL bias packages, C headers, and 64 golden test vectors.

---

## Neural Network Layers

![MLP Architecture](docs/fpga_mlp_architecture.png)

- **Input Layer (`784` pixels):** Flattened `28×28` binary drawing (`0` or `1`).
- **Hidden Layer (`16` neurons):** Detects simple visual features (lines, loops, curves). The hardware accelerator computes **4 neurons in parallel** (`P = 4`), applying ReLU and right-shifting results into small integers.
- **Output Layer (`10` digits):** Combines the 16 hidden activations into scores for digits `0`–`9` using a single embedded hardware multiplier (`160` steps). The highest score wins.

---

## Results & FPGA Resource Usage

![Design Space Exploration](docs/fpga_dse_cycles.png)

### Model Accuracy (10,000 MNIST Test Images)

| Model Variant | Inputs | Weights | Test Set | Accuracy |
|---|---|---|---|---|
| Float32 baseline | Float32 | Float32 | Standard MNIST | **95.42%** |
| Integer baseline | `uint8` | `int8` | Standard MNIST | **95.86%** |
| **HW target (`W_BITS=8`)** | **1-bit binary** | **`int8`** | **Standard binarized MNIST** | **94.18%** |
| **HW target (`W_BITS=8`)** | **1-bit binary** | **`int8`** | **Mouse-style thick + preprocessed** | **93.17%** |
| Compact sweep (`W_BITS=4`) | 1-bit binary | `int4` | Standard binarized MNIST | **93.67%** |
| Compact sweep (`W_BITS=4`) | 1-bit binary | `int4` | Mouse-style thick + preprocessed | **92.08%** |

### Cyclone II Synthesis & Verification Summary

| Metric | Result |
|---|---|
| **Inference Latency (`P=4`, `W_BITS=8`)** | `3,319` cycles (`~66.4 µs` at 50 MHz) |
| **Logic Elements** | `4,015 / 18,752` (`21%`) |
| **On-Chip Memory (M4K)** | `115,968 / 239,616` bits (`48%`) |
| **Embedded 9×9 Multipliers** | `1 / 52` (`2%`) |
| **Max Clock Frequency (`fmax`)** | `63.65 MHz` (Slow model) |
| **Hardware Simulation Match** | `512 / 512` bit-exact vectors in ModelSim |
| **Preprocessing Match** | `200 / 200` C vs. Python match |

---

## Live Demo & Board Controls

| Control | Action |
|---|---|
| **Mouse Left-Click (hold)** | Draw on the VGA canvas |
| **Mouse Right-Click (hold)** | Erase on the VGA canvas |
| **Mouse Middle-Click** | Classify the current drawing |
| **`KEY[1]`** | Classify the current drawing |
| **`KEY[2]`** | Clear the canvas and reset LEDs |
| **`KEY[3]`** | Load a built-in MNIST sample digit |
| **`SW[0]` = UP** | Backup drawing mode using board switches (if no mouse is attached) |
| **`SW[9]` = UP** | Print live Hardware vs. Software speed comparison in the terminal |
| **`HEX0`** | Displays the predicted digit (`0`–`9`) |
| **`LEDG[0]`** | Confidence indicator (PWM brightness — brighter means higher confidence) |

---

## Repository Structure

```text
.
├── rtl/                     # Top-level VHDL wrapper (de1_digit_top.vhd)
├── ip/                      # Custom Avalon-MM VHDL IPs & Qsys *_hw.tcl files
│   ├── nn_accel/            # Quantized 784-16-10 MLP accelerator
│   ├── de1_sram_avalon/     # External 512 KB async SRAM controller
│   ├── vga_avalon/          # Dual-clock 28x28 VGA canvas controller
│   ├── ps2_mouse/           # PS/2 mouse controller
│   └── avalon_pwm/          # Confidence PWM controller (LEDG[0])
├── sim/                     # ModelSim VHDL testbenches & .do scripts
├── python/                  # QAT training, preprocessing, golden model & export
│   └── export/              # Generated .mif, .vhd, .h weights & golden vectors
├── software/
│   ├── digit_app/           # Nios II C application sources & Makefile
│   └── digit_app_bsp/       # BSP configuration (settings.bsp & create-this-bsp)
├── docs/                    # Architecture figures & slide deck (.pptx)
├── nios_system.qsys         # Qsys SoC definition
├── de1_digit_recog.qpf      # Quartus II 13.0sp1 project file
├── de1_digit_top.qsf        # Quartus assignments & pin mapping
├── de1_digit_top.sdc        # Timing constraints
└── DE1_pin_assignments.csv  # DE1 board pin reference
```

---

## Quick Start

1. **Python training & export (optional):** Pre-generated weights and golden vectors are already included in `python/export/`. To retrain and regenerate them, run `python/train_and_export.py` with NumPy (the MNIST dataset is downloaded to `python/data/`, which is git-ignored).
2. **FPGA build (Quartus II 13.0sp1):** Open `de1_digit_recog.qpf`, regenerate `nios_system.qsys` in Qsys, compile the design in Quartus, and program the generated `.sof` to the DE1 board via USB-Blaster.
3. **Nios II software:** From the Nios II 13.0sp1 Command Shell, generate the BSP from `software/digit_app_bsp/settings.bsp` (`create-this-bsp`), build `software/digit_app/`, download with `nios2-download -g digit_app.elf`, and open `nios2-terminal` to view live logs and HW-vs-SW benchmarks.

---

## Presentation

A simplified 11-slide project presentation covering the architecture, quantization, custom IPs, results, and live demo plan is available in [`docs/DE1_Digit_Recognizer_Presentation.pptx`](docs/DE1_Digit_Recognizer_Presentation.pptx).
