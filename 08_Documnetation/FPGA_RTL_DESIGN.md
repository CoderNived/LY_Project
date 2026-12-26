# FPGA AND RTL DESIGN: How We Solve the Hardware Problem

**Project:** MathWorks Challenge Project #192 — BeiDou 64-ary LDPC(96,48) encoder/decoder
**Deliverable covered here:** FPGA and RTL design of the simulated decoder — Deliverable 3 of 3
**Related documents:** `SOFTWARE_SOLUTION.md` (provides the golden model and vectors), `RESEARCH_PAPER.md` (consumes the results)
**Status:** Draft v1.0

> **Scope note.** FPGA/RTL was out of scope in `PRD_v2`. This document extends the project. The MathWorks challenge itself needs only the MATLAB software, so finish and submit that first. Numbers in this document that depend on the ICD (edge count, row/column weights, symbol rate) are written as symbols and must be filled in from the BeiDou ICD.

---

## 1. The Issue

### 1.1 Problem statement

The decoder exists only as MATLAB code. To show that it can run in real hardware, and to measure its cost, we need a synthesizable RTL design that produces exactly the same decisions as the software model, together with implementation results (resources, timing, latency, power).

### 1.2 Sub-issues

| ID | Sub-issue | Why it is hard |
|----|-----------|----------------|
| F1 | **Software is not hardware-ready.** Floating point, dynamic sorting, big loops | Needs a bit-accurate fixed-point model first |
| F2 | **Non-binary check-node processing is expensive.** Sorted message lists, elementary steps, GF arithmetic | Naive translation uses too much area and logic depth |
| F3 | **Memory.** Messages are lists of (symbol, cost) pairs per edge | Block RAM budget and access patterns must be planned |
| F4 | **Verification.** An iterative decoder with sorting and ties is easy to get subtly wrong | A mismatch with software must be traceable to a module and an iteration |
| F5 | **Architecture choice.** Fully parallel, partially parallel or serial | Wrong choice wastes area or misses the timing budget |
| F6 | **Credible results.** Resource and timing numbers must be real | Needs a real implementation flow, not estimates |

---

## 2. Solution Overview

Use a **software–hardware co-design flow** in which MATLAB is always the reference:

```
 MATLAB float decoder (E2–E5)
          │  freeze parameters (n_m, iterations, LLR and cost widths)
          ▼
 MATLAB bit-accurate fixed-point decoder  ──► test vectors (hex) + per-iteration dumps
          │                                              │
          ▼                                              ▼
 RTL (SystemVerilog) ──► simulation testbench ──► compare bit-for-bit
          │
          ▼
 Synthesis + place and route (Vivado or vendor tool) ──► resources, fmax, power
          │
          ▼
 Optional: board demo (FPGA-in-the-loop) ──► BER measured on hardware
```

| Sub-issue | How we solve it |
|-----------|-----------------|
| F1 | Build the integer-only fixed-point decoder in MATLAB and make it the contract (Section 4) |
| F2 | Use the forward-backward check-node structure, a small number of shared elementary-step units, and a simplified candidate search (Section 5.4) |
| F3 | Size memories from formulas using the code's edge count, store only what is needed, map to block RAM (Section 5.6) |
| F4 | Module-level and top-level bit-exact checks against exported vectors, plus corner cases (Section 7) |
| F5 | Pick an architecture from the actual throughput requirement; GNSS navigation data is low-rate, so start with a compact, mostly serial design (Section 5.2) |
| F6 | Run the real vendor flow and report post-implementation numbers (Section 8) |

---

## 3. Requirements

### 3.1 Functional

| ID | Requirement | Priority |
|----|-------------|----------|
| HR-1 | Accept quantized bit LLRs for one 96-symbol (576-bit) codeword | P0 |
| HR-2 | Output 48 decoded information symbols (288 bits) | P0 |
| HR-3 | Output status: converged flag, iteration count, syndrome-valid flag | P0 |
| HR-4 | Decisions identical to the MATLAB fixed-point model for every test frame | P0 |
| HR-5 | Early termination when the syndrome is zero | P0 |
| HR-6 | Configurable maximum iterations (register or parameter) | P1 |
| HR-7 | CRC-24 check on the decoded frame (separate small module) | P1 |
| HR-8 | Parameterized (n_m, widths) so design-space exploration needs only parameter changes | P1 |
| HR-9 | Optional bit-LLR input interface over AXI-Stream, plus a UART/Ethernet wrapper for a board demo | P2 |

