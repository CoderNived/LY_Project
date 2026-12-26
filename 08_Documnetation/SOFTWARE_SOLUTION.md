# SOFTWARE SOLUTION: How We Solve the Simulation-Software Problem

**Project:** MathWorks Challenge Project #192 — BeiDou 64-ary LDPC(96,48) encoder/decoder
**Deliverable covered here:** the MATLAB simulation software (Deliverable 1 of 3; the other two are `RESEARCH_PAPER.md` and `FPGA_RTL_DESIGN.md`)
**Related documents:** `PRD_v2` (requirements), `ARCHITECTURE.md` (structure)
**Status:** Draft v1.0

---

## 1. The Issue

### 1.1 Problem statement

There is no readily available, verified MATLAB implementation of the BeiDou 64-ary LDPC(96,48) encoder and soft-decision decoder, so it is hard to measure, and improve, how reliably navigation messages are recovered at low signal-to-noise ratio.

### 1.2 Sub-issues we must solve

| ID | Sub-issue | Why it is hard |
|----|-----------|----------------|
| S1 | **Ambiguous conventions.** CRC details, bit-to-symbol order, BPSK mapping, parity placement | A single wrong convention makes the encoder fail the reference vectors, and the cause is not obvious |
| S2 | **No tool support.** Communications Toolbox LDPC functions are binary | The H matrix has GF(64) entries; encoding and decoding must be written from scratch |
| S3 | **Decoder complexity.** Messages are 64-entry vectors, not single LLRs | A naive implementation is slow and error-prone |
| S4 | **Statistical credibility.** Low error rates need many frames | Slow code means noisy curves and unconvincing results |
| S5 | **Correctness confidence.** Iterative decoders can look right while being subtly wrong | Bugs hide as a small performance loss rather than a crash |
| S6 | **Hardware readiness.** The same software must become the golden model for the FPGA | Floating-point, loop-heavy code cannot be checked bit-for-bit against RTL |

---

## 2. Solution Overview

Build a layered MATLAB package in which every layer is validated on its own, the decoder is developed in **two stages** (a slow dense reference, then the truncated EMS target), and a **fixed-point mode with vector export** is built in from the start.

```
ICD ─► conventions + reference vectors ─► GF(64) ─► code (H, encoder) ─► frame + CRC
                                                              │
                                  PHY: BPSK, AWGN, LLR ◄──────┘
                                       │
                          dense decoder (oracle) ─► EMS decoder ─► fixed-point EMS
                                       │                                   │
                              Monte Carlo engine ─► BER/FER ─► figures     └─► vectors for RTL
```

### 2.1 How each sub-issue is solved

| Sub-issue | Solution | Evidence it is solved |
|-----------|----------|-----------------------|
| S1 | Record every convention in `docs/decisions.md`; run a **convention-search harness** against the ICD reference vector (Section 3.1) | Encoder output equals the ICD vector exactly |
| S2 | Write GF(64) tables, Gauss-Jordan elimination over GF(64), and the decoder ourselves; use `gf(x,6,67)` only to cross-check | Tables match `gf` for all 64 × 64 operand pairs; H·cᵀ = 0 |
| S3 | Stage the decoder: dense v1 first (simple, vectorized), truncated EMS v2 next, optimized v3 last | v2 agrees with v1 within the expected gap; v3 identical to v2 |
| S4 | Batch-vectorized decoding, `parfor` across SNR points, adaptive stopping at 100 frame errors, deterministic seeding | 95% confidence intervals reported on every point |
| S5 | Layered testing: unit tests, noiseless decode, injected-error tests, dense-versus-EMS comparison, uncoded-BPSK check against theory | All tests pass in `buildtool`; E0 matches the Q-function curve |
| S6 | Integer-only fixed-point decoder mode, deterministic tie-breaking, and an export function that writes test vectors | Fixed-point FER within a small loss of floating point; vectors load in an RTL testbench |

---

## 3. Technical Approach

### 3.1 Step 0: Extract the ICD facts and settle the conventions

Read ICD Sections 6.2.2.2–6.2.2.4 and the Annex. Produce `docs/icd_notes.md` containing:

- the H matrix (rows, columns, GF values) as a data file in `data/`,
- the frame layout and field widths,
- the CRC-24 polynomial, initial value and bit order,
- the encoding procedure and the reference vectors,
- the EMS description, if any, and any quoted parameter values,
- any reference BER/FER results.

**Convention-search harness.** Some conventions are easy to misread. Write a small script that tries the plausible variants against the ICD reference vector and reports which combination reproduces it:

| Convention | Variants to try |
|---|---|
| Bit grouping into 6-bit symbols | MSB-first / LSB-first |
| Symbol integer value ↔ polynomial | direct / bit-reversed |
| Parity placement in the codeword | after information symbols / before / interleaved per ICD |
| CRC bit order and init value | per ICD options |
| BPSK mapping | 0 → +1 / 0 → −1 |

The variants that reproduce the reference vector exactly are recorded as decisions. This turns "is my encoder wrong?" into a mechanical check.

