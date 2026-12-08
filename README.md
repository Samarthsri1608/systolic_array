# Weight-Stationary Systolic Array (`systolic_array`)

A parameterized SystemVerilog **weight-stationary 2D systolic array** for signed integer matrix multiplication (`C = A × W`), accompanied by a multi-layer Design Verification (DV) suite (directed/adversarial SystemVerilog testbenches, parameterized scaling tests, Python golden reference models, VCD toggle coverage, and Yosys formal bounded model checking on the Processing Element).

---

## 1. Concept: How This Systolic Array Works

This design computes the matrix product of two `N × N` signed matrices:

$$C[i][j] = \sum_{k=0}^{N-1} A[i][k] \cdot W[k][j]$$

It uses a **weight-stationary** dataflow on an `N × N` grid of Processing Elements (PEs):

1. **Stationary Weights (`W`)**: Before computation, every `pe[k][j]` latches its corresponding weight `weights[k][j]` when `load_weights` is asserted in `IDLE`.
2. **Horizontal Activations (`A`)**: Rows of `A` are processed one row at a time (`row_idx = 0 .. N-1`). For row `r`, the vector `A[r][0..N-1]` is loaded into `A_hold[0..N-1]`, and each element `A[r][k]` enters row `k` at column `0` staggered by `k` clock cycles (`cycle_idx == k`). Activations flow left-to-right (`j -> j+1`) at 1 cycle per PE.
3. **Vertical Partial Sums (`psum`)**: Top-row inputs (`k = 0`) start at `psum_in = 0` with `psum_valid[0][j] = act_valid[0][j]`. Each PE multiplies its incoming activation by its stored weight and adds the partial sum from the PE above (`k -> k+1`) at 1 cycle per PE.
4. **Diagonal Wavefront & Drain**: Because row `k` starts `k` cycles later and vertical accumulation takes `1` cycle per row, `act_valid[k][j]` and `psum_valid[k][j]` arrive at `pe[k][j]` on the exact same cycle (`t = k + j`). Finished dot products exit the bottom row (`psum_data[N][j]`) one column per cycle and are captured into `C_out[row_idx][j]`.

```text
               psum=0 (valid = act_valid[0][j])
                 │                │
                 ▼                ▼
A_hold[0] ──► [PE 0,0] ──────► [PE 0,1] ──────► ... ──► [PE 0,N-1]
(t = 0)          │  W[0,0]        │  W[0,1]                 │
                 ▼                ▼                         ▼
A_hold[1] ──► [PE 1,0] ──────► [PE 1,1] ──────► ... ──► [PE 1,N-1]
(t = 1)          │  W[1,0]        │  W[1,1]                 │
                ...              ...                       ...
                 ▼                ▼                         ▼
A_hold[N-1]─► [PE N-1,0] ────► [PE N-1,1] ────► ... ──► [PE N-1,N-1]
(t = N-1)        │                │                         │
                 ▼                ▼                         ▼
             C_out[r][0]      C_out[r][1]              C_out[r][N-1]
```

---

## 2. Repository Structure

```text
systolic_array/
├── RTL_files/
│   ├── pe.sv                       # Processing Element (signed MAC + 1-cycle forwarding)
│   └── systolic_array.sv           # Top-level N x N systolic array & FSM controller
├── TB_files/
│   ├── systolic_array_tb.sv        # Main 4x4 (DW=8) directed, adversarial & randomized TB
│   ├── systolic_array_param_tb.sv  # Parameterized scaling TB (N=1,2,3,5; DW=4,5)
│   ├── systolic_array_scale_tb.sv  # Large-grid scaling TB (8x8 & 16x16, DW=8)
│   ├── systolic_array_edge_tb.sv   # Edge cases, overflow bounds & real-input showcase TB
│   ├── systolic_array_golden.py    # Independent Python golden model for systolic_array
│   ├── pe_tb.sv                    # Unit TB for PE (DW=8 + exhaustive DW=4)
│   ├── pe_golden.py                # Independent Python golden model for PE
│   └── pe_formal.sv                # Yosys SAT formal BMC wrapper for PE
└── README.md
```

---

## 3. RTL Architecture & Port Reference

### 3.1 Processing Element — `RTL_files/pe.sv`