### 3.2 Non-functional

| Category | Requirement |
|----------|-------------|
| Throughput | At least the frame rate required by the ICD; **compute the required cycles per frame from the ICD frame rate and the target clock**, and keep a safety margin |
| Area | Fit comfortably on a low-cost FPGA (target family chosen in Section 8.1); report the footprint |
| Timing | Meet a modest clock target without heroic pipelining |
| Power | Report an activity-based estimate, not just the vectorless default |
| Maintainability | Parameterized, lint-clean RTL with a documented interface and a regression script |

---

## 4. Fixed-Point Model (the Contract)

### 4.1 Parameters to freeze (from the software experiments)

| Parameter | Meaning | Decided by |
|-----------|---------|-----------|
| `W_LLR` | Bit width of input bit LLRs | E7 |
| `W_COST` | Bit width of message costs (with saturation) | E7 |
| `NM` | Message list length n_m | E3 |
| `MAX_ITER` | Maximum iterations | E4 |
| `OFFSET` | Correction offset / default cost increment | E5 |

### 4.2 Rules the model and the RTL must share

1. All arithmetic is integer and **saturating**.
2. Messages are sorted ascending by cost; **ties are broken by symbol value** (smaller first). This rule is fixed in the MATLAB model before RTL starts.
3. Duplicate symbols produced by an elementary step are merged by keeping the lower cost.
4. After every node update, costs are normalized by subtracting the best (first) entry.
5. Symbols not in a list are treated as costing the last kept cost plus `OFFSET`.
6. The stopping rule is a zero syndrome after each full iteration, or `MAX_ITER`.
7. The schedule (flooding) and the order of operations are fixed and documented.

### 4.3 Deliverables from the software side

- `nbldpc.decoder.emsFixed(code, llrInt, cfg)` — integer-only decoder.
- `nbldpc.export.vectors(...)` — writes, per frame: input LLRs, expected output symbols, iteration count, and optionally per-iteration messages, as hex or text files.
- A report showing the fixed-point FER loss versus floating point.

**Exit criterion for this stage:** the fixed-point model matches the floating-point decoder within a small, documented FER loss, and the vector files load without manual editing.

---

## 5. RTL Architecture

### 5.1 Block diagram

```
             bit LLRs (AXI-Stream or simple valid/ready)
                          │
                 ┌────────▼─────────┐
                 │  llr_frontend    │  6 bit-LLRs → symbol costs → top-NM list per variable node
                 └────────┬─────────┘
                          │ initial messages
        ┌─────────────────▼──────────────────┐
        │            message memory           │  BRAM: per-edge (symbol, cost) lists
        └───────┬───────────────────▲─────────┘
                │                   │
        ┌───────▼────────┐  ┌───────┴────────┐
        │  check_node    │  │  var_node      │
        │  fwd/bwd + ES  │  │  accumulate +  │
        │  units         │  │  sort/truncate │
        └───────┬────────┘  └───────▲────────┘
                │  gf_edge_perm (constant GF multipliers)
                └───────────────────┘
                          │
                 ┌────────▼─────────┐        ┌────────────┐
                 │ syndrome_check   │───────►│ control FSM│──► status, done
                 └────────┬─────────┘        └────────────┘
                          ▼
                 hard decisions → 48 info symbols → (optional) crc24_check
```

### 5.2 Architecture decision: parallelism and schedule

| Option | Description | Cost | When it makes sense |
|--------|-------------|------|---------------------|
| Fully parallel | One processor per node | Large area, very high throughput | Never needed for a low-rate navigation message |
| Partially parallel | A few node processors time-shared | Medium | If the serial design misses the frame budget |
| **Serial (starting point)** | One check-node unit and one variable-node unit, processed in sequence | Smallest | Navigation messages have a low data rate (**confirm the frame period in the ICD**) |

