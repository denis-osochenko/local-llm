# Muse Glimmer 1.5 30B vs Qwen4 35B-A3B — benchmark, 2027-01-01

Guide 04c run on the box. Same llama.cpp build for both (`b13838`, CUDA 12.8), 160K context, q8_0 KV, one slot. Muse: Unsloth `UD-Q4_K_XL` with the DFlash 2 drafter, reasoning effort `high`. Qwen4: the live config (`UD-IQ4_XS`, MTP depth 3).

**Decision: switched to Muse on 2027-01-01.** The models tie on the four ordinary tasks. Muse is the only one that delivers anything on the long-plan task, uses about half the tokens and 4.4 GB less VRAM, but reads and writes more slowly.

## Speed (`llm-bench`, fresh prompt, synthetic licence text)

Tokens/s, read / write. Drafting does badly on this prose, so compare writing speed in the real jobs below.

| Prompt | Qwen4, MTP 3 | Muse, draft 4 | Muse, draft 7 (chosen) | Muse, draft 15 |
|---|---|---|---|---|
| ~3.5K | 5,657 / 175 | 3,470 / 91 | 3,490 / 82 | 3,468 / 82 |
| ~17.5K | 7,898 / 183 | 3,515 / 91 | 3,528 / 113 | 3,513 / 88 |
| ~56K | 7,793 / 146 | 3,267 / 102 | 3,274 / 94 | 3,264 / 89 |
| ~103K | 7,406 / 143 | not run | 2,979 / 99 | not run |
| ~145K (near full) | 6,975 / 249 | not run | 2,755 / 88 | not run |

- First token on a ~103K fresh prompt: Qwen4 14 s, Muse 34 s.
- VRAM peak in the runs up to ~103K: Qwen4 22.9 GB, Muse 18.5 GB. Unchanged right after the near-full prompt, which both completed without errors.
- One run per cell; writing speed moves with draft acceptance, so small differences between draft depths mean nothing.
- `--spec-type draft-dflash` and `draft-dflash2` load the same drafter; the log says `draft-dflash2` for both.

## Quality: the 5 tasks from 2026-12-10, two runs each

Same briefs word for word, through localagents, `isolation: worktree`. Checked by a script, the same for both models: 10 mutants of `llm-bench` (task 1), hidden tests (task 2), red on the old script (task 3), diff against the expected rename (task 4). Opus read the code of tasks 3 and 5. One automatic result was overridden: the script first failed Muse's first task 3 run because it matched the old message inside an assertion that it is gone. The script was fixed before Qwen4 ran task 3.

| # | Task | Muse | Muse time | Qwen4 | Qwen4 time |
|---|---|---|---|---|---|
| 1 | tests for `llm-bench` | pass ×2 | 52 s, 49 s | pass ×2 | 50 s, 53 s |
| 2 | `bench_compare.py` + tests | pass ×2 | 44 s, 32 s | pass ×2 | 53 s, 60 s |
| 3 | bug fix from symptom only | pass ×2 | 112 s, 86 s | pass ×2 | 131 s, 123 s |
| 4 | rename across scripts, tests, docs | pass ×2 | 23 s, 20 s | pass ×2 | 24 s, 13 s |
| 5 | win Task 1, reads a long plan first | **needs fixes ×2**: complete, 15/15 tests | 102 s, 111 s | **fail ×2**: empty result, no files | 190 s, 168 s |

| Total | Muse | Qwen4 |
|---|---|---|
| Clean passes | 8/10 | 8/10 |
| Runs with a working result | **10/10** | 8/10 |
| Time, tasks 1–4 | 418 s | 507 s |
| Tokens written, tasks 1–4 | 45.7K | 93.7K |
| Writing speed in the jobs | 141–192 t/s | 215–275 t/s |

Task 5 on Muse, by the same bar as in December (tests green is not enough):

- Neither run checks that the fake commands really shadow the system ones, one of December's two review findings. The other (dry run refuses while busy) is gone in both.
- Run 2 also prints `Busy: no` in a dry run when the state is unknown, and uses the plan's pattern that misses inactive boot entries. Run 1 noticed and fixed that pattern.