**Parameter:**
- `DATA_WIDTH` (`int`, default `8`): Signed two's-complement width for activations and weights. Accumulator (`psum_in` / `psum_out`) width is `4 * DATA_WIDTH`.

**Ports:**
| Port | Direction | Width | Description |
|---|---|---|---|
| `clk` | `input` | `1` | Rising-edge clock |
| `rst_n` | `input` | `1` | Active-low asynchronous reset |
| `activation_valid_in` | `input` | `1` | Valid strobe for `activation_in` |
| `activation_in` | `input signed` | `[DATA_WIDTH-1:0]` | Input activation |
| `activation_valid_out` | `output` | `1` | Registered valid output (`1` cycle after `activation_valid_in`) |
| `activation_out` | `output signed` | `[DATA_WIDTH-1:0]` | Forwarded activation (`1` cycle delay) |
| `load_weight` | `input` | `1` | Latches `weight_in` into internal `weight_reg` on `posedge clk` |
| `weight_in` | `input signed` | `[DATA_WIDTH-1:0]` | Weight value to store |
| `psum_valid_in` | `input` | `1` | Valid strobe for incoming partial sum |
| `psum_in` | `input signed` | `[4*DATA_WIDTH-1:0]` | Incoming partial sum from upper PE |
| `psum_valid_out` | `output` | `1` | High `1` cycle after `activation_valid_in && psum_valid_in` |
| `psum_out` | `output signed` | `[4*DATA_WIDTH-1:0]` | Registered `psum_in + (activation_in * weight_reg)` |

**Internal Behavior:**
- Combinational multiplier `product = activation_in * weight_reg` (`2*DATA_WIDTH` signed), sign-extended via `product_ext` to `4*DATA_WIDTH` bits.
- When `load_weight` and `activation_valid_in && psum_valid_in` occur on the same `posedge clk`, the MAC uses the pre-edge `weight_reg` while `weight_reg` updates to `weight_in` for subsequent cycles.
- `activation_out` and `psum_out` hold their values when their respective valid conditions are deasserted (`*_valid_out` goes `0`).

---

### 3.2 Top-Level Array — `RTL_files/systolic_array.sv`

**Parameters:**
- `DATA_WIDTH` (`int`, default `8`): Bit width of each element in `A_in` and `weights`.
- `N` (`int`, default `4`): Array dimension (`N × N`). Must satisfy `N >= 1`.
- `IDX_WIDTH` (`int`, default `(N <= 1) ? 1 : $clog2(N)`): Counter bit width for `row_idx` and `cycle_idx`.

**Ports:**
| Port | Direction | Dimensions / Width | Description |
|---|---|---|---|
| `clk` | `input` | `1` | Rising-edge clock |
| `rst_n` | `input` | `1` | Active-low asynchronous reset |
| `load_weights` | `input` | `1` | Latches `weights` into all PEs when `state == IDLE` |
| `start` | `input` | `1` | Starts matrix multiply when `ready == 1` |
| `A_in` | `input signed` | `[DATA_WIDTH-1:0] [N-1:0][N-1:0]` | Left-hand `N × N` input matrix |
| `weights` | `input signed` | `[DATA_WIDTH-1:0] [N-1:0][N-1:0]` | Right-hand `N × N` weight matrix |
| `C_out` | `output signed` | `[4*DATA_WIDTH-1:0] [N-1:0][N-1:0]` | Result `N × N` matrix (`A_in × weights`) |
| `ready` | `output` | `1` | `(state == IDLE) && weight_loaded` |
| `busy` | `output` | `1` | `(state != IDLE)` |
| `done` | `output` | `1` | 1-cycle completion pulse when final row drains to `IDLE` |

---

## 4. Control Protocol & Timing

### FSM States
1. **`IDLE`**:
   - Waits for `load_weights` and/or `start`.
   - `load_weights_int = load_weights && (state == IDLE)` sets `weight_loaded <= 1` and updates `weight_reg` in every PE.
   - `start` is ignored unless `ready == 1` (`weight_loaded == 1` and `state == IDLE`).
   - On `start && ready`: latches `A_in` into `A_mem`, clears `C_out` to `0`, sets `row_idx <= 0`, and enters `LOAD_ROW`.
   - If `load_weights` and `start` are asserted together when `weight_loaded == 1`, the new weights load and computation uses those new weights. If `weight_loaded == 0`, weights load first and `start` is ignored until the next cycle when `ready == 1`.
