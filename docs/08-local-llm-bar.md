# 08 — local-llm-bar: GPU and llama-server monitor in the menu bar

**Result:** a live monitor in the Mac menu bar: current tok/s (writing, or prompt reading with a document icon), GPU temperature, power in W, and the highest fan %. Click it for a popover with four charts of the last hour. When the box is off or in Windows, no icon shows at all.

**Starts from:** guide 04 finished, llama-server running on `192.168.100.15:8080` with an API key, and SSH to the box as `ubuntu-server` working (guide 02).

## What it shows

- **Menu bar:** current tok/s while writing, or a document icon while the model reads a prompt. GPU temperature (the thermometer turns orange at ≥ 75 °C, red at ≥ 83 °C), power in W, and the highest fan %.
- **Box off or in Windows:** no icon at all. The monitor says nothing rather than showing stale or zero values.
- **Click → popover:** four charts of the last hour (tokens/s, temperature, power, fans), with 5m / 15m / 1h views.
- One popover note: while the popover is open, the menu bar numbers freeze. The charts keep updating live. SwiftBar redraws an open popover whenever the plugin output changes, so the numbers would jump around. They unfreeze about 5 s after you close it.

The source is public: [github.com/denis-osochenko/local-llm-bar](https://github.com/denis-osochenko/local-llm-bar). The commands below copy my local clone to the box and build it there with `go build`.

**Why not llama-server's `/metrics`?** That endpoint resets its gauges for other readers, e.g. the localagents MCP server (guide 05). So local-llm-bar never calls `/metrics`. It reads `/slots` and `/v1/models` with the API key.

## 1. Install the monitor service on the box

These are the steps I ran on 2026-12-11:

```bash
# once: Go and a C compiler (go-nvml uses cgo)
sudo apt install golang-go build-essential

# from the Mac: copy the source to the box
rsync -a --delete --exclude .git --exclude .claude --exclude .superpowers ~/Archive/Pet/local-llm-bar/ ubuntu-server:src/local-llm-bar/

# on the box: build and install
cd ~/src/local-llm-bar
go build -o /tmp/local-llm-bar .
sudo install -m 755 /tmp/local-llm-bar /usr/local/bin/local-llm-bar
sudo useradd --system --no-create-home --shell /usr/sbin/nologin local-llm-bar
sudo install -d -m 755 /etc/local-llm-bar
sudo install -m 644 deploy/local-llm-bar.env.example /etc/local-llm-bar/env
sudo install -m 644 deploy/local-llm-bar.service /etc/systemd/system/local-llm-bar.service
sudo ufw allow from 192.168.100.0/24 to any port 8090 proto tcp comment "local-llm-bar from LAN"
sudo systemctl daemon-reload
sudo systemctl enable --now local-llm-bar
```

The env file at `/etc/local-llm-bar/env` holds:

```
ARGS=-listen :8090 -llama-url http://127.0.0.1:8080 -api-key-file /etc/llama/api-key
```

The unit runs as user `local-llm-bar` with `SupplementaryGroups=llm`, the group that can read `/etc/llama/api-key` (mode `root:llm`, 640). It's a hardened unit: `ProtectSystem=strict`, and `DevicePolicy=closed` with only the NVIDIA device nodes allowed.

## 2. Verify on the box

```bash
systemctl is-active local-llm-bar    # active
journalctl -u local-llm-bar -n 5     # shows "starting" and "llama-server available"
```

## 3. Install the SwiftBar plugin on the Mac

```bash
brew install --cask swiftbar   # already installed: SwiftBar 2.1.1
mkdir -p ~/Library/Application\ Support/SwiftBar/Plugins
sed 's/\[BOX=192.168.1.10:8090\]/[BOX=192.168.100.15:8090]/' ~/Archive/Pet/local-llm-bar/swiftbar/local-llm-bar.2s.sh > ~/Library/Application\ Support/SwiftBar/Plugins/local-llm-bar.2s.sh
chmod +x ~/Library/Application\ Support/SwiftBar/Plugins/local-llm-bar.2s.sh
defaults write com.ameba.SwiftBar PluginDirectory -string "$HOME/Library/Application Support/SwiftBar/Plugins"
# hide SwiftBar's own icon, or "box off" still leaves an icon
defaults write com.ameba.SwiftBar StealthMode -bool YES
defaults write com.ameba.SwiftBar HideSwiftBarIcon -bool YES
osascript -e 'quit app "SwiftBar"'; open -a SwiftBar
```

The `sed` fills in the box address. The plugin refreshes every 2 s with a 1 s timeout, and prints nothing when the box doesn't answer — that's what makes the icon disappear when the box is off.

With the icon hidden, SwiftBar's preferences open by launching the app again (`open -a SwiftBar`).

## 4. Verify from the Mac

```bash
curl -s http://192.168.100.15:8090/swiftbar
# :gauge.with.needle: 0 :thermometer.medium: 42° :bolt.fill: 20 :fan.fill: 32% | sfcolor1=…
```

That's the SwiftBar menu output. And `http://192.168.100.15:8090/` opens the charts in a browser.

## Updating later

Rerun the rsync from step 1, then on the box:

```bash
cd ~/src/local-llm-bar
go build -o /tmp/local-llm-bar .
sudo install -m 755 /tmp/local-llm-bar /usr/local/bin/local-llm-bar
sudo systemctl restart local-llm-bar
```

## What I measured (2026-12-11)

- **Overhead:** running the monitor changed generation speed by under 0.3% — about 173 tok/s with and without it.
- **Prompt-reading speed** shown by the monitor matches llama-server's own timing within ±10% on a long (90K-token) prompt.

## Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| No icon | The box is off or in Windows, or the service isn't answering. `systemctl is-active local-llm-bar` on the box, then `curl -s http://192.168.100.15:8090/swiftbar` from the Mac |
| Menu bar numbers frozen | Expected while the popover is open; they unfreeze ~5 s after closing it |
| SwiftBar preferences won't open from the menu | The icon is hidden (`HideSwiftBarIcon`); open them with `open -a SwiftBar` |