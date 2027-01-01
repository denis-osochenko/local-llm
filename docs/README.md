# Local LLM box — setup guides

> **Disclaimer.** These guides are written for **my** hardware, network and workflow: exact parts, versions, IP addresses, paths and trade-offs. They are not a general recipe. If you want to build something similar, give the guides to an AI assistant together with your own hardware, operating systems, network and goals, and ask it to adapt each step. Check every command before you run it.

## Why

- **Cheaper Claude Code.** I work in Claude Code on Anthropic models all day. Many sub-tasks are small and self-contained: write tests for a given file, implement an isolated piece with a clear interface, do a mechanical rename. A local model can do those for free, while the main agent on Anthropic models plans, delegates and reviews every result.
  - **Update, January 2027: the saving turned out to be small.** From 10 to 31 December 2026 the local model ran 206 jobs, and the same tokens on Haiku 5.5 would have cost about $5 at API prices. Claude also spends tokens on describing each task and reviewing each result. My [benchmark of 15 ways to build a feature](https://www.linkedin.com/pulse/what-best-way-write-code-claude-2027-can-local-model-gaming-denys-edcnf/) found no evidence that a local model is worth using instead of Haiku.
- **Hardware I already own.** My gaming PC has an RTX 4090 that sits idle during the day. Running the model on it costs nothing extra.
- **Windows stays.** I still play games on that PC in the evenings, with Secure Boot on for anti-cheat. So the PC dual-boots: Ubuntu by default, Windows when I want it. While it runs Windows, the local model is offline, and that's fine.

## Hardware

| Part | Model | Role |
|---|---|---|
| Motherboard | ASRock X670E Pro RS | |
| CPU | AMD Ryzen 7 7800X3D | |
| RAM | 64 GB | Up to half of it holds llama-server's prompt cache |
| GPU | NVIDIA RTX 4090, 24 GB | Runs the model |
| Ubuntu drive | Samsung 9100 Pro 1 TB, PCIe 5.0 slot M2_1 | Ubuntu Server 26.04.1 LTS |
| Windows drive | Samsung 990 Pro, M.2 | Windows (games) |
| Laptop | MacBook Pro, M1 Max, 64 GB, macOS 27 | Where I work: Claude Code, Pi, OpenCode |
| Network | Wired LAN `192.168.100.0/24` | The box has a fixed address, `192.168.100.15` |

## How

```
Mac (MacBook Pro)                                  Box (Ubuntu Server, RTX 4090)

Claude Code ── main agent on Anthropic models
   └─ localagents MCP ── HTTP on the LAN + key ──▶ llama-server :8080
Pi, OpenCode ────────── HTTP on the LAN + key ──▶   Muse Glimmer 1.5 30B (4-bit), 2 × 256K context
win ─────────────────── SSH ───────────────────▶ reboot into Windows once
```

- **Boot:** two completely separate drives, no shared bootloader. Each drive has its own EFI partition. Ubuntu is the default boot entry in the UEFI; press **F11** at power-on to choose Windows, or run `win` (guide 02 §8) to reboot into Windows once from the Mac. No GRUB menu is used to pick between operating systems.
- **Driver:** Canonical's signed NVIDIA modules, so Secure Boot stays on for Windows games.
- **Model server:** llama.cpp's pre-built CUDA release. Two requests at a time; extra requests wait in a queue. It speaks both the Anthropic and the OpenAI API, requires an API key, and the firewall allows it from the LAN only.
- **Model:** Muse Glimmer 1.5 30B (dense), 4-bit (Unsloth `UD-Q4_K_XL`), two slots with a 256K-token context each, DFlash drafting at depth 7, all on the 4090 (21.5 GB of 24 GB used). Measured: about 140–190 tokens/s writing in real jobs, about 2,800–3,500 tokens/s reading a prompt. Replaced Qwen4 35B-A3B on 2027-01-01 after guide 04c's [benchmark](notes/2027-01-01-muse-glimmer-benchmark.md) (Qwen4 and Qwen 3.8 27B kept on disk for rollback).
- **GPU check:** llama-server starts only if it can use the GPU. Otherwise it would run on the CPU and still report healthy.
- **Claude Code delegation:** the main agent hands tasks to local sub-agents through the localagents MCP server, not through a routing proxy. Claude Code's proxy slot (`ANTHROPIC_BASE_URL`) is already taken by RTK, which cuts token use and works with both Anthropic models and the local model out of the box.
- **Other clients:** Pi and OpenCode run on the Mac against the local model only.

## Guides

Follow them in order.

| # | Guide | Status |
|---|-------|--------|
| 01 | [Install Ubuntu Server](01-install-ubuntu-server.md) | ready |
| 02 | [Base system: fixed IP, SSH, firewall, updates](02-base-system.md) | ready |
| 03 | [NVIDIA driver (Secure Boot on)](03-nvidia-driver.md) | ready |
| 04 | [Inference server: llama.cpp + Qwen 3.8 27B, 128K](04-inference-server.md) | ready (base install; model now replaced by 04c) |
| 04b | [Switch to Qwen4 35B-A3B, benchmarked against the 27B](04b-qwen4-35b-a3b.md) | done 2026-12-10 (now the rollback) |
| 04c | [Switch to Muse Glimmer 1.5 30B, benchmarked against Qwen4](04c-muse-glimmer-1.5.md) | done 2027-01-01 |
| 05 | [Claude Code (Mac) → local sub-agents via localagents](05-claude-code-local-subagents.md) | ready |
| 06 | [Pi (Mac) → local model, standalone](06-pi.md) | ready |
| 07 | [OpenCode (Mac) → local model, standalone](07-opencode.md) | ready |
| 08 | [local-llm-bar: GPU + llama-server monitor in the menu bar](08-local-llm-bar.md) | done 2026-12-11 |

Scripts: `scripts/box/win` and `scripts/mac/win` (the `win` command from guide 02) and `scripts/box/require-gpu` (the GPU check from guide 04 §6), with tests in `scripts/tests/`.