### 3.2 GF(2⁶) arithmetic (`+gf`)

- Primitive polynomial p(x) = 1 + x + x⁶, integer **67**. Elements are integers 0–63. Addition is `bitxor`.
- Generate the antilog table by repeated multiplication by α = 2, reducing with the polynomial whenever bit 6 becomes set:

```matlab
alog = zeros(1,63,'uint8');  x = 1;
for k = 0:62
    alog(k+1) = x;
    x = bitshift(x,1);
    if bitand(x,64), x = bitxor(x,67); end   % reduce modulo p(x)
end
lg = zeros(1,64,'uint8');  lg(double(alog)+1) = 0:62;   % log table
```

- Multiplication: `0` if either operand is 0, else `alog(mod(lg(a)+lg(b),63)+1)`. Precompute a 64 × 64 `mulTab`, an inverse table `invTab`, and an XOR index matrix `xorIdx(a+1,s+1) = bitxor(a,s)+1`.
- Test: compare every table entry with `gf(x,6,67)` and check α⁶ = 1 + α (integer 3).

### 3.3 Code definition (`+code`)

- Load H (48 × 96) into sparse triplets (row, column, value). Check dimensions and the row and column weights against the ICD.
- Build adjacency: for each check node, the list of connected variable nodes and edge coefficients; for each variable node, its edge IDs. Store them in flat arrays (`chkPtr`, `chkVar`, `chkCoef`, `varEdges`) so the decoder uses fixed-size arrays.

### 3.4 Encoder

1. Arrange H as [H₁ | H₂] with H₂ (48 × 48) invertible, applying a column permutation if needed and recording it.
2. Invert H₂ once by Gauss-Jordan elimination over GF(64): row swap for a nonzero pivot, scale the row by the pivot's inverse, XOR scaled copies of it from the other rows.
3. Parity = H₂⁻¹ · H₁ · m (no sign change in characteristic 2). Store the product as a generator-style matrix and encode a batch of frames with one GF matrix-vector multiply.
4. Order the output symbols as the ICD specifies.

**Acceptance:** exact match with the ICD vector; H·cᵀ = 0 for 10⁴ random messages.

### 3.5 Frame and CRC (`+frame`)

Build PRN (6) + MesType (6) + SOW (18) + data (234) + CRC (24) = 288 bits; use `comm.CRCGenerator` / `comm.CRCDetector` with the ICD polynomial; group into 48 symbols. The preamble is added for transmission only and never counted in error statistics.

### 3.6 Physical layer and soft inputs (`+phy`)

- BPSK, unit symbol energy. AWGN with σ² = 1 / (2·R·10^(Eb/N0/10)), R = 1/2.
- Bit LLR = 2y/σ² (positive favors bit 0).
- Symbol cost for symbol s is the sum of the LLRs of the bits that equal 1 in s, normalized so the best symbol has cost 0. Vectorized:

```matlab
Bm   = double(dec2bin(0:63) - '0');       % 64 x 6 bit patterns (match the ICD bit order)
cost = Bm * llr6;                         % llr6: 6 x N  -> cost: 64 x N
cost = cost - min(cost,[],1);             % lower = more likely
```

- **Sanity gate (E0):** run uncoded BPSK and compare with the theoretical BER. Do not trust any coded result until this matches.

### 3.7 Dense decoder (v1, the oracle)

Messages are full 64-entry cost vectors. The pieces:

- **Edge permutation.** A check enforces Σ h·x = 0. Define y = h·x on each edge. A message about x becomes a message about y by re-indexing: `costY(y) = costX(h⁻¹ · y)`, done with `mulTab` and `invTab`.
- **Elementary step** (combining two messages whose symbols must XOR to the third):

```matlab
out = min( A(:) + B(xorIdx), [], 1 );     % out(s) = min over a of A(a) + B(a XOR s)
```

- **Check-node update.** For a check of degree d, run a forward pass F₁ = Q₁, F_k = ES(F_{k−1}, Q_k), a backward pass B_d = Q_d, B_k = ES(B_{k+1}, Q_k), then the output toward edge k is ES(F_{k−1}, B_{k+1}); permute back with h⁻¹. This is about 3d elementary steps per check instead of d².
- **Variable-node update.** `Q(v→c) = L(v) + Σ R(c'→v)` over c' ≠ c, then normalize to minimum 0.
- **Decision and stopping.** Take the lowest-cost symbol per variable node, compute the syndrome, and stop at zero or at `maxIter`.

### 3.8 EMS decoder (v2, the target)

Keep only the n_m lowest-cost entries of each message, as sorted (symbol, cost) pairs.

| Design point | Choice to start with | Where it is decided |
|---|---|---|
| Truncation length n_m | 16 (sweep 8–64) | Experiment E3 |
| Cost of unlisted symbols | Last kept cost plus an offset δ | Literature / ICD; sweep in E5 |
| Elementary step on truncated lists | Combine the n_m × n_m candidates, keep the best n_m distinct symbols (merge duplicates by minimum cost) | Reference algorithm |
| Normalization | Subtract the best cost after every node update | Fixed |
| Tie-breaking | Equal costs ordered by symbol value, always | **Fixed now**, so the hardware can match bit for bit |
| Early stop | Syndrome check each iteration | Fixed |

