# 05 — Claude Code (Mac) → local sub-agents on the box

**Result:** your normal Claude Code sessions keep using Anthropic models
through rtk, exactly as today. They gain a **`local-agent`** sub-agent
that hands self-contained tasks (write or run tests, implement a
well-specified piece) to a headless Claude Code session running on Qwen
3.8 27B on the box. When the box is off (you're in Windows), only that
sub-agent is unavailable, and Claude does the work itself.

**Starts from:** guide 04 finished, `curl http://192.168.100.15:8080/health`
answers from the Mac, and you have the API key from guide 04, step 4.

## How it fits together

```
Claude Code (Mac, Opus) ──ANTHROPIC_BASE_URL──▶ rtk proxy :18731 ──▶ Anthropic      (unchanged)
      │
      │ delegates via the "local-agent" sub-agent → MCP tool mcp__local__run_agent
      ▼
localagents (MCP server, on the Mac)
      │ starts a headless `claude` job in your repo (or a git worktree)
      │ with its own env: ANTHROPIC_BASE_URL → localagents' shim → the box
      ▼
llama-server on 192.168.100.15:8080 (Qwen 3.8 27B, 128K, one request at a time + queue)
```

The tool is [localagents](https://github.com/ccebelenski/localagents)
(MIT). These parts of it matter for your setup. All were checked in its
source at commit `e31b559` (2026-11-18):

- **It doesn't touch rtk.** Each job gets its own environment
  (`ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN`, and all model names
  pointed at the local model). Jobs load only `project` and `local`
  settings (`setting_sources: [project, local]`). Your
  `~/.claude/settings.json`, with rtk's `ANTHROPIC_BASE_URL` and hooks, is
  **not** loaded into jobs.
- **It fixes the Claude Code ↔ Qwen rough edges for you:**
  - It sets `CLAUDE_CODE_ATTRIBUTION_HEADER=0` per job, so the server's
    prompt cache keeps working.
  - It folds Claude Code's mid-conversation system messages into the
    prompt. Without that, Qwen's chat template rejects the request with
    *"System message must be at the beginning"*.
  - It tells the job the model's real context window (128K, read from the
    server), so Claude Code compacts in time instead of dying on
    `exceed_context_size_error`.
- **Queueing:** it reads the server's slot count (`/slots`) and queues
  jobs itself. With one slot, a second job waits its turn.
- **Isolation:** each job can run in its own **git worktree**
  (`isolation: worktree`). Its changes come back as a diff for the main
  session to review.
- **Box offline:** `list_models` shows the endpoint as down, and
  `run_agent` returns `model_unavailable` instead of hanging.

---

## 1. Prerequisites on the Mac

```bash
brew install uv
python3 --version      # 3.12+ needed; you have 3.12.6
claude --version       # auto-backgrounding needs 2.1.212 or newer
```

## 2. Install localagents (pinned)

```bash
mkdir -p ~/src && cd ~/src
git clone https://github.com/ccebelenski/localagents.git
cd localagents
git checkout e31b559          # the commit this guide was written against
uv tool install -e .
localagents --help            # the command is on PATH
```

To upgrade later: `git pull && uv tool install -e . --force`, then run
`/mcp` → reconnect in Claude Code (a running MCP server keeps its old code
until you do).

## 3. Check the box from the Mac

```bash
export ubuntu_server_key='<api key from guide 04>'
localagents check --url http://192.168.100.15:8080 --api-key "$ubuntu_server_key"
```

It should identify **llama.cpp**, the model, and a **131072** window, and
print a suggested `models.yaml` entry. If it lists missing launch flags,
add them to `/etc/llama/qwen.env` on the box (guide 04 already includes
`--metrics`, which localagents needs).

## 4. Configuration file

```bash
mkdir -p ~/.config/localagents
cp models.example.yaml ~/.config/localagents/models.yaml
chmod 600 ~/.config/localagents/models.yaml      # it will hold the API key
```

Edit `~/.config/localagents/models.yaml`. Keep the example's `defaults:`
block, apply the changes below, and **replace the whole `endpoints:`
section**:

```yaml
defaults:
  model: qwen3.8-27b                 # the --alias from guide 04
  permission_mode: acceptEdits
  allowed_tools: [Read, Edit, Write, Glob, Grep, Bash, WebFetch]
  disallowed_tools: [Agent, Task]    # local jobs may not spawn their own sub-agents
  setting_sources: [project, local]  # keep: "user" would pull in ~/.claude/settings.json (rtk)
  max_turns: 60
  timeout_s: 1800
  probe_timeout_s: 2.5
  job_retention_days: 7
  bash_timeout_s: 600
  bash_max_timeout_s: 1800
  system_prompt_append: |
    You are running as a delegated sub-agent on a local model. Work only on the task you were given.
    Rules that always apply:
    - Every code change ships with tests. For a bug fix, add a regression test.
    - Run the relevant tests/build and include the actual result in your report.
    - Do not commit, push, or create branches; the coordinating session does that.
    - Never add AI/assistant attribution anywhere (code comments, docs, messages).
    Finish with a concise report: files changed, how you verified, what you could not complete.

endpoints:
  ubuntu-server:
    base_url: http://192.168.100.15:8080
    backend: llama.cpp
    host: ubuntu-server
    api_key: <api key from guide 04>
```

**Why `system_prompt_append` repeats your rules:** jobs don't load your
`~/.claude/CLAUDE.md`. Loading it would mean adding `user` to
`setting_sources`, which would also load the rtk base URL. So your
standing rules (tests with every change, no AI attribution) are copied
here instead. Project `CLAUDE.md` files **are** loaded.

Validate it:

```bash
localagents check --config ~/.config/localagents/models.yaml
# config: ok, endpoint ubuntu-server: ok  (warn if the box is currently off; that's fine)
```

## 5. Register it with Claude Code

```bash
claude mcp add --scope user local -- localagents --config "$HOME/.config/localagents/models.yaml"
```

**Auto-background delay.** A blocking `run_agent` call moves to the
background after 10 s, so your main session isn't frozen while the local
job works. Add one key to `~/.claude/settings.json`, **leaving the rtk
`ANTHROPIC_BASE_URL` and hooks as they are**:

```bash
cp ~/.claude/settings.json ~/.claude/settings.json.bak-localagents
jq '.env.CLAUDE_CODE_MCP_AUTO_BACKGROUND_MS = "10000"' ~/.claude/settings.json.bak-localagents \
  > ~/.claude/settings.json
jq .env ~/.claude/settings.json
# {"ANTHROPIC_BASE_URL": "http://127.0.0.1:18731", "CLAUDE_CODE_MCP_AUTO_BACKGROUND_MS": "10000"}
```

**The relay sub-agent** (`local-agent`). It runs on Haiku through your
normal rtk → Anthropic path. All it does is start the job, wait, and hand
back the result:

```bash
mkdir -p ~/.claude/agents
ln -s /Users/denys/Archive/OpenSource/localagents/agents/claude-code/local-agent.md ~/.claude/agents/local-agent.md
```

Restart Claude Code (or `/mcp` → reconnect), then check:

```bash
localagents check     # claude-code: ok, auto-background: ok, relay: ok
```

## 6. Tell the main agent when to delegate

Add this to your global `~/.claude/CLAUDE.md`. It is your file, so add it
yourself and adjust it to taste:

```markdown
## Local sub-agents (Qwen 3.8 27B on ubuntu-server)

A local model is available through the `local-agent` sub-agent (localagents MCP, tools `mcp__local__*`).
Use it for self-contained, well-specified work:
- writing or extending tests for a given package/file, and running them
- implementing an isolated piece with a clear interface and acceptance criteria
- mechanical changes (renames, boilerplate, fixture updates) across a few files

How:
- Call `mcp__local__list_models` first. If `ubuntu-server` is down or not serving, do the work yourself (normal sub-agent) and say so in one line.
- Start the prompt with `model: qwen3.8-27b` and `isolation: worktree`, then `---`, then a self-contained brief: goal, files, constraints, how to verify.
- One local job at a time is the norm (the box has one slot; extra jobs queue).
- Review the returned diff yourself before applying or committing it. Never commit local-agent output unreviewed.

Do not delegate: architecture or design decisions, anything security-sensitive, cross-cutting refactors, or tasks needing the conversation's context.
```

## 7. Smoke test

In a throwaway git repo on the Mac:

```bash
mkdir -p /tmp/la-smoke && cd /tmp/la-smoke && git init -q && go mod init smoke 2>/dev/null
printf 'package smoke\n\nfunc Reverse(s string) string { return "" }\n' > reverse.go
git add -A && git commit -qm init
claude
```

Ask: *"Use the local-agent to implement Reverse in reverse.go (rune-safe)
with a table-driven test, in a worktree."*

What to expect:
- Claude calls `list_models`, then starts `local-agent`. After about 10 s
  the job moves to the background (`/tasks` shows it).
- The first turn takes about 10 s: roughly 20K prompt tokens on a cold
  cache. Later turns take a few seconds each.
- On the box, `journalctl -u llama-server -f` shows the requests.
  Prompt-cache reuse appears as only the new tokens being processed on
  each turn.
- The job record comes back with the changed files (`diff_files`) and the
  test result. Claude reviews the diff.

**The evening test** (box offline):

```bash
ssh ubuntu-server sudo systemctl stop llama-server
```

Ask for another local task. Claude should see `ubuntu-server` down in
`list_models` and do the task itself. Then
`ssh ubuntu-server sudo systemctl start llama-server`.

## 8. Watching jobs

- `localagents` serves a monitor page at **http://127.0.0.1:8765**
  (localhost only, no login): running jobs, queue, tokens, compactions.
- Optional status line: add its two lines to your status line script, as
  `INSTALL.md` §4a.4 in the checkout describes.
- **Compactions** on a job mean the task outgrew 128K. Split the task into
  smaller briefs rather than raising the context.

## 9. Optional, experimental: rtk delegation tasks → the box

rtk 1.2.0 can hand three narrow, single-shot jobs to a model you configure:
summarise an oversized file read (`summarize`), write a file from a spec
and reference (`generate`), and condense a command's output (`digest`).
These are **not** agentic: the model gets no tools. This setup is
untested: the config keys below come from rtk's built-in text,
**not** its documentation.

Your current `~/Library/Application Support/rtk/pipeline.toml` is:

```toml
schema_version = 1

[pipeline]
extends = "rtk:proxy"
```

Before enabling it:

1. Check how rtk combines presets (`rtk pipeline show`) and whether
   `rtk:delegate-reads` can be layered onto `rtk:proxy`.
2. Bind an upstream pointing at the box. `base_url` is the key in
   question; `rtk pipeline validate` must accept it:
   ```toml
   [upstream.ubuntu-server]
   provider    = "anthropic"            # llama-server speaks /v1/messages
   model       = "qwen3.8-27b"
   base_url    = "http://192.168.100.15:8080"
   api_key_env = "ubuntu-server_KEY"

   [task.bulk-read]
   upstream = "ubuntu-server"
   ```
3. Run `rtk pipeline eval` (shadow mode, changes nothing) first, on real
   sessions.
4. **Test with the box off.** rtk's own text warns that a route to a dead
   upstream "will fail when it fires". If that breaks reads while you're
   in Windows, leave this off.

Skip this section entirely if you don't want to experiment. The local
sub-agent above doesn't depend on it.

## Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| `local` MCP server missing in `/mcp` | Restart Claude Code; `claude mcp list`; check the `--config` path is absolute |
| `model_unavailable` while the box is on | Wrong `api_key` in models.yaml, or the firewall (guide 04 §7). Run `localagents check --config …` |
| Every turn is slow (~20 s+) | The prompt cache isn't reused. Check llama-server logs; confirm localagents is up to date (the shim keeps the prompt append-only) |
| Job edits files but reports wrong contents | A tool-result formatting problem; update localagents and llama.cpp (both fix template issues often) |
| Main session freezes during a job | `CLAUDE_CODE_MCP_AUTO_BACKGROUND_MS` isn't set, or Claude Code is older than 2.1.212 |
| Local job's traffic shows up in rtk / Anthropic usage | `setting_sources` was changed to include `user`. Revert it |
