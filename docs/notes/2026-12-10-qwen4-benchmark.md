# Qwen4 35B-A3B vs Qwen 3.8 27B — benchmark, 2026-12-10

Guide 04b run on the box. Same llama.cpp build for both models (`b13146`, CUDA 12.8), same context (128K, q8_0 KV), slots and sampling. Qwen4 file: Unsloth `UD-IQ4_XS` (20 GB weights + 11 GB n-gram table), revision with the "Official Qwen4 MTP update" commit (2026-12-07).

**Decision: switched to Qwen4, MTP depth 3.** All three §8 conditions hold. The 27B config stays as `/etc/llama/qwen.env` for rollback.

## Speed (`llm-bench`, fresh prompt, synthetic licence text)

`llm-bench 120000` gives a 104K-token prompt. Read and write are tokens/s.

| Prompt | 27B read | 27B write | Qwen4 no MTP read / write | Qwen4 MTP 2 read / write | Qwen4 MTP 3 read / write | Qwen4 MTP 4 read / write |
|---|---|---|---|---|---|---|
| 3.6K | 3,180 | 48.9 | 6,940 / 156 | 6,721 / 188 | 6,642 / 209 | 6,623 / 160 |
| 18K | 3,176 | 46.5 | 8,671 / 151 | 8,006 / 188 | 7,958 / 178 | 7,975 / 183 |
| 57K | 2,682 | 41.5 | 8,206 / 144 | 7,498 / 165 | 7,481 / 178 | 7,488 / 134 |
| 104K | 2,239 | 36.7 | 7,840 / 136 | 7,119 / 240 | 7,108 / 269 | 7,112 / 184 |

- Writing speed: MTP 3 has the best average (209 t/s vs 195 for depth 2 and 156 without MTP). Depth 4 is worse because its acceptance drops to 30–54%. MTP costs about 8% of reading speed.
- MTP acceptance on this synthetic text swings from 43% to 100%. In real agent jobs it was 0.64–0.81 at depth 2.
- VRAM: 22.8 GB peak at 104K for every depth. No CPU expert offload (`--n-cpu-moe 0`).
- 18K-token first token: 2.2 s (27B: 5.6 s).

## Quality: 5 real sub-agent tasks through localagents

Same brief word for word, same starting commit, `isolation: worktree`, one run per model (two for Qwen4 on task 5). Judged by Opus: diff read, tests re-run.

| # | Task | 27B | 27B time | Qwen4 | Qwen4 time |
|---|---|---|---|---|---|
| 1 | unittest suite for `llm-bench` against a fake HTTP server | pass | 228 s | pass | 69 s |
| 2 | `bench_compare.py` with a fixed interface + tests | pass (left a `.pyc` in the diff) | 319 s | pass | 57 s |
| 3 | bug fix from symptom only: `win` reboots 12–51 s late (base `effd2b7`) | **fail**: blamed graceful shutdown, added `systemctl reboot --force`, timer accuracy left unfixed | 307 s | pass: found `AccuracySec=1min`, pinned it, added a regression test | 554 s |
| 4 | rename 3 env vars across scripts, tests, 2 docs, leave `docs/plans/` alone | pass | 97 s | pass (diff identical to 27B's) | 18 s |
| 5 | win Task 1 brief verbatim (base `b4662df`; needed a review-fix round on the 27B on 2026-12-09) | **fail**: 15/15 tests green, but the same review findings again (a fake-setup failure falls through to real commands, the dry run refuses while busy) | 870 s | **fail ×2**: thought for 17–25K tokens after reading the plan, then ended the turn with no tool call and an empty result | 179 s, 147 s |

**Pass count: 27B 3/5, Qwen4 4/5.** Qwen4 writes about 4–7× faster (tokens/s, see the speed table). Jobs also finished about 3–6× sooner, except the bug fix (task 3), which took almost twice as long.

Tool calling worked end to end on Qwen4: edits, shell commands, test runs.

## Qwen4 failure mode to watch

Task 5 tells the agent to read a long plan and a design doc first. Twice, Qwen4 produced one huge thinking block and stopped without acting. No token cap was hit (`truncated = 0`, 17K and 25K generated tokens). `~/.claude/LOCAL_LLM.md` now says: put the requirements in the brief, don't point the agent at long docs, and retry once or move to sonnet when a job returns an empty result with no diff.

Not yet tried: `--reasoning-budget` on llama-server, or `--presence-penalty 0.5`.