2. **`LOAD_ROW`** (`1` cycle per row):
   - Copies `A_mem[row_idx][0..N-1]` into `A_hold[0..N-1]`, resets `cycle_idx <= 0`, and transitions to `FEED`.
3. **`FEED`** (`N` cycles per row):
   - `cycle_idx` increments from `0` to `N - 1`. On cycle `k`, `act_valid[k][0]` pulses for `1` cycle. Transitions to `DRAIN` after `cycle_idx == N - 1`.
4. **`DRAIN`** (`N` cycles per row):
   - Captures `psum_data[N][j]` into `C_out[row_idx][j]` whenever `psum_valid[N][j]` is high (`j = 0 .. N-1`).
   - Once `psum_valid[N][N-1]` is observed:
     - If `row_idx < N - 1`: increments `row_idx` and returns to `LOAD_ROW`.
     - If `row_idx == N - 1`: returns to `IDLE` and pulses `done <= 1'b1` for 1 cycle.

### Latency
- Per row: `1 (LOAD_ROW) + N (FEED) + N (DRAIN) = 2N + 1` clock cycles.
- Total compute cycles after the clock edge sampling `start && ready`:
  $$\text{Cycles} = N \cdot (2N + 1)$$
- For `N = 4`: `4 × (8 + 1) = 36` clock cycles (`done` rises on cycle 36 after entering `LOAD_ROW`).
- Zero-bubble back-to-back operation is supported: asserting `start` (with or without `load_weights`) on the exact cycle `done == 1` immediately starts the next matrix multiply on the following clock edge.

---

## 5. Numeric Ranges & Constraints

- **Signed arithmetic:** Inputs use signed two's complement in `[-2^(DATA_WIDTH-1), 2^(DATA_WIDTH-1) - 1]` (e.g., `[-128, 127]` for `DATA_WIDTH = 8`).
- **Output range & overflow threshold:** `C_out` is `4 * DATA_WIDTH` bits signed (`[-2^(4*DATA_WIDTH - 1), 2^(4*DATA_WIDTH - 1) - 1]`). Each product can reach `2^(2*DATA_WIDTH - 2)` (when multiplying `MIN_NEG × MIN_NEG`), so accumulation stays overflow-free for all inputs as long as:
  $$N < 2^{2 \cdot \text{DATA\_WIDTH} + 1}$$
  - For `DATA_WIDTH = 8`: overflow-free up to `N = 131,071`.
  - For `DATA_WIDTH = 2` (`8`-bit signed `C_out`, max `+127`): exact at `N = 31` (`+124`), wraps at `N = 32` (`+128 → -128`).
- **Minimum size (`N >= 1`):** `N = 0` emits a runtime `$error("N must be atleast 1")` at `t = 0`. Always instantiate with `N >= 1`.

---

## 6. Running the Verification Suite

### Prerequisites
- **Icarus Verilog** (`iverilog` / `vvp`, tested with v13.0 supporting `-g2012`)
- **Python 3** (tested with Python 3.14)
- **Optional:** `vtest-cli` (for VCD toggle coverage & PE golden fuzzing) and **Yosys** (tested with v0.68+post for PE formal SAT proof)

### Run Commands

1. **Main `4×4` (`DATA_WIDTH=8`) Directed, Adversarial & Random Stress Testbench:**
   ```bash
   iverilog -g2012 -Wall -o /tmp/sa_tb.vvp RTL_files/pe.sv RTL_files/systolic_array.sv TB_files/systolic_array_tb.sv
   vvp /tmp/sa_tb.vvp
   ```
   Expected: `[PASS] systolic_array_tb: 81/81 test groups passed with 0 errors`

2. **Parameterized & Non-Power-of-2 Scaling Testbench (`N=1, 2, 3, 5`):**
   ```bash
   iverilog -g2012 -Wall -o /tmp/sa_param_tb.vvp RTL_files/pe.sv RTL_files/systolic_array.sv TB_files/systolic_array_param_tb.sv
   vvp /tmp/sa_param_tb.vvp
   ```
   Expected: `[PASS] systolic_array_param_tb: N=1(18), N=2(18), N=3(18), N=5(18) checks passed`

