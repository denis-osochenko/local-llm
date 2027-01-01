# 04 — Inference server: llama.cpp + Qwen 3.8 27B

**Result:** a `llama-server` background service on `192.168.100.15:8080` serving Qwen 3.8 27B with a **128K-token context**. It speaks the Anthropic Messages API (what Claude Code uses) as well as the OpenAI API. It handles one request at a time and queues the rest. Access requires an API key and is limited to your LAN.

**Starts from:** guide 03 finished and `nvidia-smi` working.

**Now superseded for the model:** the box serves Qwen4 35B-A3B since guide 04b, and Muse Glimmer 1.5 since guide 04c (`/etc/llama/active.env` → `muse.env`). This guide still describes the base install (llama.cpp, service, firewall, API key) and the 27B config, which stays as the rollback (`qwen.env`). The one-request-at-a-time parts below apply to that config; Muse runs two at once (guide 04c).

## Chosen configuration, and why

| Choice | Value | Why |
|---|---|---|
| Engine | llama.cpp `llama-server`, official pre-built Ubuntu CUDA release | Single-user and queueing is enough for you; simplest to run; supports the Anthropic API natively. Pre-built binaries mean no CUDA toolkit and no compiling |
| Model file | `Qwen3.8-27B-UD-Q4_K_XL.gguf` (17.7 GB, Unsloth) | The best quality that leaves room for a long context on 24 GB. A 5-bit file only fits about 8K of context |
| Context | `131072` (128K) | Claude Code's system prompt alone is about 6–10K tokens. Claude Code also assumes about 200K is available and dies on a llama.cpp "context exceeded" error, so a larger window means fewer failed sub-agent runs |
| KV cache | `q8_0` for **both** K and V | Halves the cache size compared with f16, with negligible quality loss. **K and V must be the same type**: mixed pairs make prompt processing about 20× slower, without any error message |
| Slots | `--parallel 1` | One request at a time. Extra requests wait in the queue and run in order. More slots would split the context and use more memory |
| Prompt cache | `--cache-ram 32768` (32 GiB of system RAM) | Keeps snapshots of earlier conversations in RAM. When Claude Code switches between sessions or sub-agents, the server restores the matching snapshot instead of re-reading the whole prompt. A long conversation's snapshot can take several GiB, so the 8 GiB default only holds a few. 32 GiB uses spare RAM and leaves the other half for the OS |
| MTP (speed-up drafting) | **off** | Doubles speed at short context, but fails to start or runs out of memory at 64K and above on 24 GB |
| Vision projector | not loaded | Not needed for coding; saves about 0.9 GB |

Expected, based on published 4090 measurements: about **21.3 GiB of video memory** in use, **~47 tokens/s** generation, and **~2,600–3,000 tokens/s** prompt processing. A fresh 20K-token Claude Code prompt therefore takes about 7–8 s before the first token. A conversation the prompt cache already holds starts much sooner, because only the new part is read.

System RAM: up to 32 GiB for the prompt cache, plus a few GB for the process. `free -h` may also show up to ~18 GB of `buff/cache` from the model file. That memory is reclaimable, not in use.

---

## 1. Service user and directories

```bash
sudo useradd --system --home /srv/llm --create-home --shell /usr/sbin/nologin llm
sudo mkdir -p /opt/llama.cpp /srv/llm/models /etc/llama
sudo chown -R llm:llm /srv/llm
```

## 2. Install llama.cpp (pre-built release)

Pick the build that matches the CUDA version `nvidia-smi` showed in guide 03:

- `CUDA Version` **≥ 13.5** → use `cuda-13.5`
- otherwise (≥ 12.8) → use `cuda-12.8`

Pin a specific release number (`bNNNNN`). `b12676` is current as of 2026-11-24. Newer releases are fine; see "Upgrading" below.

```bash
TAG=b12676
CUDA=12.8        # or 12.8, see above
cd /tmp
B=https://github.com/ggml-org/llama.cpp/releases/download/$TAG
curl -fLO $B/llama-$TAG-bin-ubuntu-cuda-$CUDA-x64.tar.gz
curl -fLO $B/cudart-llama-$TAG-bin-ubuntu-cuda-$CUDA-x64.tar.gz

sudo tar -xzf llama-$TAG-bin-ubuntu-cuda-$CUDA-x64.tar.gz -C /opt/llama.cpp
# CUDA runtime libraries go next to the binaries:
sudo tar -xzf cudart-llama-$TAG-bin-ubuntu-cuda-$CUDA-x64.tar.gz \
     -C /opt/llama.cpp/llama-$TAG --strip-components=1
sudo ln -sfn /opt/llama.cpp/llama-$TAG /opt/llama.cpp/current
rm /tmp/*llama-$TAG-*.tar.gz
```

Check that it sees the GPU:

```bash
LD_LIBRARY_PATH=/opt/llama.cpp/current /opt/llama.cpp/current/llama-server --list-devices
# expect: CUDA0: NVIDIA GeForce RTX 4090 (24xxx MiB, ... free)
```

## 3. Download the model

```bash
cd /srv/llm/models
sudo -u llm curl -fL -o Qwen3.8-27B-UD-Q4_K_XL.gguf \
  https://huggingface.co/unsloth/Qwen3.8-27B-GGUF/resolve/main/Qwen3.8-27B-UD-Q4_K_XL.gguf
```

The file is 17.7 GB. If the download is interrupted, add `-C -` to the command and rerun it to resume.

Verify it against the checksum Hugging Face publishes:

```bash
curl -fsSL https://huggingface.co/api/models/unsloth/Qwen3.8-27B-GGUF/tree/main \
  | jq -r '.[] | select(.path=="Qwen3.8-27B-UD-Q4_K_XL.gguf") | .lfs.oid'
sha256sum Qwen3.8-27B-UD-Q4_K_XL.gguf      # must print the same hash
```

## 4. API key

```bash
openssl rand -hex 32 | sudo tee /etc/llama/api-key >/dev/null
sudo chown root:llm /etc/llama/api-key && sudo chmod 640 /etc/llama/api-key
sudo cat /etc/llama/api-key      # copy it; the Mac needs it in guide 05
```

## 5. Server configuration

All tunables live in one file, so changes don't touch the service unit:

```bash
sudo tee /etc/llama/qwen.env >/dev/null <<'EOF'
LLAMA_ARGS=\
 --model /srv/llm/models/Qwen3.8-27B-UD-Q4_K_XL.gguf \
 --alias qwen3.8-27b \
 --host 0.0.0.0 --port 8080 \
 --api-key-file /etc/llama/api-key \
 --n-gpu-layers 99 \
 --ctx-size 131072 \
 --parallel 1 \
 --cache-ram 32768 \
 --flash-attn on \
 --cache-type-k q8_0 --cache-type-v q8_0 \
 --jinja \
 --temp 1.0 --top-p 0.95 --top-k 20 --min-p 0.0 \
 --presence-penalty 0.0 --repeat-penalty 1.0 \
 --metrics
EOF
```

The sampling values are the model card's recommended settings for thinking mode, which is on by default. Keep thinking on for coding: the measurements showed reasoning mistakes with it off.

## 6. systemd service

First install the GPU check, from this repo on the **Mac**:

```bash
scp scripts/box/require-gpu ubuntu-server:/tmp/ && ssh ubuntu-server 'sudo install -m 755 /tmp/require-gpu /usr/local/bin/require-gpu && rm /tmp/require-gpu'
```

Without a usable GPU, llama-server starts on the CPU and reports healthy, only very slowly. With the check, the service fails to start instead, logs the reason and tries again every 10 s. Then, on the box:

```bash
sudo tee /etc/systemd/system/llama-server.service >/dev/null <<'EOF'
[Unit]
Description=llama.cpp server
Wants=network-online.target
After=network-online.target nvidia-persistenced.service

[Service]
User=llm
Group=llm
EnvironmentFile=/etc/llama/qwen.env
Environment=LD_LIBRARY_PATH=/opt/llama.cpp/current
# refuse to start without the GPU (otherwise it runs on the CPU and looks healthy)
ExecStartPre=/usr/local/bin/require-gpu /opt/llama.cpp/current/llama-server
# $LLAMA_ARGS unquoted: systemd splits it into separate arguments
ExecStart=/opt/llama.cpp/current/llama-server $LLAMA_ARGS
Restart=on-failure
RestartSec=10
# hardening
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
ReadOnlyPaths=/srv/llm/models /etc/llama
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now llama-server
journalctl -u llama-server -f       # watch it load; Ctrl-C to stop watching
```

Loading takes about 10–30 s. Wait for a line like `server is listening on http://0.0.0.0:8080`. Also look for **no** warnings about a FlashAttention quant fallback or anything "slow". If you see one, the K/V cache types don't match.

```bash
nvidia-smi --query-gpu=memory.used,memory.total --format=csv
# expect roughly 21–22 GiB used of 24 GiB
```

## 7. Open the port to the LAN

```bash
sudo ufw allow from 192.168.100.0/24 to any port 8080 proto tcp comment 'llama-server from LAN'
sudo ufw status
```

## 8. Test from the Mac

```bash
KEY='<api key from step 4>'

curl -s http://192.168.100.15:8080/health          # {"status":"ok"}

# Anthropic Messages API (what Claude Code uses)
curl -s http://192.168.100.15:8080/v1/messages \
  -H "Authorization: Bearer $KEY" \
  -H "content-type: application/json" \
  -d '{"model":"qwen3.8-27b","max_tokens":512,
       "messages":[{"role":"user","content":"Write a Go function that reverses a string. Code only."}]}' \
  | jq '.content[] | select(.type=="text") | .text' -r

# wrong key must be rejected
curl -s -o /dev/null -w '%{http_code}\n' http://192.168.100.15:8080/v1/messages \
  -H "Authorization: Bearer wrong" -H "content-type: application/json" -d '{}'   # 401
```