The dense decoder checks this one: v2 with n_m = 64 should behave like v1, and smaller n_m should degrade gracefully.

### 3.9 Fixed-point mode and RTL hooks (v2 → hardware)

Add a configuration switch `cfg.fx.enable` with `cfg.fx.llrBits`, `cfg.fx.costBits` and saturation. In this mode all arithmetic is integer and saturating, and `nbldpc.export.vectors(...)` writes, for a chosen set of frames: the quantized input LLRs, the expected decoded symbols, the iteration count, and optionally per-iteration messages. These files are the contract with `FPGA_RTL_DESIGN.md`.

### 3.10 Simulation engine (`+sim`)

- Process frames in batches (default 256), vectorized across the batch dimension.
- Stop each SNR point at 100 frame errors or the frame cap, checked between batches.
- Derive each batch seed from (base seed, SNR index, batch index) so serial and `parfor` runs match exactly.
- Record BER (information bits only), FER, CRC failures and average iterations, and save every result with its config, seed, git hash and MATLAB version.

### 3.11 Optimization (advanced)

1. Profile first (`profile on`), identify hotspots, and record the baseline.
2. Replace `gf` objects with table lookups, pre-allocate, use `single` and `uint8`, and vectorize across frames.
3. Parallelize across SNR points or batches.
4. Optionally generate a MEX file with MATLAB Coder from the fixed-size decoder.
5. After every change, re-run the equivalence tests against v2. Report timings next to the toolbox binary LDPC decoder, noting that the codes differ.

### 3.12 Other BeiDou message lengths (advanced)

Because code parameters live in the config struct and H is data, a second code needs only its H matrix, its field/polynomial settings and its frame layout. Verify it with the same encoder, syndrome and error-injection tests.

---

## 4. Validation Matrix

| # | Test | Pass condition |
|---|------|----------------|
| 1 | GF tables versus `gf` | All entries identical |
| 2 | H dimensions and weights versus ICD | Match |
| 3 | Encoder versus ICD vector | Exact |
| 4 | Syndrome on random codewords | Always zero |
| 5 | CRC corruption | Every single-bit error detected |
| 6 | Symbol cost versus brute force | Match to tolerance |
| 7 | Uncoded BPSK versus theory (E0) | Curves agree |
| 8 | Noiseless decode | Zero errors in one iteration |
| 9 | Injected symbol errors at high SNR | Corrected within the code's capability |
| 10 | EMS (n_m = 64) versus dense | Same decisions |
| 11 | EMS versus dense at small n_m | Small, documented gap |
| 12 | Fixed-point versus floating point | Small, documented FER loss |
| 13 | Serial versus `parfor` run | Identical results |
| 14 | Full BER/FER versus reference | Within the target gap |

---

## 5. Schedule (weeks 1–8)

| Week | Work | Exit criterion |
|------|------|----------------|
| 1 | Register; read the ICD; write `icd_notes.md`; collect H and vectors | Open items list closed or tracked |
| 2 | GF layer, H loader, adjacency; start the encoder | Tests 1–2 pass |
| 3 | Encoder, frame, CRC; convention search | Tests 3–5 pass |
| 4 | PHY chain, E0 sanity check; start dense decoder | Tests 6–7 pass |
| 5 | Dense decoder complete; first BER curve | Tests 8–9 pass |
| 6 | EMS decoder and E2–E4 | Tests 10–11 pass |
| 7 | Fixed-point mode, vector export, profiling | Test 12 pass; vectors written |
| 8 | Docs, `run_all.m`, report, MathWorks submission | Clean-checkout reproduction works |

Weeks overlap slightly with the fixed-point model that feeds the FPGA stage.

---

## 6. Deliverables

- MATLAB package (`+nbldpc`) with tests and `buildfile.m`
- `run_all.m` that regenerates every result and figure
- Saved results with metadata, and generated figures
- Exported test vectors for the RTL testbench
- Profiling report and speed comparison
- README and short technical report
- Completed MathWorks registration and submission forms

## 7. Risks and Mitigations

| Risk | Mitigation |
|------|-----------|
| Conventions misread | Convention-search harness; early vector test |
| EMS bug hidden as a small loss | Dense oracle and n_m = 64 equivalence test |
| Performance worse than the reference | Check LLR scaling and Eb/N0 conversion first, then n_m, iterations and offset |
| Simulation too slow | Batching, `parfor`, adaptive stopping, MEX |
| Reference curves unavailable | Use the ICD, published work and your own dense decoder; state exactly what the comparison is |

## 8. Definition of Done

The software is done when: all tests in Section 4 pass from a clean checkout, `run_all.m` reproduces every figure, the encoder matches the ICD vector exactly, the BER/FER curves are produced with confidence intervals, the fixed-point model and exported vectors exist for the hardware stage, and the MathWorks submission has been made.