3. **Large-Grid Scaling Testbench (`8×8` & `16×16`, `DATA_WIDTH=8`):**
   ```bash
   iverilog -g2012 -Wall -o /tmp/sa_scale.vvp RTL_files/pe.sv RTL_files/systolic_array.sv TB_files/systolic_array_scale_tb.sv
   vvp /tmp/sa_scale.vvp
   ```
   Expected: `[PASS] systolic_array_scale_tb: 8x8 (8 checks, 136 cyc/run) and 16x16 (8 checks, 528 cyc/run) passed with 0 errors`

4. **Edge-Case, Overflow Boundary & Real-Input Testbench:**
   ```bash
   iverilog -g2012 -Wall -o /tmp/sa_edge.vvp RTL_files/pe.sv RTL_files/systolic_array.sv TB_files/systolic_array_edge_tb.sv
   vvp /tmp/sa_edge.vvp
   ```
   Expected: `[PASS] systolic_array_edge_tb: all 12 edge/overflow/real-input checks passed`

5. **Processing Element (`pe`) Unit Testbench:**
   ```bash
   iverilog -g2012 -Wall -o /tmp/pe_tb.vvp RTL_files/pe.sv TB_files/pe_tb.sv
   vvp /tmp/pe_tb.vvp
   ```
   Expected: `[PASS] pe_tb completed 602 checks with 0 errors`

6. **Python Golden Reference Self-Check (`systolic_array`):**
   ```bash
   python3 TB_files/systolic_array_golden.py
   ```
   Expected: `systolic_array_golden.py self-check passed.`

7. **Coverage, Fuzzing, & Formal Proof (via `vtest` & `yosys`):**
   ```bash
   # PE toggle coverage (>= 80% gate)
   vtest run RTL_files/pe.sv TB_files/pe_tb.sv --cov --min-cov 80

   # PE Python golden co-sim (2,000 vectors)
   vtest fuzz RTL_files/pe.sv --golden TB_files/pe_golden.py -n 2000 --seed 101 --cov

   # Analyze VCD generated by systolic_array_tb.sv
   vtest cov systolic_array_tb.vcd

   # Yosys formal BMC depth-12 proof on PE
   yosys -p "read_verilog -sv TB_files/pe_formal.sv; prep -top pe_formal; flatten; async2sync; select pe_formal; sat -prove-asserts -set-assumes -seq 12 -verify"
   ```

---

## 7. Worked Example (Simulated INT8 Output)

Running `Linear_Projection_INT8` in `TB_files/systolic_array_edge_tb.sv` (`DATA_WIDTH=8, N=4`) with:

**`A_in`:**
```text
[  12,  -5,  20,   8 ]
[ -30,  14,  -7,  11 ]
[   0,  45, -18,   3 ]
[  64, -32,  16,  -4 ]
```

**`weights`:**
```text
[  2, -1,  4,  0 ]
[  3,  5, -2,  1 ]
[ -1,  2,  3, -4 ]
[  4,  0, -1,  2 ]
```

Produces **`C_out`** in `36` clock cycles (`done = 1, busy = 0, ready = 1`):
```text
[  21,    3,  110, -69 ]
[  33,   86, -180,  64 ]
[ 165,  189, -147, 123 ]
[   0, -192,  372,-104 ]
```

---

## 8. Clock Cycle & Scaling Comparison (Up to `1024 × 1024`)

Multiplying two `N × N` matrices requires **$N^3$ total MAC operations**. A conventional scalar or single-MAC processor must execute all $N^3$ operations sequentially (plus memory/loop overhead), whereas a systolic array reuses activations across `N` columns in parallel to slash cycle count from **$O(N^3)$** down to **$O(N^2)$** in this row-by-row FSM (and **$O(N)$** in a continuously streamed array).

### Cycle Count Comparison (`N = 4` to `N = 1024`)

