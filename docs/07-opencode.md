# 07 — OpenCode (Mac) → Muse Glimmer 1.5 30B on the box

**Result:** [OpenCode](https://opencode.ai) 2 runs in a terminal on the Mac and can use only Muse Glimmer 1.5 30B on `192.168.100.15:8080`. Every other provider, including OpenCode's own free cloud models, is blocked. Like Pi (guide 06), it is a fully local agent you start yourself, separate from the Claude Code setup in guide 05.

**Starts from:** guide 04 finished, `curl http://192.168.100.15:8080/health` answers from the Mac, and you have the API key from guide 04, step 4.

## What to know about OpenCode first

- **This guide is for OpenCode 2** (2.4.2 as of 2026-11-28). Version 1 used a different config format (`provider`, `npm`, `options`). Examples written for version 1 won't match what's below.
- **It runs a background server.** The `opencode` command starts or reuses one shared server for your user account. That server owns sessions, config and tool execution. It reloads config files automatically, but environment variables only reach it through `opencode service set env`. That's why step 2 uses a key file.
- **It allows almost everything by default.** Edits and shell commands run without asking. Only reading `.env` files asks first. Step 3 adds a few prompts back.
- **It reads `~/.claude/CLAUDE.md` unless you give it its own file.** Without `~/.config/opencode/AGENTS.md` it falls back to your Claude Code global file. That file includes rtk notes that don't apply here, so step 5 creates an OpenCode-specific one.
- **Two requests at a time.** The box has two slots. OpenCode's own sub-agents, session titles, and any Pi or Claude Code `local-agent` jobs all share them, so further requests queue.

---

## 1. Install OpenCode

```bash
brew install anomalyco/tap/opencode-v2
opencode --version          # 2.x
```

Homebrew updates it with `brew upgrade`. Step 3 turns off OpenCode's own update prompts so the two don't overlap.

## 2. Save the API key

OpenCode and Pi (guide 06) read the key from one file. Skip this step if you already did it in guide 06.

```bash
mkdir -p ~/.config/ubuntu-server && chmod 700 ~/.config/ubuntu-server
printf '%s' '<api key from guide 04>' > ~/.config/ubuntu-server/api-key
chmod 600 ~/.config/ubuntu-server/api-key
```

`printf '%s'` writes the key without a trailing newline.

The config below reads the key with `{file:…}` instead of an environment variable. Environment variables would have to be set on OpenCode's background server separately (`opencode service set env`), which is easy to forget.

## 3. Configure the provider

```bash
mkdir -p ~/.config/opencode
cat > ~/.config/opencode/opencode.jsonc <<'EOF'
{
  "$schema": "https://opencode.ai/config.json",

  // Default model for new sessions: provider/model
  "model": "ubuntu-server/muse-glimmer-1.5-30b",

  // Two shared slots on the box: don't write summaries in parallel with the session
  "compaction": {
    "auto": true,
    "background": false,
    "buffer": "25%"
  },

  // Homebrew handles updates
  "update": "disable",

  // A few approval prompts on top of OpenCode's allow-all default
  "permissions": [
    { "action": "shell", "resource": "git push *", "effect": "ask" },
    { "action": "shell", "resource": "git commit *", "effect": "ask" },
    { "action": "external_directory", "resource": "*", "effect": "ask" }
  ],

  "providers": {
    "ubuntu-server": {
      "name": "ubuntu-server",
      "package": "@opencode/ai/providers/openai-compatible",
      "settings": {
        "baseURL": "http://192.168.100.15:8080/v1",
        "apiKey": "{file:~/.config/ubuntu-server/api-key}",
        // A cold 100K-token prompt plus long thinking can take minutes
        "headerTimeout": 600000
      },
      "compatibility": {
        "maxTokensField": "max_tokens"
      },
      "models": {
        "muse-glimmer-1.5-30b": {
          "name": "Muse Glimmer 1.5 30B (ubuntu-server)",
          "modelID": "muse-glimmer-1.5-30b",
          "capabilities": {
            "tools": true,
            "input": ["text"],
            "output": ["text"],
            "reasoning": { "supported": true }
          },
          "limit": {
            "context": 262144,
            "output": 32768
          },
          "cost": { "input": 0, "output": 0 },
          "compatibility": {
            "reasoningField": "reasoning_content"
          },
          "body": {
            "temperature": 1.0,
            "top_p": 0.95,
            "top_k": 64,
            "min_p": 0.0
          }
        }
      }
    }
  },

  // Local only: block every provider except the box
  "policies": [
    { "action": "provider.use", "resource": "*", "effect": "deny" },
    { "action": "provider.use", "resource": "ubuntu-server", "effect": "allow" },
    // Web search goes to cloud services (Exa, Tavily, ...). Remove this line to allow it.
    { "action": "websearch.use", "resource": "*", "effect": "deny" }
  ]
}
EOF
```

What each part does:

| Setting | Why |
|---|---|
| `package: …/openai-compatible` | llama-server speaks the OpenAI chat API. OpenCode has built-in discovery for Ollama, LM Studio and vLLM, but not llama.cpp, so the model is listed explicitly |
| `baseURL` ends in `/v1` | Where llama-server's OpenAI-compatible API lives |
| `apiKey: "{file:…}"` | Replaced with the file's contents when the config loads |
| `headerTimeout: 600000` | The default 5-minute wait for the first response byte is too short for a cold, near-full 256K prompt. 10 minutes is generous |
| `maxTokensField: "max_tokens"` | OpenCode otherwise sends `max_completion_tokens`. `max_tokens` is the field llama.cpp has always accepted |
| `models` key and `modelID` | The key is the name inside OpenCode (`ubuntu-server/muse-glimmer-1.5-30b`). `modelID` is what's sent to the server: the `--alias` from guide 04c |
| `capabilities.input: ["text"]` | Guide 04 doesn't load the vision projector. Without this, OpenCode assumes the model takes images |
| `reasoning.supported: true` | Tells OpenCode the model thinks. Thinking is on by default on the server, as guide 04 recommends |
| `limit` | Without these, OpenCode assumes a 200K context and compacts far too late |
| `reasoningField: "reasoning_content"` | The field llama.cpp streams thinking in. OpenCode shows it and sends it back with later turns |
| `body` | The model card's thinking-mode sampling, the same values as the server defaults. Merged into every request so OpenCode can't override them |
| `policies` | `provider.use` deny-all, then allow `ubuntu-server` (the last match wins). This hides OpenCode's free cloud models and anything a saved account or environment variable would enable |

## 4. The behaviour settings, and a check

The top of the file also sets compaction, updates and permissions:

- **`background: false`.** By default OpenCode writes the compaction summary ahead of time, alongside the session. That summary request takes the second slot, or waits if a `local-agent` job holds it, and slows your session down while a long summary is generated, at a moment you didn't choose. With `false`, the summary is written only when compaction is due.
- **`buffer: "25%"`.** Compaction starts at about 197K of the 256K. The default 15% would start at about 223K, which leaves little more than a 32K answer needs.
- **`permissions`.** OpenCode then asks before committing, pushing, or touching files outside the project folder. Everything else still runs without prompts. Remove rules you find noisy.
- **`update: "disable"`.** Homebrew does the updating, so OpenCode doesn't prompt to update itself as well.

Check that the config loads and the box answers:

```bash
opencode run --model ubuntu-server/muse-glimmer-1.5-30b "Reply with just: ok"
```

The `run` command should print `ok` (after the thinking, if shown). An error about JSON or an unknown field means a typo in the file.

## 5. Your global rules

Create OpenCode's own global instructions file. Its presence also stops the fallback to `~/.claude/CLAUDE.md`:

```bash
cat > ~/.config/opencode/AGENTS.md <<'EOF'
# Global rules

- Every code change ships with tests. For a bug fix, add a regression test
  that fails without the fix.
- Run the relevant tests/build and report the actual result.
- Do not commit or push unless asked.
- Never add AI/assistant attribution anywhere (commit messages, code
  comments, docs, PR text).
EOF
```

Edit it to taste. Project `AGENTS.md` files load on top of it. In a project that only has a `CLAUDE.md`, OpenCode reads that instead.

## 6. First run

In a git repo:

```bash
cd ~/some/repo
opencode
```

The model shown should be **Muse Glimmer 1.5 30B (ubuntu-server)**. `/models` should list only that one model. If it lists others, the `policies` block didn't load: check the file for typos.

Ask something small, for example: *"List the files in this repo and explain what the main package does."*

What to expect:

- **First answer:** about 10 s before text appears. OpenCode's system prompt and tool definitions are larger than Pi's.
- **Later turns:** a few seconds each, thanks to the server's prompt cache.
- **Generation speed:** about 47 tokens/s. Thinking appears first.
- OpenCode's hidden `title` agent names each new session with a short extra request to the same model. It uses the second slot, or waits in the queue.

Then a test with tools: *"Add a function that reverses a string, with a table-driven test, and run the test."* Check `git diff` afterwards.

Besides the default **build** agent, OpenCode ships a **plan** agent that can read and think but not edit files. Use it to have the model propose an approach before letting **build** change anything.

## 7. The box is offline (evenings)

Requests fail with a connection error after a few retries. The policy blocks every other provider, so OpenCode won't silently switch to a cloud model. Start a new session or resend once Ubuntu is back.

## Upgrading

```bash
brew upgrade opencode-v2
opencode service restart       # the background server keeps the old version until restarted
```

## Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| `401` / unauthorized | The key file is wrong or empty. `wc -c ~/.config/ubuntu-server/api-key` should print `64`. A missing file is replaced with an empty string, not reported as an error |
| `Model unavailable: ubuntu-server/muse-glimmer-1.5-30b` | Typo in the `models` key, or the `provider.use` allow line doesn't say `ubuntu-server` |
| `/models` shows cloud or free models | The `policies` block is missing or invalid. Invalid statements are dropped with a warning in the server log |
| Connection refused / timeout | The box is off, the service is down (`ssh ubuntu-server systemctl status llama-server`), or the firewall (guide 04 §7) |
| Requests time out on very long prompts | Raise `headerTimeout` further, or compact earlier (`buffer: "30%"`) |
| `exceed_context_size_error` | `limit` is missing, so OpenCode assumes 200K. Check the model's `limit` block |
| The model tries to read images | `capabilities.input` is missing, so OpenCode assumed image input |
| A config change has no effect | Config reloads automatically, but a request already running keeps its old settings. If in doubt: `opencode service restart` |
| Session stalls mid-task for a long time | Check `journalctl -u llama-server -f` on the box. Another client (Pi, a Claude Code `local-agent` job) may be holding both slots |