**Decision:** begin with the compact serial architecture and a **flooding schedule** (all variable-to-check updates, then all check-to-variable updates), then measure the cycle count. Add parallelism only if the cycle count exceeds the frame-period budget, or to report an area–latency trade-off in the paper.

**Budget calculation (to fill in from the ICD):**

```
cycles_per_frame_available = clock_frequency * frame_period
cycles_per_frame_needed    = iterations * (cycles_per_CN_phase + cycles_per_VN_phase) + overhead
```

Require `needed ≤ available` with margin.

### 5.3 Module list

| Module | Function | Notes |
|--------|----------|-------|
| `gf_const_mult` | Multiply by a fixed GF(64) constant | Each constant is a fixed 6 × 6 binary linear map, so it is a few XOR gates; no ROM needed |
| `gf_add` | Add two GF symbols | A 6-bit XOR |
| `llr_frontend` | Compute 64 symbol costs from six bit LLRs, select the best `NM` | Costs are sums of the selected LLRs; one sort per variable node per frame |
| `msg_mem` | Message storage | Block RAM, one list per edge |
| `elem_step` | Elementary step on two sorted lists | See 5.4 |
| `check_node` | Forward-backward over a check's edges | Uses shared `elem_step` units |
| `var_node` | Sum of channel cost and incoming messages, normalize, truncate | See 5.5 |
| `syndrome_check` | Compute H·ĉᵀ over GF(64) | Constant multipliers and XOR trees; row structure from H |
| `crc24_check` | CRC over the decoded 288 bits | Small LFSR; polynomial from the ICD |
| `ctrl_fsm` | Sequencing, iteration counter, early stop | Documented state diagram |
| `top` | Interfaces and status | Parameterized |

### 5.4 Check-node processing

**Dataflow.** For a check of degree *d* with edge messages Q₁…Q_d (each sorted, `NM` entries), after permuting each into the y-domain by the edge coefficient:

```
forward:   F1 = Q1;      Fk = ES(F(k-1), Qk)      for k = 2..d-1
backward:  Bd = Qd;      Bk = ES(B(k+1), Qk)      for k = d-1..2
outputs:   R1 = B2;      Rd = F(d-1);             Rk = ES(F(k-1), B(k+1))  for 1<k<d
```

then permute each Rk back with the inverse coefficient. This is about 3d elementary steps per check, instead of d².

**Elementary step `ES(A, B)`.** Inputs: two lists of `NM` (symbol, cost) pairs, sorted ascending. Output: the `NM` lowest-cost distinct symbols from the candidates `(a_i XOR b_j, cost_a_i + cost_b_j)`.

| Implementation | Idea | Trade-off |
|----------------|------|-----------|
| **Reference (first RTL)** | Generate all `NM × NM` sums, keep the best `NM` per symbol using a 64-entry scratch array indexed by symbol, then sort | Simple and easy to verify; more cycles, a 64-entry array |
| **Optimized (later)** | Exploit that both lists are sorted: the best candidates lie near the corner of the cost matrix, so examine only a small subset ("bubble check" style) | Much less logic; needs careful proof that results match the reference |

Build the reference version first, check it bit-exact against the model, then optimize and re-check. The optimized version is accepted only if it matches the reference on all test vectors, including adversarial tie cases.

### 5.5 Variable-node processing

- Use a 64-entry accumulator indexed by symbol, initialized from the channel cost.
- For each incoming message list, add its costs; for symbols not listed, add the default (last kept cost plus `OFFSET`).
- To produce the message toward a given check, subtract that check's own contribution (or accumulate leaving it out), normalize, then select the best `NM` by a sorter (insertion-style for a serial design).
- Hard decision for each variable node is the lowest-cost symbol of its full accumulated cost.

### 5.6 Memory sizing

Let `E` be the number of nonzero entries in H (read from the ICD matrix). Each message entry stores a 6-bit symbol and a `W_COST`-bit cost.

```
bits per message list        = NM * (6 + W_COST)
check→variable memory        = E * NM * (6 + W_COST)
variable→check memory        = E * NM * (6 + W_COST)    (can be avoided by recomputing)
channel storage              = 576 * W_LLR              (store bit LLRs, not 64-entry cost vectors)
```