Task 5 on Qwen4 is the same failure as in December: 36K and 41K tokens of thinking, then an empty answer. That makes 4 out of 4 runs.

## Limits of this test

- Five small tasks in one repo, two runs each. A tie on tasks 1–4 doesn't show that the models are equal, only that these tasks are too easy to separate them.
- The December base repo for tasks 1, 2 and 4 was gone. It was rebuilt from commit `33261d2` plus `llm-bench` with env overrides, so times aren't directly comparable with December's. Tasks 3 and 5 use the original commits.
- Not tried: other reasoning efforts for Muse, the 5-bit file (`UD-Q5_K_M`, 19.2 GB, may fit in the spare VRAM), or `--reasoning-budget` for Qwen4's empty answers.

## Larger context

After the benchmark, same config, only `--ctx-size` changed. VRAM after a ~3.5K prompt:

| Context | VRAM | Near-full prompt |
|---|---|---|
| 160K | 18.5 GB | 145K tokens: see the speed table |
| **256K (chosen)** | **19.3 GB** | 230K tokens: read 2,396 t/s, write 69 t/s, first token after 96 s |
| 384K | 20.5 GB | not run |
| 512K | 21.6 GB | not run |

Writing speed on the short prompt didn't change beyond drafting noise (81–103 t/s). Of 272 recorded local jobs, the largest reached 144K tokens, 15 went over 100K and 6 over 130K, so 256K covers them all with room to spare.

## Parallel slots

**Decision: two slots with 256K each**, since 2027-01-01. Three slots finish a queue sooner, but leave only 160K per job.

Question: Muse leaves room for more than one slot, which Qwen4 didn't (see [2026-12-14](2026-12-14-parallel-slots.md)). Is it faster when several jobs are waiting?

Real work: the ten benchmark jobs (each task twice), all submitted at once through localagents. The one-slot row is the sequential run from above, at 160K; its time is the sum of the job times, without gaps between jobs, so the gain of the other rows is if anything understated.

| Setup | VRAM | Ten jobs done in | Average time per job | Passed checks |
|---|---|---|---|---|
| 1 slot | 19.3 GB at 256K | 631 s | 63 s | all |
| 2 slots × 256K | 21.5 GB | **453 s (−28%)** | 79 s | all |
| 3 slots × 160K | 21.2 GB | **338 s (−46%)** | 91 s | all |

Synthetic requests (`par-bench`), wall time until all are done:

| Setup | 2 × (2K prompt, 1024 out) | 3 × (2K, 1024 out) | 2 × (30K, 512 out) | 3 × (30K, 512 out) |
|---|---|---|---|---|
| 1 slot | 18.9 s | 27.5 s | 25.5 s | 35.8 s |
| 2 slots × 256K | 13.8 s, 14.0 s | not run | 22.1 s, 22.5 s | not run |
| 3 slots × 160K | 13.8 s | 15.8 s | 21.9 s | 31.2 s |

- The jobs wrote the same amount in every setup (68–73K tokens, counted per request). localagents' `generated_tokens` and `generate_tps` are server-wide, so with parallel jobs they include the other jobs' tokens.
- Jobs slow each other down, and long fresh prompts gain least: reading uses the GPU fully.
- No out-of-memory errors, also with two ~100K prompts at once on 2 × 256K. The benchmark jobs only reached 37K tokens, so several nearly full slots at once weren't tested.
- One run per setup.

## Found on the way: the box was serving from the CPU

Before the test, `nvidia-smi` couldn't reach the driver. An automatic update on 2027-01-01 had installed kernel 7.0.0-56 while the NVIDIA module stayed at 7.0.0-48. llama-server started anyway, on the CPU, and looked healthy from outside. Fixed with guide 03's `sudo apt full-upgrade && sudo reboot` (driver 595.112.07 → 595.112.13). Why the module didn't come with the kernel wasn't established; nothing was blacklisted or held. The service now refuses to start without a GPU (`scripts/box/require-gpu`, guide 04 §6).