| Matrix Size (`N × N`) | Total MAC Ops ($N^3$) | Scalar CPU (~4–6 cyc/MAC, est.) | Ideal 1-MAC Unit ($N^3$ cyc) | **This Systolic Array** ($N(2N+1)$ cyc, $N^2$ PEs) | Speedup vs 1-MAC | Fully Streamed Systolic ($3N - 1$ cyc, $O(N)$) |
|---:|---:|---:|---:|---:|---:|---:|
| **`4 × 4`** *(verified)* | `64` | `~256 – 384` | `64` | **`36`** (`16` PEs) | **`1.78×`** | `11` |
| **`8 × 8`** *(verified)* | `512` | `~2,048 – 3,072` | `512` | **`136`** (`64` PEs) | **`3.76×`** | `23` |
| **`16 × 16`** *(verified)* | `4,096` | `~16K – 25K` | `4,096` | **`528`** (`256` PEs) | **`7.76×`** | `47` |
| **`32 × 32`** | `32,768` | `~131K – 197K` | `32,768` | **`2,080`** (`1,024` PEs) | **`15.75×`** | `95` |
| **`64 × 64`** | `262,144` | `~1.05M – 1.57M` | `262,144` | **`8,256`** (`4,096` PEs) | **`31.75×`** | `191` |
| **`128 × 128`** | `2,097,152` | `~8.4M – 12.6M` | `2,097,152` | **`32,896`** (`16,384` PEs) | **`63.75×`** | `383` |
| **`256 × 256`** | `16,777,216` | `~67M – 101M` | `16,777,216` | **`131,328`** (`65,536` PEs) | **`127.75×`** | `767` |
| **`512 × 512`** | `134,217,728` | `~537M – 805M` | `134,217,728` | **`524,800`** (`262,144` PEs) | **`255.75×`** | `1,535` |
| **`1024 × 1024`** | `1,073,741,824` | `~4.3B – 6.4B` | `1,073,741,824` | **`2,098,176`** (`1,048,576` PEs) | **`511.75×`** | `3,071` |

### Why the Difference Grows with `N`
- **At `4 × 4`:** An ideal 1-MAC unit takes `64` cycles vs `36` cycles here (**`1.78×`** faster).
- **At `1024 × 1024`:** An ideal 1-MAC unit needs **1.07 billion cycles** (and a scalar CPU needs **~4.3–6.4 billion cycles**), while a `1024 × 1024` configuration of this systolic array finishes in **~2.10 million cycles** — **`511.75×` fewer clock cycles**.
- **Speedup scaling (`~N / 2`):**
  $$\text{Speedup} = \frac{N^3}{N(2N + 1)} = \frac{N^2}{2N + 1} \approx \frac{N}{2}$$
  Because this RTL processes one row of `A` at a time (`1 LOAD_ROW + N FEED + N DRAIN`), each row takes `2N + 1` cycles instead of `N^2` cycles. Overlapping rows with continuous streaming (`3N - 1` cycles) pushes speedup further to `~N^2 / 3` (`~349,639×` vs 1-MAC at `N = 1024`).
- **Practical Hardware Tiling Note for `1024 × 1024`:** A single monolithic `1024 × 1024` array would require `1,048,576` physical PEs, which exceeds typical FPGA/ASIC budgets. In real accelerators, large matrices like `1024 × 1024` are tiled onto a smaller physical array such as `16 × 16` (`256` PEs): `(1024 / 16)^3 = 262,144` block multiplies × `528` cycles/block = `138,412,032` cycles — still **`7.76×` faster** than a 1-MAC unit while fitting in `256` PEs.

---

## 9. Synthesis & Tool Compatibility Notes

- **Icarus Verilog (`iverilog -g2012`)**: Compiles and simulates both `pe.sv` and `systolic_array.sv` cleanly.
- **Yosys `read_verilog -sv`**: Supports `pe.sv` (and `TB_files/pe_formal.sv`), but Yosys's built-in Verilog frontend does not parse SystemVerilog unpacked 2D array ports (`input logic signed [DATA_WIDTH-1:0] A_in [N-1:0][N-1:0]`) in `systolic_array.sv`. If synthesizing `systolic_array.sv` with open-source Yosys, wrap or flatten the `N × N` matrix ports to 1D packed vectors or use a SystemVerilog frontend plugin (such as `yosys-slang`).