*Illustrative example only (not the real code):* if E were 288, NM = 16 and W_COST = 6, one set of messages is 288 × 16 × 12 = 55,296 bits, which is a few block RAMs.

Two choices to cut memory:
1. **Store only the bit LLRs** for the channel input and recompute the symbol costs when needed (six adds), rather than storing 64 costs per variable node.
2. **Store only check→variable messages** and recompute the variable→check messages on the fly.

### 5.7 Control and interface

- **Input:** 576 bit LLRs of `W_LLR` bits, streamed or written to a small RAM, with `valid/ready` handshake.
- **Output:** 48 decoded symbols, `done`, `converged`, `iter_count`.
- FSM states, at minimum: `IDLE → LOAD → INIT → (CN_PHASE → VN_PHASE → CHECK)* → OUTPUT → IDLE`, with `CHECK` taking the early-exit branch when the syndrome is zero.
- Document every state, its entry condition and its cycle cost in `docs/fsm.md`.

---

## 6. Repository Layout

```
hw/
├── rtl/            gf_const_mult.sv  llr_frontend.sv  elem_step.sv  check_node.sv
│                   var_node.sv  msg_mem.sv  syndrome_check.sv  crc24_check.sv  ctrl_fsm.sv  top.sv
├── tb/             tb_gf.sv  tb_elem_step.sv  tb_check_node.sv  tb_var_node.sv  tb_top.sv
├── vectors/        exported from MATLAB (llr_in.hex, sym_out.hex, iter.hex, ...)
├── scripts/        run_sim.sh  run_regression.sh  synth.tcl  report.py
├── constraints/    clock and pin constraints
├── docs/           fsm.md  interfaces.md  memory_map.md  results.md
└── README.md
```

Constants that come from H (edge coefficients, adjacency) are **generated from the MATLAB data**, not typed by hand: a script emits a SystemVerilog package or ROM-initialization files from the same H file used by the software.

---

## 7. Verification Plan

### 7.1 Levels

| Level | What is checked | Reference |
|-------|-----------------|-----------|
| Unit | `gf_const_mult` for every constant and every input; `gf_add` | GF tables from MATLAB |
| Unit | `elem_step` on random and adversarial lists (ties, duplicates, saturation) | MATLAB fixed-point ES |
| Block | `check_node` for each check degree; `var_node` | MATLAB per-node results |
| Subsystem | One full iteration | Per-iteration dump |
| Top | Whole frame: decoded symbols, iteration count, status | Exported vectors |
| Statistical | Thousands of frames across SNR points: FER of RTL versus fixed-point model | Identical frame by frame |

### 7.2 Corner cases to include

- Noiseless frame; all-zero codeword; maximum-weight patterns.
- Maximum correctable errors; frames that must fail to converge (check `converged = 0` and the iteration limit).
- Saturated LLRs; equal-cost ties; lists containing duplicate symbols after an elementary step.
- Back-to-back frames and reset in the middle of a frame.

### 7.3 Pass criteria

- **Bit-exact match** on every frame in the vector set (decisions, iteration count, status).
- Zero mismatches over the full statistical run.
- Lint-clean RTL; no unintended latches; clean reset behavior.

### 7.4 Tooling and automation

