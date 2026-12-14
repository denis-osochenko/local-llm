# 04b — Try Qwen4 35B-A3B, benchmark it against Qwen 3.8 27B, switch or roll back

**Result:** both models on the box, one `ln -sfn` + restart apart. You measure speed and real sub-agent task quality on the same llama.cpp build, then keep the winner. Rollback is one command.

**Starts from:** guide 04 finished and working; guide 05 working from the Mac.

## Why try it

| | Qwen 3.8 27B (now) | Qwen4 35B-A3B |
|---|---|---|
| Type | Dense, 27B active per token | MoE, 35B total, **3B active** per token |
| Agentic coding (DeepSWE v1.1, Qwen's own table) | 42.2 | **61.8** |
| File on GPU (4-bit) | 17.7 GB | 20.5 GB (`UD-IQ4_XS`) to 24.7 GB (`UD-Q4_K_XL`), plus an 11.5 GB n-gram table read from SSD |
| Measured on your box | ~48 t/s writing, ~2,900 t/s reading | unknown: this guide measures it |
| MTP drafting | off (out of memory at 64K+) | head built into the file, likely fits: most layers are DeltaNet with a small context cache |

The scores are the vendor's, not independent. The main risk was **prompt reading speed** with experts in system RAM: a fork's 16 GB RTX 4080 run (3-bit, 13 layers of experts on CPU) read at only ~450–490 t/s. With `UD-IQ4_XS` everything fits on a 24 GB card, and an independent RTX 4090 audit measured ~7,100 t/s reading at 120K on llama.cpp. Measure anyway: your build and settings differ.

Skip the ACO / buun forks: their extras (turbo4 KV, KV paging, 1M context) only matter above 128K. Upstream llama.cpp supports Qwen4 since **b12969**.

## Chosen configuration, and why

| Choice | Value | Why |
|---|---|---|
| llama.cpp | official release **≥ b12969** | First upstream build with Qwen4 (PR #33626). Older builds fail with `unknown model architecture qwen4` |
| Quant to start | `UD-IQ4_XS` (20.5 GB weights + 11.5 GB n-gram table) | Unsloth's pick for 24 GB. Fits on the GPU without expert offload, so reading speed stays high. `UD-Q4_K_XL` is §10, optional |
| N-gram table | on CPU, read from SSD on demand: `--load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU` | Required by the model card. Costs no VRAM; shows as reclaimable `buff/cache` |
| Context, KV, slots, prompt cache, sampling | same as guide 04 | Fair comparison, and the model card's thinking-mode sampling is identical |
| MTP | `--spec-type draft-mtp --spec-draft-n-max 2`, no `-md` | Head is inside the GGUF. Depth 2 is the card's pick, made with the original head. With the improved head (GGUF revision of 2026-12-07), the 4090 audit measured 3–4 as faster. §6 benchmarks off, 2, 3 and 4 |
| Alias | `qwen4-35b-a3b` | Clients must be able to tell which model they got |
| Switching | `/etc/llama/active.env` symlink → `qwen.env` or `qwen4.env` | Both configs stay intact; switching and rollback are one line |

---

## 1. Upgrade llama.cpp (still on the 27B)

Pick the newest release at https://github.com/ggml-org/llama.cpp/releases, at least `b12969`. Then run guide 04's "Upgrading llama.cpp" block with that `TAG` (keep `CUDA=12.8`). Keep the old `llama-bXXXXX` directory for rollback.

```bash
sudo systemctl restart llama-server
journalctl -u llama-server -n 30 --no-pager      # "server is listening", no "slow"/fallback warnings
```

Run guide 04 §8 from the Mac. The 27B must still work before you go on.

## 2. Make the service read a switchable config

```bash
sudo ln -sfn qwen.env /etc/llama/active.env
sudo sed -i 's|^EnvironmentFile=.*|EnvironmentFile=/etc/llama/active.env|' /etc/systemd/system/llama-server.service
grep EnvironmentFile /etc/systemd/system/llama-server.service   # EnvironmentFile=/etc/llama/active.env
sudo systemctl daemon-reload && sudo systemctl restart llama-server
```

Nothing changes yet: `active.env` points to the 27B config.

## 3. Baseline: benchmark the 27B on the new build

Measure the current model first, on the same build, so both numbers are comparable. Save this script on the box:

```bash
sudo tee /usr/local/bin/llm-bench >/dev/null <<'EOF'
#!/usr/bin/env python3
"""Fresh-prompt reading and writing speed of the running llama-server, at several prompt sizes."""
import json, pathlib, sys, urllib.request

URL = "http://localhost:8080"
KEY = pathlib.Path("/etc/llama/api-key").read_text().strip()
SIZES = [int(s) for s in sys.argv[1:]] or [4096, 20480, 65536, 120000]
TEXT = pathlib.Path("/usr/share/common-licenses/GPL-3").read_text() * 60

def post(path, body):
    req = urllib.request.Request(URL + path, json.dumps(body).encode(),
                                 {"Authorization": f"Bearer {KEY}", "Content-Type": "application/json"})
    return json.load(urllib.request.urlopen(req, timeout=3600))

model = post("/v1/chat/completions", {"messages": [{"role": "user", "content": "hi"}], "max_tokens": 1})["model"]
print(f"model: {model}")
print(f"{'prompt':>8} {'read t/s':>9} {'write t/s':>10} {'first token':>12} {'MTP accept':>11}")
for size in SIZES:
    prompt = TEXT[: size * 4] + "\n\nSummarise the licence above in about 200 words.\n"
    t = post("/completion", {"prompt": prompt, "n_predict": 256, "ignore_eos": True, "cache_prompt": False,
                             "temperature": 1.0, "top_p": 0.95, "top_k": 20, "min_p": 0.0})["timings"]
    acc = f"{t['draft_n_accepted'] / t['draft_n']:.0%}" if t.get("draft_n") else "-"
    print(f"{t['prompt_n']:>8} {t['prompt_per_second']:>9.0f} {t['predicted_per_second']:>10.1f} "
          f"{t['prompt_ms'] / 1000:>11.1f}s {acc:>11}")
EOF
sudo chmod 755 /usr/local/bin/llm-bench
sudo llm-bench | tee ~/bench-qwen3.8-27b.txt
```

It needs `sudo` to read the API key. `cache_prompt: false` forces a full read every time, the worst case. The text is synthetic (a repeated licence), so use the numbers to compare the two models, not as absolutes. The 120K run takes a few minutes.

Expect roughly 2,600–3,000 read and ~47 write, falling as the prompt grows.

Then record the **quality baseline** with §7's task set on the 27B before switching.

## 4. Download Qwen4 35B-A3B (`UD-IQ4_XS`)

About 32 GB. Check space first (`df -h /srv`: the 1 TB drive has room for both models).

```bash
REPO=unsloth/Qwen4-35B-A3B-GGUF
Q=UD-IQ4_XS
D=/srv/llm/models/qwen4-$Q
sudo -u llm mkdir -p $D        # your login user can't enter /srv/llm/models: use full paths, not cd

# file list with checksums: two files, the weights (-00001-) and the n-gram table (-00002-)
curl -fsSL https://huggingface.co/api/models/$REPO/tree/main/$Q \
  | jq -r '.[] | select(.type=="file") | "\(.lfs.oid)  \(.path | split("/") | last)"' | tee /tmp/qwen4.sha256

for f in $(awk '{print $2}' /tmp/qwen4.sha256); do
  sudo -u llm curl -fL -C - -o "$D/$f" "https://huggingface.co/$REPO/resolve/main/$Q/$f"
done
cd /tmp && sudo -u llm sh -c "cd $D && sha256sum -c /tmp/qwen4.sha256"   # every line: OK
sudo ls -lh $D
```

The download takes the latest revision. If you already have files from before **2026-12-07** (commit "Official Qwen4 MTP update"), download them again: that revision ships an improved MTP head (draft acceptance at position 2 rises from ~0.79 to ~0.98). The repo's commit history on Hugging Face shows the date.

Point llama.cpp at the `-00001-of-00002.gguf` file only; it loads the second part itself. Don't download the vision projector (`mmproj-*`); it isn't needed for coding.

## 5. Qwen4 config, switch, fit into 24 GB

Replace the file name with the `-00001-` name `ls` printed:

```bash
sudo tee /etc/llama/qwen4.env >/dev/null <<'EOF'
LLAMA_ARGS=\
 --model /srv/llm/models/qwen4-UD-IQ4_XS/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf \
 --alias qwen4-35b-a3b \
 --host 0.0.0.0 --port 8080 \
 --api-key-file /etc/llama/api-key \
 --n-gpu-layers 99 \
 --n-cpu-moe 0 \
 --load-mode mmap --lazy-mode on -ot per_layer_token_embd=CPU \
 --ctx-size 163840 \
 --parallel 1 \
 --cache-ram 32768 \
 --flash-attn on \
 --cache-type-k q8_0 --cache-type-v q8_0 \
 --spec-type draft-mtp --spec-draft-n-max 2 \
 --jinja \
 --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0 \
 --presence-penalty 0.0 --repeat-penalty 1.0 \
 --metrics
EOF

sudo ln -sfn qwen4.env /etc/llama/active.env && sudo systemctl restart llama-server
journalctl -u llama-server -f        # wait for "server is listening"; Ctrl-C
nvidia-smi --query-gpu=memory.used,memory.total --format=csv
```

**Context: 160K.** Started at 128K (`131072`); raised to `163840` on 2026-12-14 after a sweep: 160K peaks at 23.5 GB of 24.56 with no speed loss, 176K passes with only 0.7 GB spare, 192K crashes out of memory on the first request. Details: [notes/2026-12-14-parallel-slots.md](notes/2026-12-14-parallel-slots.md).

**Fit check.** Run the largest prompt once. Memory peaks at full context, not at start:

```bash
sudo llm-bench 170000                               # ~148K-token prompt
nvidia-smi --query-gpu=memory.used --format=csv     # want ≤ ~23.6 GiB
```

If it fails to start, runs out of memory, or the large run crashes, try these in order, restarting after each change:

1. Drop MTP: remove the `--spec-type` line (§6 shows what that costs).
2. `--n-cpu-moe 2`, then 4, 6… This moves the experts of that many layers to system RAM. Each step frees VRAM but slows reading. Use the smallest value that passes.
3. `--ctx-size 98304`.

Also read the start-up log for lines saying layers or experts were moved to the CPU. Recent builds can adjust placement on their own; your benchmark should describe a fixed setup. If you set `--n-cpu-moe` above 0, lower `--cache-ram` to `24576`: the offloaded experts need system RAM too.

## 6. Benchmark speed

Run the benchmark at each MTP depth: change `--spec-draft-n-max` in `qwen4.env`, restart, run.

```bash
sudo llm-bench | tee ~/bench-qwen4-iq4xs-mtp2.txt     # --spec-draft-n-max 2
sudo llm-bench | tee ~/bench-qwen4-iq4xs-mtp3.txt     # --spec-draft-n-max 3
sudo llm-bench | tee ~/bench-qwen4-iq4xs-mtp4.txt     # --spec-draft-n-max 4
```

Then the same run without MTP. Delete the `--spec-type` line (don't comment it out: inside the backslash-continued value a `#` line becomes an argument and the server fails with `invalid argument: #`), restart:

```bash
sudo llm-bench | tee ~/bench-qwen4-iq4xs-nomtp.txt
```

Reference from the 4090 audit (improved head, 128K): 212 / 252 / 260 t/s writing at depth 2 / 3 / 4. A higher depth costs a little VRAM: re-run the §5 fit check with the winner.

**Batch size.** Leave `-b`/`-ub` at their defaults while everything is on the GPU. Here ubatch is a cliff, not a dial: in the audit, `-ub 2048` at 128K dropped reading from ~7,100 to ~2,400 t/s. Only if `--n-cpu-moe` is above 0 and reading disappoints, try `-b 4096 -ub 4096`. Larger batches help when experts live in RAM. Keep whichever variant wins in `qwen4.env`.

## 7. Benchmark quality: real sub-agent tasks

Speed means nothing if the tasks fail. Run the **same 5 tasks** on each model through guide 05's `local-agent`, from a Claude Code session on the Mac. Pick tasks from your real work, of the kinds you delegate:

| # | Kind | Example |
|---|---|---|
| 1 | Tests for an existing file | "Add unit tests for `scripts/box/win` covering …; run them" |
| 2 | Isolated implementation with a fixed interface | a pure function plus its tests |
| 3 | Bug fix with a regression test | a past bug: check out the commit before the fix in a worktree |
| 4 | Mechanical change across a few files | a rename plus fixture updates |
| 5 | A task that failed or needed retries on the 27B | |

Rules for a fair run:

- Same brief, word for word, same starting commit, `isolation: worktree`.
- One run per task per model (two if you have time; the models sample at temperature 1.0).
- The main session (Opus) judges each diff: **pass** = correct, tests pass, needs no fixes.
- From the job record (`mcp__local__job_status`), note wall time and turns.

Keep the results next to the speed numbers, for example in `~/bench-results.md` on the Mac:

| Task | 27B result | 27B time | Qwen4 result | Qwen4 time |
|---|---|---|---|---|
| 1 | | | | |
| … | | | | |

Also check that tool calling works end to end: at least one task must edit files and run a shell command. A broken chat template shows up here as raw `<tool_call>` text or no edits at all.

## 8. Decide

Switch to Qwen4 if **all** of these hold:

- Pass count on §7 is at least as good as the 27B.
- 20K-prompt reading speed is ≥ ~1,500 t/s, so a fresh Claude Code prompt starts in ≤ ~15 s.
- No crash or out-of-memory error at 120K.

Otherwise roll back (§9). Keep the Qwen4 files and retry in a few weeks: llama.cpp fixes for new models land quickly.

## 9. Make it permanent, or roll back

**Roll back** (anytime, about 30 s):

```bash
sudo ln -sfn qwen.env /etc/llama/active.env && sudo systemctl restart llama-server
```

**Keep Qwen4.** The box already runs it. Update the clients that name the model:

| Where | Change |
|---|---|
| `~/.config/localagents/models.yaml` (guide 05 §4) | `defaults.model: qwen4-35b-a3b`, or `"qwen*"` to match either model |
| `~/.claude/LOCAL_LLM.md` | the model name and `model: qwen3.8-27b` header → `qwen4-35b-a3b` |
| Pi config (guide 06) | `id` and `defaultModel` → `qwen4-35b-a3b` |
| OpenCode config (guide 07) | `models` key, `modelID` and `model` → `qwen4-35b-a3b` |
| This repo | update `docs/README.md` (How, Model) and guides 04–07 to the new model |

Check from the Mac: `curl -s -H "Authorization: Bearer $KEY" http://192.168.100.15:8080/v1/models | jq -r '.data[].id'` prints `qwen4-35b-a3b`.

After a few weeks without rollback, delete the 27B file (17.7 GB) and the old llama.cpp directories.

**Result on this box (2026-12-10):** switched, with MTP depth 3. Numbers and task results: [notes/2026-12-10-qwen4-benchmark.md](notes/2026-12-10-qwen4-benchmark.md).

## 10. Optional: the higher-quality quant `UD-Q4_K_XL`

24.7 GB of weights: it can't fit fully on the GPU, so it needs `--n-cpu-moe` > 0. It lowers the measured error (KLD 0.0375 vs 0.0532), but Unsloth's own accuracy score is no better (95.0% vs 95.2%). Try it only if `UD-IQ4_XS` passes and you want to see whether the slower reading is worth it. Repeat §4 with `Q=UD-Q4_K_XL`. Make a `qwen4-q4kxl.env` copy with the new `--model` path, and change the placement lines to these:

```bash
 --cpu-moe --moe-cache-mib 12288 \
 --load-mode none --lazy-mode on -ot per_layer_token_embd=CPU \
 --cache-ram 24576 \
```

Then run §5–§7 again. Why each change (all measured in the 4090 audit):

- `--cpu-moe` plus an explicit `--moe-cache-mib`: all experts sit in RAM, and the most-used ones are cached on the GPU. With `--moe-cache-mib auto`, no cache is allocated: writing at 128K fell from 89 to 43 t/s. Without forcing this layout, auto placement collapsed to ~100 t/s reading and 27 t/s writing. With a 12 GB cache: ~168 t/s writing at 32K. If it runs out of VRAM, lower the cache in 2048 steps.
- `--load-mode none` instead of `mmap`: experts in pageable memory cost ~20% writing speed (61 → 76 t/s once changed).
- `--cache-ram 24576`: ~20 GB of experts now live in system RAM. Out of 64 GB, that leaves room for the OS.

Expect much slower reading than IQ4_XS (~1,850 vs ~7,100 t/s at 120K in the audit), so this quant likely fails §8's speed bar.

## Troubleshooting

- **`invalid argument: #` and the service restarts in a loop:** a commented-out line inside `LLAMA_ARGS`. Delete the line instead.
- **`unknown model architecture: 'qwen4'`:** the llama.cpp build is older than b12969 (`readlink /opt/llama.cpp/current`).
- **`unknown argument: --load-mode` / `--lazy-mode` / `--spec-type`:** same cause, too old a build.
- **Reading is very slow while writing is normal:** K and V cache types differ (check both are `q8_0`), or experts went to the CPU (`--n-cpu-moe`, start-up log). If neither, try `--cache-type-k f16 --cache-type-v f16` with `--ctx-size 65536` to rule out a q8_0 cache problem with the new model.
- **Loops or repeats itself:** `--presence-penalty 0.5`. The card uses 1.5 only for non-thinking mode and the tiny quants.
- **`free -h` shows ~12 GB more `buff/cache`:** the n-gram table read from SSD. It is reclaimable, not in use.
- **The first request after a restart is slow:** lazy loading reads the n-gram table on first use. Later requests are normal.
