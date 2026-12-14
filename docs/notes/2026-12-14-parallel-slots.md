# Two llama-server slots vs one, and a larger context — benchmark, 2026-12-14

Question: the GPU looks idle while a local agent waits on tools. Would `--parallel 2` let two jobs fill those gaps?

**Decision: stay on `--parallel 1`.** Context then raised from 128K to 160K (second half of this note). The 128K config is kept as `/etc/llama/qwen4.env.128k`. Keep the next job queued instead (see `~/.claude/CLAUDE.md`, Local queue).

## Setup

Box as in guide 04b: Qwen4 35B-A3B `UD-IQ4_XS`, llama.cpp b13146, q8_0 KV, MTP depth 3, RTX 4090 24 GB. Baseline uses 22.7 GB VRAM at idle.

Tools (on the box only): `/usr/local/bin/par-bench PROMPT_TOKENS GEN_TOKENS C...` sends C identical-size requests at once (distinct prefixes, no prompt cache) and reports wall time and total write speed. `PROMPT_TOKENS` is only an estimate: it cuts `PROMPT_TOKENS × 4` characters and does not report the server's real `prompt_n`. `/usr/local/bin/ctx-sweep CTX...` restarts with each context size, sends a prompt aimed at ~92% of it (passes `CTX × 0.92 / 0.87` to `par-bench`), records peak VRAM, stops at the first failure and restores the 128K config.

## Configs that didn't start or crashed

| Config | Result |
|---|---|
| 2 × 128K, MTP | out of memory at start: compute buffer short by 941 MiB |
| 2 slots, shared 192K pool (`--kv-unified`), MTP | out of memory at start: MTP context |
| 2 × 128K, MTP, `--n-cpu-moe 2` | out of memory at start: 128 MiB short |
| 2 × 128K, MTP, `--n-cpu-moe 3` | started at 24.08 GB, crashed with CUDA out of memory on the first 2K request |

## Results

Wall time for 2 requests sent at once. Write t/s is for one request alone.

| Config | Context per slot | 1 request write t/s | 2 × (2K prompt, 1024 out) | 2 × (30K prompt, 512 out) |
|---|---|---|---|---|
| **1 slot, MTP 3 (kept)** | 128K | 253 | 10.4 s | 12.7 s |
| 2 × 128K, MTP 3, `--n-cpu-moe 5` | 128K | 145 | 10.7 s | 21.4 s |
| 2 × 128K, no MTP | 128K | 155 | 8.7 s | 11.8 s |
| 2 × 64K, MTP 3 | 64K | 246 | 6.8 s | 10.9 s |

- Experts in RAM halve prompt reading (7,600 → 3,500 t/s) and erase the gain.
- No MTP: two jobs at once gain 7–16%, but every single job is ~35% slower.
- 2 × 64K is the only real gain (14–35%), but 11 of the last 57 local jobs went past 64K (max 98.7K) and would fail.

## Why the gain would be small anyway

From the localagents DB (57 jobs): time spent in model requests is 93% of job wall time. The idle GPU is mostly between jobs, while the controller reviews and dispatches. Queueing the next job removes that gap without any server change.

Revisit with more VRAM, or if a smaller MTP head or quant frees ~1.5 GB.

# Larger context, one slot

Same box and config, only `--ctx-size` changed. Each size got a long prompt so runtime out-of-memory errors show, not only start-up ones. The first version of this table gave the prompts as ~165K (160K) and ~185K (176K) tokens, more than those windows hold: these were `par-bench`'s character-based estimates, not real token counts. The 160K row now uses the rerun's measured numbers (last section); the 176K prompt size is unknown.

| Context | VRAM at idle | VRAM peak | Near-full prompt | Result |
|---|---|---|---|---|
| 128K | 22.7 GB | 22.8 GB | — | OK (previous setting) |
| **160K** | 23.4 GB | 23.5 GB | 150.7K tokens (92%, measured): read 6,650 t/s, write 152–199 t/s | **OK, chosen** |
| 176K | 23.8 GB | 23.9 GB | size not recorded: read 6,520 t/s, write 154 t/s | OK, but 0.7 GB spare |
| 192K | 24.0 GB | — | — | starts (MTP buffer moved to host), CUDA out of memory on the first 2K request |
| 224K | — | — | — | fails to start (MTP context) |

Speed, 3 runs each (write t/s; reading ~7,500 t/s on both; prompt sizes are `par-bench` estimates):

| Prompt | 128K | 160K |
|---|---|---|
| 2K, 512 out | 202–258 | 192–242 |
| 60K, 256 out | 184–207 | 183–235 |

No difference beyond MTP acceptance noise (46–77%).

**Decision: 160K (`163840`).** 25% more room for the 19% of past jobs that went past 64K (largest 98.7K), with 1 GB of VRAM spare. 176K works but sits close to the 192K failure (0.5 GB spare at idle crashed). Pi's `contextWindow` and the guides 04b–07 were updated to match. localagents reads the window from the server.

## Rerun at 160K, measured prompt size (2026-12-14)

Live service as configured (`--ctx-size 163840`, no restart, slot idle). The prompt was cut to an exact token count with the server's `/tokenize` and `/detokenize`; the table shows the server's own `prompt_n`. Same text (GPL-3 repeated), sampling, `ignore_eos`, `cache_prompt: false` and distinct prefix per run as `par-bench`, 256 tokens out.

| Run | Prompt (`prompt_n`) | Fill | Read t/s | Write t/s | MTP accepted |
|---|---|---|---|---|---|
| 1 | 150,701 | 92.0% | 6,649 | 199.3 | 68% |
| 2 | 150,701 | 92.0% | 6,648 | 199.1 | 69% |
| 3 | 150,701 | 92.0% | 6,649 | 152.4 | 44% |
| 4 | 162,170 | 99.0% | 6,534 | 155.9 | 47% |

VRAM: 23,536 MiB at idle, peak 23,540 MiB of 24,564, also at 99% fill. The KV cache is allocated in full at start, so a full window costs no extra memory and leaves ~1 GB spare.

Confirms the decision: 160K holds a 99%-full prompt without errors. Reading stays at ~6,500–6,650 t/s near full (vs ~7,500 t/s on short prompts). Write speed follows MTP acceptance (152–199 t/s), as in the earlier runs.