- Simulator: Verilator with cocotb or a SystemVerilog testbench, or the vendor simulator (for example Vivado's xsim); a free simulator is enough.
- A regression script runs all levels and prints a pass/fail summary; hook it to CI where possible.
- When a mismatch occurs, dump per-iteration messages from both sides and find the first differing node and iteration.

---

## 8. Implementation, Measurement and Demo

### 8.1 Target platform

Pick a low-cost, widely available FPGA board whose vendor tools are free for your device (for example an AMD/Xilinx Artix-7 or Zynq board, or an Intel Cyclone board). **Check the current tool licensing and device support yourself.** If no board is available, report post-implementation results for the chosen part without a board demo.

### 8.2 Flow

1. Synthesize and implement with a modest clock constraint; iterate on timing only after function is verified.
2. Collect: LUTs, flip-flops, block RAM, DSP usage, maximum clock, and timing slack.
3. Measure **cycles per frame** and latency in simulation (including best, average and worst iteration counts).
4. Estimate power using switching activity from a real simulation (not only the vectorless estimate); compute **energy per frame**.
5. Repeat for a small design-space sweep (for example `NM` ∈ {8, 16, 32}, `W_COST` ∈ {5, 6, 7}) to produce area–performance trade-off data.

### 8.3 Optional board demo (FPGA-in-the-loop)

- Wrap the decoder with a UART or Ethernet interface, or use a Zynq PS-PL link.
- MATLAB sends quantized LLR frames, reads back the decoded symbols, and computes BER/FER on hardware.
- Compare against the fixed-point model; a perfect match completes the end-to-end story.

### 8.4 Results to report

| Metric | Source |
|--------|--------|
| LUT / FF / BRAM / DSP | Post-implementation report |
| Maximum clock | Timing report |
| Cycles and time per frame; latency | Simulation |
| Energy per frame | Activity-based power estimate |
| FER: RTL vs fixed-point vs floating | Statistical run |
| Area–performance trade-off | Design-space sweep |

These feed experiments H1–H5 in `RESEARCH_PAPER.md`.

---

## 9. Milestones

| ID | Milestone | Exit criterion | Est. time |
|----|-----------|----------------|-----------|
| H0 | Freeze parameters; fixed-point model and vector export | Fixed-point FER loss documented; vectors written | 2 weeks |
| H1 | Architecture spec: interfaces, FSM, memory map, cycle budget | Reviewed document in `hw/docs/` | 1 week |
| H2 | GF blocks, `llr_frontend`, syndrome check | Unit tests pass bit-exact | 1 week |
| H3 | `elem_step` and `check_node` (reference version) | Bit-exact on random and adversarial tests | 2 weeks |
| H4 | `var_node`, memory, control FSM, top level | One full frame decodes bit-exact | 2 weeks |
| H5 | Full regression across SNR points | Zero mismatches over the statistical run | 1 week |
| H6 | Synthesis, implementation, timing closure, power | Resource, timing and energy table | 1–2 weeks |
| H7 | Optimization (optimized `elem_step`, parallelism if needed) and design sweep | Re-verified bit-exact; trade-off data | 1–2 weeks |
| H8 | Optional board demo | BER measured on hardware matches the model | 1–2 weeks |

Roughly 11–14 weeks of hardware work in total; the first two weeks overlap with the end of the software stage. If time runs short, the fallback deliverable is **RTL verified in simulation plus post-implementation numbers**, with the board demo treated as a bonus.

---

## 10. Risks and Mitigations

| Risk | Impact | Mitigation |
|------|--------|-----------|
| Software–hardware mismatch from unfixed tie-breaking or normalization | Endless debugging | Fix and document all rules in Section 4.2 before writing RTL |
| Check node too large or slow | Misses area or timing | Reference version first; optimize later; share `elem_step` units |
| Memory larger than expected | Does not fit | Size from `E`; store bit LLRs only; recompute variable-to-check messages |
| Optimized elementary step changes results subtly | Silent performance loss | Accept it only if bit-exact against the reference on all vectors |
| Fixed-point loss too large | Hardware looks poor | Increase widths; study the trade-off in E7 and H7 |
| Tool or licensing issues | Delays | Confirm tools and device support in H1; use a free simulator |
| Schedule slip | Paper misses its deadline | Treat simulation plus synthesis as the minimum deliverable |
| Real throughput requirement differs from assumption | Wrong architecture | Compute the cycle budget from the ICD frame period before choosing |

---

## 11. Definition of Done

The hardware stage is done when: a parameterized SystemVerilog decoder matches the MATLAB fixed-point model bit for bit on the full vector set and the statistical regression; post-implementation resource, timing and energy numbers exist for the chosen device; the design-space sweep is recorded; documentation (`fsm.md`, `interfaces.md`, `memory_map.md`, `results.md`) is complete; and the results are in the form needed by `RESEARCH_PAPER.md`.
