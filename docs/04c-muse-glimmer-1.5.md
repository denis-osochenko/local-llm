# 04c — Try Muse Glimmer 1.5 30B, benchmark it against Qwen4 35B-A3B, switch or roll back

**Result:** Muse Glimmer 1.5 on the box as a third config next to Qwen4 and the 27B. You measure speed and real sub-agent tasks on the same llama.cpp build, then keep the winner. Switching and rollback are one command.

**Starts from:** guide 04b finished (`/etc/llama/active.env` exists); guide 05 working from the Mac.

**Result on this box (2027-01-01):** both models pass the four ordinary tasks. Muse also completes the long-plan task (with review findings), where Qwen4 returns nothing. Numbers: [notes/2027-01-01-muse-glimmer-benchmark.md](notes/2027-01-01-muse-glimmer-benchmark.md). Switched to Muse the same day; Qwen4 stays installed, one command away (§8).

## Why try it

| | Qwen4 35B-A3B | Muse Glimmer 1.5 30B |
|---|---|---|
| Type | MoE, 3B active per token | Dense, ~28B (text part) active per token |
| DeepSWE v1.1 (Meta's launch table) | 63.0 | **74.1** |
| Output tokens per task (same table) | 205K | **66K** |
| File on GPU (4-bit) | 20.5 GB, plus an 11.5 GB n-gram table read from SSD | 15.7 GB, plus a 1.9 GB drafter |

The scores are the vendor's and not for the 4-bit files. A dense model reads and writes more slowly per token, so it only wins if it needs fewer tokens or gets more tasks right.

## Chosen configuration, and why

| Choice | Value | Why |
|---|---|---|
| llama.cpp | `b13838`, CUDA 12.8 build | Loads the model and its DFlash 2 drafter. Newer is fine. The driver reports CUDA 13.2, so not the 13.5 build |
| Quant | Unsloth `UD-Q4_K_XL` (15.7 GB) | Made from Meta's quantization-aware checkpoint, and the one most 4090 tests use |
| Drafter | `dflash-…-Q4_K_M.gguf`, `--spec-type draft-dflash --spec-draft-n-max 7` | Speeds up writing, most of all on code. Depth 4 and 7 measured about the same here, 15 was worse. The log calls it `draft-dflash2`; both names load the same thing |
| Reasoning effort | `--reasoning-effort high` | Unset means `xhigh`, which can use up the output limit and return an empty answer |
| Context | `--ctx-size 524288 --parallel 2`: two slots with 256K each | The benchmark ran at Qwen4's 160K; raised the same day, because Muse leaves the room. `--ctx-size` is the total, split between the slots. Two slots use 21.5 GB and finished ten queued jobs 28% sooner than one; each job is slower while it shares the GPU. The largest job so far used 144K |
| KV, prompt cache | same as Qwen4: `q8_0` for both, 32 GiB | Fair comparison |
| Sampling | `--temp 1.0 --top-p 0.95 --top-k 64` | Model card values (Qwen uses top-k 20) |
| Vision (`mmproj-*`) | not downloaded | Not needed for coding |
| Alias | `muse-glimmer-1.5-30b` | Clients must be able to tell which model they got |

---

## 1. Check that the GPU works

```bash
nvidia-smi          # must show the 4090 with llama-server on it
```

If it can't reach the driver, fix that first (guide 03, Troubleshooting). Since 2027-01-01 the service refuses to start without a GPU (`require-gpu`, guide 04 §6). Older installs start on the CPU, report healthy and are just very slow.

## 2. Install llama.cpp b13838

```bash
TAG=b13838; CUDA=12.8
cd "$(mktemp -d)"
B=https://github.com/ggml-org/llama.cpp/releases/download/$TAG
curl -fLO $B/llama-$TAG-bin-ubuntu-cuda-$CUDA-x64.tar.gz
curl -fLO $B/cudart-llama-$TAG-bin-ubuntu-cuda-$CUDA-x64.tar.gz
# compare with the published digests
curl -fsSL https://api.github.com/repos/ggml-org/llama.cpp/releases/tags/$TAG \
  | jq -r ".assets[] | select(.name | test(\"cuda-$CUDA-x64\")) | \"\(.digest | ltrimstr(\"sha256:\"))  \(.name)\"" | sha256sum -c

sudo tar -xzf llama-$TAG-bin-ubuntu-cuda-$CUDA-x64.tar.gz -C /opt/llama.cpp
sudo tar -xzf cudart-llama-$TAG-bin-ubuntu-cuda-$CUDA-x64.tar.gz -C /opt/llama.cpp/llama-$TAG --strip-components=1
LD_LIBRARY_PATH=/opt/llama.cpp/llama-$TAG /opt/llama.cpp/llama-$TAG/llama-server --list-devices   # CUDA0: ... RTX 4090
```

The running service isn't touched yet. Keep `llama-b13146` for rollback.

## 3. Download the model and the drafter

About 17.6 GB. Run both downloads at once:

```bash
D=/srv/llm/models/muse-glimmer-1.5
H=https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF/resolve/3fd47b689ebdc2e160b537717cae869a85e1811a
M=Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf
F=dflash-Muse-Glimmer-1.5-30B-Q4_K_M.gguf
sudo -u llm mkdir -p $D
for f in $M $F; do sudo -u llm curl -sfL -C - -o $D/$f $H/$f & done; wait

sudo -u llm sha256sum -c <<EOF
638bff03d01a73b9a6efb869f8044e629f42664e947d1fc41956cdc192d584fa  $D/$M
06617fd223cfaaa9ced6eb06d926a63e28b91f3ddfe9601de39933203f0e4be9  $D/$F
EOF
```

Both lines must say `OK`. The URL pins the revision of 2026-12-21, so the checksums stay valid.

## 4. Muse config

```bash
sudo tee /etc/llama/muse.env >/dev/null <<'EOF'
LLAMA_ARGS=\
 --model /srv/llm/models/muse-glimmer-1.5/Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf \
 --alias muse-glimmer-1.5-30b \
 --host 0.0.0.0 --port 8080 \
 --api-key-file /etc/llama/api-key \
 --n-gpu-layers 99 \
 --ctx-size 524288 \
 --parallel 2 \
 --cache-ram 32768 \
 --flash-attn on \
 --cache-type-k q8_0 --cache-type-v q8_0 \
 -md /srv/llm/models/muse-glimmer-1.5/dflash-Muse-Glimmer-1.5-30B-Q4_K_M.gguf -ngld 99 \
 --spec-type draft-dflash --spec-draft-n-max 7 \
 --jinja --reasoning-effort high \
 --temp 1.0 --top-p 0.95 --top-k 64 --min-p 0.0 \
 --presence-penalty 0.0 --repeat-penalty 1.0 \
 --metrics
EOF
```

## 5. Benchmark speed: Qwen4 first, then Muse

Run Qwen4 again on the new build, so both models are measured on the same one:

```bash
sudo ln -sfn /opt/llama.cpp/llama-b13838 /opt/llama.cpp/current
for m in qwen4 muse; do
  sudo ln -sfn $m.env /etc/llama/active.env && sudo systemctl restart llama-server
  until curl -sf localhost:8080/health >/dev/null; do sleep 1; done
  sudo llm-bench | tee ~/bench-b13838-$m.txt
  nvidia-smi --query-gpu=memory.used --format=csv
done
```

The text is a repeated licence. Drafting works much better on code, so real jobs write faster than this shows.

## 6. Benchmark quality

From the Mac, run the same five tasks as guide 04b §7 through guide 05's `local-agent`, with `model: muse-glimmer-1.5-30b`. Same brief word for word, same starting commits, `isolation: worktree`. Then point `active.env` back at `qwen4.env` and run them on Qwen4 too.

## 7. Decide

Count clean passes and, separately, runs that returned a working result: a result that needs small fixes is worth more than an empty one. Switch if Muse is ahead. On a full tie keep Qwen4: it reads prompts more than twice as fast.

## 8. Switch or roll back

```bash
# Muse
sudo ln -sfn muse.env  /etc/llama/active.env && sudo systemctl restart llama-server
# Qwen4
sudo ln -sfn qwen4.env /etc/llama/active.env && sudo systemctl restart llama-server
# previous llama.cpp build (Qwen4 and the 27B only)
sudo ln -sfn /opt/llama.cpp/llama-b13146 /opt/llama.cpp/current && sudo systemctl restart llama-server
```

To keep Muse permanently, change the model name to `muse-glimmer-1.5-30b` in the clients listed in guide 04b §9. Pi (guide 06) and OpenCode (guide 07) also need `top_k: 64`, and Pi a different `thinkingFormat`: Muse accepts only the efforts `low`, `medium`, `high` and `xhigh`. To roll back for good, restore the `.bak-qwen4` copies of the client files.

## Troubleshooting

- **Empty answers, or the output limit is reached while thinking:** check that `--reasoning-effort` is set; try `medium`.
- **Very slow, but healthy:** the GPU isn't used. See §1, and install the GPU check from guide 04 §6.
- **The model name in a client is refused or ignored:** `curl -s -H "Authorization: Bearer $KEY" http://192.168.100.15:8080/v1/models | jq -r '.data[].id'` shows what is being served.
