# Local LLM box — setup guides

Goal: an RTX 4090 PC dual-booting Windows (Samsung 990 Pro, M.2) and Ubuntu Server
(Samsung 9100 Pro 1 TB, PCIe 5.0 slot M2_1). Ubuntu serves a local model (Qwen 3.8 27B) on the LAN. On
the Mac, Claude Code runs on Anthropic models and hands simple, isolated
tasks to sub-agents that use the local model.

Boot strategy: **two completely separate drives, no shared bootloader.**
Each drive has its own EFI partition. Ubuntu is the default boot entry in
the UEFI; press **F11** at power-on to choose Windows, or run `win` (guide 02 §8) to reboot into Windows once
from the Mac. No GRUB menu is used to pick between operating systems.

| # | Guide | Status |
|---|-------|--------|
| 01 | [Install Ubuntu Server](01-install-ubuntu-server.md) | ready |
| 02 | [Base system: fixed IP, SSH, firewall, updates](02-base-system.md) | ready |
| 03 | [NVIDIA driver (Secure Boot on)](03-nvidia-driver.md) | ready |
| 04 | [Inference server: llama.cpp + Qwen 3.8 27B, 128K](04-inference-server.md) | ready |
| 05 | [Claude Code (Mac) → local sub-agents via localagents](05-claude-code-local-subagents.md) | ready |
| 06 | [Pi (Mac) → local model, standalone](06-pi.md) | ready |
| 07 | [OpenCode (Mac) → local model, standalone](07-opencode.md) | ready |