Check that queueing works. Fire two requests at once, and the second waits for the first:

```bash
for i in 1 2; do
  ( time curl -s http://192.168.100.15:8080/v1/messages \
      -H "Authorization: Bearer $KEY" -H "content-type: application/json" \
      -d '{"model":"qwen3.8-27b","max_tokens":300,"messages":[{"role":"user","content":"Count to 50."}]}' \
      >/dev/null ) 2>&1 | grep real &
done; wait
# the second "real" time is about double the first; both succeed
```

## 9. Benchmark (optional)

Stop the service first, because the benchmark needs the whole GPU:

```bash
sudo systemctl stop llama-server
sudo -u llm env LD_LIBRARY_PATH=/opt/llama.cpp/current \
  /opt/llama.cpp/current/llama-bench \
  -m /srv/llm/models/Qwen3.8-27B-UD-Q4_K_XL.gguf \
  -ngl 99 -fa 1 -ctk q8_0 -ctv q8_0 -p 4096,16384 -n 256
sudo systemctl start llama-server
```

Reference numbers on a 4090: prompt processing ~2,600–3,000 t/s, generation ~47 t/s.

## Day-to-day

```bash
systemctl status llama-server
journalctl -u llama-server -n 100 --no-pager
curl -s -H "Authorization: Bearer $(sudo cat /etc/llama/api-key)" http://localhost:8080/metrics | grep -E 'requests_processing|requests_deferred'   # deferred = queued
free -h      # "used" includes the prompt cache (up to 32 GiB); buff/cache is reclaimable
```

## Upgrading llama.cpp

New releases come out several times a day. Upgrade on purpose, not automatically:

```bash
TAG=b12827; CUDA=12.8
# repeat the download and extract steps from section 2 with the new TAG, 

cd /tmp
B=https://github.com/ggml-org/llama.cpp/releases/download/$TAG
curl -fLO $B/llama-$TAG-bin-ubuntu-cuda-$CUDA-x64.tar.gz
curl -fLO $B/cudart-llama-$TAG-bin-ubuntu-cuda-$CUDA-x64.tar.gz

sudo tar -xzf llama-$TAG-bin-ubuntu-cuda-$CUDA-x64.tar.gz -C /opt/llama.cpp
# CUDA runtime libraries go next to the binaries:
sudo tar -xzf cudart-llama-$TAG-bin-ubuntu-cuda-$CUDA-x64.tar.gz \
     -C /opt/llama.cpp/llama-$TAG --strip-components=1
sudo ln -sfn /opt/llama.cpp/llama-$TAG /opt/llama.cpp/current
rm /tmp/*llama-$TAG-*.tar.gz

# then:
sudo systemctl restart llama-server
```

**Rollback:** point `current` back at the previous `llama-bXXXXX` directory and restart. Remove old directories once you're happy.

## Tuning knobs (edit `/etc/llama/qwen.env`, then `sudo systemctl restart llama-server`)

| If… | Change |
|---|---|
| Out of memory at start, or on the first long request | `--ctx-size 98304`, or `65536` |
| You want the maximum context | `--ctx-size 262144 --cache-type-k q4_0 --cache-type-v q4_0` (~22.2 GiB; still a matching pair) |
| You want speed over context (no Claude Code) | Add `--spec-type draft-mtp -md /srv/llm/models/mtp-Qwen3.8-27B-Q4_0.gguf -ngld 99` and drop context to `8192`. About 2× faster |
| The box needs RAM for other work | `--cache-ram 8192` (the default) or `0` to turn the prompt cache off. Re-used conversations then start slower |
| You run many parallel Claude Code sessions and have RAM to spare | Raise `--cache-ram` further, for example `49152`. Keep at least ~12 GB free for the OS |
| Answers ramble or repeat | `--presence-penalty 0.5` (the card allows 0–2; high values can cause language mixing) |

## Troubleshooting

- **`require-gpu: no usable NVIDIA GPU` in the journal:** the driver isn't working. Fix it with guide 03, Troubleshooting; the service then starts by itself within about 30 s, or after the reboot.
- **`error while loading shared libraries: libcudart.so.13`:** `LD_LIBRARY_PATH` is missing, or the cudart tarball wasn't extracted into the same directory.
- **`CUDA driver version is insufficient`:** you picked the CUDA 13.5 build but the driver supports an older CUDA. Use the `cuda-12.8` build.
- **Prompt processing is very slow while generation is normal:** the K and V cache types don't match. Check `qwen.env`.
- **`exceed_context_size_error` in the logs:** the client sent more than 128K tokens. Guide 05 configures Claude Code to compact earlier.
