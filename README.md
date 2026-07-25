# Master Hand

<p align="center">
  <img src=".github/social-preview.png" alt="Master Hand project artwork" width="640">
</p>

<p align="center">
  <strong>Models as helpers, not autopilot.</strong><br>
  Ask for context-aware suggestions, review the help, then approve what should happen.
</p>

<p align="center">
  <a href="https://github.com/artie-mortus/Master-Hand/actions/workflows/ci.yml"><img src="https://github.com/artie-mortus/Master-Hand/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
</p>

> [!WARNING]
> Experimental plugin. Vibe-coded, lightly reviewed, and not yet hardened. Keep backups and review every approved action.

## What Master Hand is

Master Hand is not an autonomous coding agent. It is a helper layer you open when you want a second set of eyes: give it a goal, let local context and optional models suggest next steps, then choose what to do.

| Feature | What it does |
| --- | --- |
| **Repo-aware next steps** | Combines current buffer contents, buffers, diagnostics, git changes, recent edits, ripgrep hits, tree-sitter symbols, and a bounded repo index. |
| **Approval boundary** | Suggestions are advisory; diffs, commands, and agent handoffs require explicit approval. |
| **Model optional** | Works with local heuristics only, local Ollama, Ollama Cloud, OpenAI-compatible APIs, OpenRouter, Anthropic, Pi, or login-backed CLI subscriptions (Codex/Claude/Gemini). |
| **Goal steering** | `:MHGoal` sets long-term direction; `:MHNext` pins the short-term next step, or Master Hand infers it from repo state. |
| **Agent handoff** | Approved suggestions can go to pi, Codex, tmux, Zellij, a Neovim terminal, or a custom argv command. |

## Project resources

- Change history: [`CHANGELOG.md`](CHANGELOG.md)
- Release checklist: [`.github/RELEASE_CHECKLIST.md`](.github/RELEASE_CHECKLIST.md)
- Presentation artwork: [`.github/social-preview.png`](.github/social-preview.png)

## Install

lazy.nvim, zero config:

```lua
{
  "artie-mortus/Master-Hand",
  name = "master-hand",
  cmd = { "MH", "MasterHand", "MHSuggest", "MHPlan", "MHSend" },
  opts = {},
}
```

With no `model` config, the provider is auto-detected at setup: the first available of the `pi`/`codex`/`claude`/`gemini` CLIs, then the `ANTHROPIC_API_KEY`/`OPENAI_API_KEY`/`OPENROUTER_API_KEY` environment variables, then local Ollama. When nothing is found, local heuristic suggestions still work and the sidebar points at `:MHModel`. The sidebar model line shows what was detected.

Explicit model choice (skips detection):

```lua
-- Pi suggestions, then your configured Ollama Cloud fallback
{
  "artie-mortus/Master-Hand",
  name = "master-hand",
  cmd = { "MH", "MasterHand", "MHSuggest", "MHPlan", "MHSend" },
  opts = {
    model = {
      provider = "pi",
      fallback = {
        provider = "ollama-cloud",
        name = "your-ollama-cloud-model", -- required when Pi is unavailable
      },
    },
  },
}

-- with explicit agent/model choices
{
  "artie-mortus/Master-Hand",
  name = "master-hand",
  cmd = { "MH", "MasterHand", "MHSuggest", "MHPlan", "MHSend" },
  keys = { { "<leader>mh", "<cmd>MH<cr>", desc = "Master Hand" } },
  opts = {
    proactivity = "passive",
    model = {
      provider = "pi",
      fallback = { provider = "ollama-cloud", name = "your-ollama-cloud-model" },
    },
    -- Full repo context powers suggestions; tighten this for sensitive repos.
    privacy = { remote_context = "full" }, -- full | metadata | disabled
    -- "Agent handoff": when you accept a suggestion (`a` in the sidebar or
    -- :MHSend), Master Hand builds a prompt from that suggestion and hands it
    -- to an external coding agent. Nothing is dispatched without approval.
    agent = {
      enabled = true,             -- false = feedback-only, never dispatch
      adapter = "auto",           -- or "pi", "codex", "tmux", "zellij", "terminal"
      -- Or replace the adapter with your own argv command. An element that is
      -- exactly "$" is replaced with the generated prompt ({prompt} works too):
      -- command = { "my-agent", "run", "$" },
    },
  },
}
```

Agent handoff and the `$` placeholder are covered in detail in the **Agent handoff** section below.

Packer.nvim:

```lua
use {
  "artie-mortus/Master-Hand",
  as = "master-hand",
  cmd = { "MH", "MasterHand" },
  config = function()
    require("master-hand").setup()
  end,
}
```

vim-plug:

```vim
Plug 'artie-mortus/Master-Hand', { 'on': ['MH', 'MasterHand'] }
```

Then `:MH` to open. Default mode is quiet: suggestions only when you run `:MH`, `:MHSuggest`, or `:MHPlan`. To refresh suggestions after edits/diagnostics instead:

```lua
require("master-hand").setup({
  proactivity = "advisory",
  suggestion_frequency_ms = 5000,
  model = { provider = "auto" },
})
```

No keymaps are installed by default. Opt into the preset with `keymaps = "default"` in `setup()`/`opts` — it installs the `<leader>m*` set below and never overwrites an existing mapping on the same keys. Or bind the provided `<Plug>` mappings yourself:

```lua
vim.keymap.set("n", "<leader>mh", "<Plug>(MasterHandToggle)")
vim.keymap.set("n", "<leader>ms", "<Plug>(MasterHandSuggest)")
vim.keymap.set("n", "<leader>mc", "<Plug>(MasterHandCancel)")
vim.keymap.set("n", "<leader>mp", "<Plug>(MasterHandPlan)")
vim.keymap.set("n", "<leader>ma", "<Plug>(MasterHandAsk)")
vim.keymap.set("n", "<leader>mm", "<Plug>(MasterHandPick)")
vim.keymap.set("n", "<leader>mr", "<Plug>(MasterHandReview)")
vim.keymap.set("n", "<leader>mt", "<Plug>(MasterHandTodo)")

-- visual mode: ask/explain about the selection
vim.keymap.set("x", "<leader>ma", "<Plug>(MasterHandAsk)")
vim.keymap.set("x", "<leader>me", "<Plug>(MasterHandExplain)")
```

Vim help is available after install: `:help master-hand`.

---

<details open>
<summary><strong>Quick start</strong></summary>

```vim
:MH                         " open sidebar; checks current buffer and starts async suggestions if empty
:MH <subcommand>            " every command is also a :MH subcommand: :MH ask, :MH review, :MH model ... (Tab completes)
:MHToggle                   " toggle sidebar
:MHSuggest                  " refresh suggestions
:MHCancel                   " cancel active model work and ignore its result
:MHPlan                     " ask for plan-style suggestions
:MHAsk How does auth work?  " ask one repo-aware question
:'<,'>MHAsk What is this?   " ask about visually selected lines
:'<,'>MHExplain             " explain visually selected code
:MHReview                   " review uncommitted changes
:MHCommitMsg                " draft and yank a commit message
:MHTodo                     " send TODO/FIXME/HACK/XXX matches to quickfix
:MHTest                     " infer a test command and queue it for approval
:MHReset                    " reset goals, suggestions, and feedback
:MHGoal Fix login redirect  " set long-term direction
:MHNext Update auth docs    " optionally pin short-term next step
:MHModel                    " show active model config
:MHModelStatus              " test model connection
:MHSend 1                   " send suggestion #1 to configured external agent
:MHSync                     " refresh buffers after external edits
```

Sidebar keys:

| Key | Action |
| --- | --- |
| `<CR>` | Action menu for selected suggestion (send/open/view/yank/dismiss/postpone) |
| `<Tab>` / `<S-Tab>` | Next / previous suggestion (wraps at the ends) |
| `a` | Send the approved task to the external agent |
| `d` | Dismiss suggestion |
| `p` | Postpone suggestion |
| `K` | Preview suggestion in a floating window |
| `v` | View details |
| `y` | Yank selected suggestion prompt |
| `o` | Open first referenced file |
| `u` | Undo last dismissed suggestion |
| `r` | Refresh suggestions |
| `c` | Cancel the active model request |
| `1-9` | Jump to suggestion number |
| `?` | Toggle expanded help |
| `q` | Close sidebar |

The suggestion under the sidebar cursor is highlighted so the target of `a`/`d`/`p`/`<CR>` is always visible. `a` sends the approved task to the configured external coding agent and starts short-lived `:checktime` polling. Model-suggested command and edit details are included as context for that agent; Master Hand does not execute them from a suggestion. Set `agent.enabled = false` for feedback-only mode.

The sidebar shows one compact **Next move** when setup or context needs attention—for example `:MHModel` when models are disabled, `:MHAuth` when credentials are missing, or `:MHCancel` during model activity. Cancellation stops Master Hand's loading state immediately and ignores late results; an already-running external provider process may still exit on its own.

Flow: **open → ask/goal → read suggestions → approve only useful help**.

</details>

<details>
<summary><strong>Requirements</strong></summary>

- Neovim 0.10+
- `git` for status/diff context
- Run `:checkhealth master-hand` to verify required tools, optional model/agent helpers, auth status, and storage writability.
- Optional tools:
  - `rg` for repo search
  - tree-sitter parsers for symbol context
  - `curl` for remote model providers
  - `ollama` for local `provider = "auto"` / `provider = "ollama"`
  - Login-backed CLIs (`pi`, `codex`, `claude`, or `gemini`) when using account login instead of API keys
  - `pi`, `codex`, `tmux`, or `zellij` for external agent handoff

</details>

<details>
<summary><strong>Configuration recipes</strong></summary>

### Sidebar layout and colors

```lua
require("master-hand").setup({
  ui = {
    width = 60,
    max_width_ratio = 0.45,
    side = "right", -- or "left"
    focus = false, -- true: opening the sidebar moves the cursor into it
    highlights = {
      MasterHandTitle = { fg = "#89b4fa", bold = true },
      MasterHandSection = { fg = "#cba6f7", bold = true },
      MasterHandSuggestionTitle = { fg = "#fab387" },
      MasterHandApproval = { fg = "#f38ba8", bold = true },
      MasterHandNext = { fg = "#a6e3a1" },
      MasterHandKeys = { link = "Question" },
    },
  },
})
```

The sidebar uses `winfixwidth` and reapplies width on `VimResized`, so terminal/i3/fullscreen resizes should not stretch it across the editor.

Resizing the sidebar by hand (`<C-w><` / `<C-w>>` or a mouse drag) is remembered for the rest of the session: refreshes and reopens keep your width instead of snapping back to `ui.width`. Manual widths are still capped by `max_width_ratio`.

Opening or refreshing the sidebar never steals the cursor from the window you are editing. Run `:MH` again while it is open to jump into it, or set `ui.focus = true` to always enter the sidebar on open.

### Local-only suggestions

```lua
require("master-hand").setup({
  model = { provider = "none" },
})
```

### Local Ollama auto-pick

```lua
require("master-hand").setup({
  model = { provider = "auto" }, -- picks local coder/code/Qwen model when available
})
```

### Statusline

```lua
vim.o.statusline = "%f %{v:lua.require'master-hand'.statusline()}"
-- lualine or any statusline can call require("master-hand").statusline()
```

The statusline shows `MH n` for cached suggestions and appends `!n` when actions are pending approval, for example `MH 3 !1`.

### Remote model privacy

Master Hand sends full bounded repository context to the configured model by
default so it can make useful change suggestions. Tighten this for sensitive
repositories: `metadata` retains goals, paths, and diagnostic counts but
withholds source code, diffs, search excerpts, selected text, and TODO text.

```lua
require("master-hand").setup({
  privacy = {
    remote_context = "full", -- assistant default: repo-aware suggestions
    -- remote_context = "metadata", -- withhold source and diffs remotely
    -- remote_context = "disabled", -- never call a remote model
  },
})
```

The sidebar displays the active remote-context mode. Secret redaction still
runs in every mode; use `metadata` or `disabled` for repositories that cannot
share source with a remote provider.

### Cloud-ranked local/cloud routing

See the **Models** section below for the routing knobs and a full example.

### Account/subscription login (no API key)

Master Hand can use logged-in CLI tools instead of provider API keys:

```vim
:MHModel pi           " model calls use background pi --no-tools --no-session -p

:MHModel codex        " model calls use headless codex exec after login
:MHAuth codex login   " runs codex login in background; browser may open

:MHModel claude       " model calls use headless claude -p after login
:MHAuth claude login

:MHModel gemini       " model calls use headless gemini -p after login
:MHAuth gemini login
```

Login runs in the background and lets the provider CLI open a browser if needed. Later model suggestions call the CLI headless; no Pi/Codex/Claude/Gemini UI opens during suggestion generation. Pi model calls use `--no-tools --no-session` so they cannot edit files. Approved suggestions still use the configured agent handoff (`pi`, tmux, terminal, etc.).

For custom subscription CLIs, configure argv without shell strings:

```lua
require("master-hand").setup({
  model = {
    provider = "cli",
    command = { "my-ai-cli", "run", "$" }, -- "$" or {prompt} = prompt
    login_command = { "my-ai-cli", "login" },
  },
})
```

`command` and `login_command` must be argv tables. Shell command strings are rejected instead of split. An element that is exactly `$` expands to the prompt, same as `{prompt}`; if neither appears, the prompt is sent on stdin.

### OpenAI-compatible API

```lua
require("master-hand").setup({
  model = {
    provider = "openai_compatible",
    endpoint = "https://api.openai.com/v1/chat/completions",
    name = "gpt-4.1-mini",
    api_key_env = "OPENAI_API_KEY", -- or use :MHAuth provider env:VAR
  },
})
```

### Ollama Cloud

```lua
require("master-hand").setup({
  model = {
    provider = "ollama",
    endpoint = "https://ollama.com/api/chat",
    name = "gpt-oss:120b",
    api_key_env = "OLLAMA_API_KEY", -- or use :MHAuth ollama-cloud env:VAR
  },
})
```

</details>

<details>
<summary><strong>Commands</strong></summary>

Everything is reachable through one command: `:MH <subcommand>` (Tab-completable) routes to the same functions as the dedicated commands below — `:MH ask <q>`, `:MH review`, `:MH model ollama qwen3-coder:latest`, `:MH goal <text>`, `:MH send 1`, ... (`commit` = `:MHCommitMsg`, `send` = `:MHSend`, `modelstatus` = `:MHModelStatus`). The long forms remain for muscle memory and scripts.

| Command | Alias | Description |
| --- | --- | --- |
| `:MasterHand [subcommand] [args]` | `:MH` | No args: open sidebar; async-load suggestions if empty. With args: route to the matching subcommand |
| `:MasterHandClose` | `:MHClose` | Close sidebar |
| `:MasterHandToggle` | `:MHToggle` | Toggle sidebar |
| `:[range]MasterHandAsk [question]` | `:MHAsk [question]` | Ask one repo-aware question using cached or async-built context; with a visual selection or range, the answer focuses on the selected lines |
| `:MasterHandReview` | `:MHReview` | Review uncommitted changes without applying anything |
| `:MasterHandCommitMsg` | `:MHCommitMsg` | Draft and yank a commit message from staged or working-tree diff |
| `:[range]MasterHandExplain` | `:MHExplain` | Explain the diagnostic under cursor or first diagnostic in the buffer; with a visual selection or range, explain the selected code instead |
| `:MasterHandPick` | `:MHPick` | Pick and act on suggestions without opening the sidebar |
| `:MasterHandGoal <goal>` | `:MHGoal <goal>` | Set long-term direction |
| `:MasterHandNext [goal]` | `:MHNext [goal]`, `:MHShort [goal]` | Set short-term next step; omit args to return to inference |
| `:MasterHandPlan` | `:MHPlan` | Generate plan-style suggestions |
| `:MasterHandSuggest` | `:MHSuggest` | Refresh suggestions asynchronously |
| `:MasterHandCancel` | `:MHCancel` | Cancel active model work and ignore late results |
| `:MasterHandModelSuggest` | `:MHModelSuggest` | Alias for `:MHSuggest` |
| `:MasterHandStatus` | `:MHStatus` | Print cached context summary |
| `:MasterHandModel [args]` | `:MHModel [args]` | Open interactive model picker (no args); `show` prints config; args change it directly (see Models) |
| `:MasterHandAuth [provider] [login\|env:VAR\|key]` | `:MHAuth [provider] [login\|env:VAR\|key]` | Show/set AI provider auth for current Neovim session |
| `:MasterHandModelStatus` | `:MHModelStatus` | Test configured model connection |
| `:MasterHandContext` | `:MHContext` | Show cached context snapshot |
| `:MasterHandIndex` | `:MHIndex` | Show cached repo index |
| `:MasterHandTodo` | `:MHTodo` | Send TODO/FIXME/HACK/XXX matches to quickfix |
| `:MasterHandChanged` | `:MHChanged` | Send git changed files to quickfix |
| `:MasterHandTest` | `:MHTest` | Infer a test command and queue it for approval |
| `:MasterHandHistory` | `:MHHistory` | Show feedback and recent edit history |
| `:MasterHandReset [goals\|suggestions\|all]` | `:MHReset [goals\|suggestions\|all]` | Reset saved goals, suggestions, or all local Master Hand state for this project |
| `:MasterHandDiff [request]` | `:MHDiff [request]` | Prepare model-proposed diff for approval |
| `:MasterHandApprove [id]` | `:MHApprove [id]` | Approve pending action |
| `:MasterHandReject [id]` | `:MHReject [id]` | Reject pending action |
| `:MasterHandRun <argv...>` | `:MHRun <argv...>` | Queue command for approval |
| `:MasterHandPending` | `:MHPending` | Show pending actions |
| `:MasterHandApproveSuggestion [n]` | `:MHSend [n]` | Send approved suggestion to external agent |
| `:MasterHandSync` | `:MHSync` | Refresh buffers after external edits |
| `:MasterHandSearch <query>` | `:MHSearch <query>` | Search repo with ripgrep |
| `:checkhealth master-hand` |  | Run Master Hand health checks |

</details>

<details>
<summary><strong>Suggestion workflow</strong></summary>

Suggestions run in two stages:

1. **Local heuristics** inspect steering goals, diagnostics, git diff, related files, recent edits, and repo index. They are pure functions of the cached snapshot (no spawns, no reads), so they always run first, even with `provider = "none"`. They watch for:
   - **Merge conflicts** — unmerged files in git status or conflict markers in the diff; flagged high-confidence so you resolve them before anything else.
   - **Oversized diffs** — an uncommitted change near the diff-size bound or spanning many files; nudges you to commit in reviewable slices.
   - **Test coverage** — source files changed with no test touched, when the repo actually has a test suite.
   - **Diagnostics** — current errors, plus warnings concentrated in a file you are already changing.
   - **Goals and context** — the inferred/pinned next step, related files, and unsaved buffer edits.
2. **Optional model review** reads bounded, read-only context and returns extra suggestions.

Advisory commands such as `:MHReview`, `:MHCommitMsg`, and `:MHExplain` are read-only model outputs; nothing is applied, edited, or committed.

Proactivity modes:

- `passive` — default. Only explicit commands generate suggestions.
- `advisory`, `proactive`, `high_initiative` — currently share the same safe behavior: editor events debounce suggestion refreshes, but still never edit files or run commands automatically.

Goal steering:

- **Direction (long-term)** — broad user/project intent, usually set by `:MHGoal`. Example: "ship subscription login support."
- **Next step (short-term)** — immediate task, either inferred from open buffers/recent edits/changed files/diagnostics/model review or pinned with `:MHNext`. Example: "update provider docs and tests."
- `:MHGoal <goal>` changes long-term direction only.
- `:MHNext <goal>` pins the short-term next step. Run `:MHNext` with no args to return it to inference.
- Changing either goal clears stale suggestions; the next `:MH`/`:MHSuggest` (or the open sidebar) regenerates suggestions steered by the new goals.

</details>

<details>
<summary><strong>Models</strong></summary>

The default provider is `detect`: at setup Master Hand picks the first available of the `pi`/`codex`/`claude`/`gemini` CLIs, then the `ANTHROPIC_API_KEY`/`OPENAI_API_KEY`/`OPENROUTER_API_KEY` environment variables, then local Ollama; with nothing available it degrades to `none` (heuristics only). Any explicit provider skips detection.

When Pi is the provider and is unavailable or fails, Master Hand uses the Ollama Cloud model you configure in `model.fallback.name`; without one it reports a clear setup error rather than guessing a model. Pi runs with `--no-tools --no-session`; it may inspect the supplied repository context but cannot modify the working tree. Set `provider = "auto"` to prefer local Ollama instead, or `provider = "none"` to disable model calls.

Each suggestion refresh makes at most **one** model call: goal inference and suggestions share a single combined prompt. The last reply is cached against the *meaningful* request context — mode, user-pinned goals, branch, diff, changed files, diagnostics, feedback, and on-disk code excerpts. Unsaved typing and recent-edit noise deliberately do not bust the cache; saving a file, diff changes, diagnostics changes, and new feedback do. `:MHReset suggestions` clears the cache and forces a fresh call.

### Feedback memory

Dismiss (`d`), postpone (`p`), and accept (`a`) reactions are remembered per project and sent with each model request, so the model stops resuggesting what you rejected and leans toward what you accepted. Dismissed suggestion ids are also filtered locally. `:MHHistory` shows the reaction log with an accept rate; `:MHReset all` clears it. While a model call runs, the sidebar spinner shows elapsed seconds (`c` cancels).

### Ranked routing

Ranked model routing uses a cloud model as the router. Master Hand sends a tiny candidate-selection prompt to `ranking_model` (or the highest-ranked cloud candidate), then runs the chosen local or cloud model. This lets a cheap cloud model decide when a higher-tier model is worth using.

| Option | Meaning |
| --- | --- |
| `selection = "auto"` | Enable cloud-ranked routing when `ranked` candidates exist. |
| `selection = "fixed"` | Use one configured model; skip routing and cloud ranking. |
| `cloud_policy = "fallback"` | Sort local candidates before cloud candidates before asking the router. Default; usage-friendly. |
| `cloud_policy = "best"` | Sort all candidates by `rank` before asking the router. Stronger-model friendly. |
| `ranking_model` | Cloud model used only for candidate choice; defaults to highest-ranked cloud candidate. |
| `ranking_max_tokens` | Token cap for the router response; default `24`. |
| `ranked` / `candidates` | Ordered candidate list. Each entry accepts normal model fields plus `rank`, `is_local`, or `cloud`. Setup values replace defaults rather than merging index-wise. |

```lua
require("master-hand").setup({
  model = {
    selection = "auto", -- cloud-rank candidates; use "fixed" for one model
    cloud_policy = "fallback", -- local candidates listed first for router
    ranking_model = { provider = "openrouter", name = "openai/gpt-4.1-mini", api_key_env = "OPENROUTER_API_KEY" },
    ranked = {
      { provider = "ollama", name = "qwen3-coder:latest", rank = 70, is_local = true },
      { provider = "ollama-cloud", name = "gpt-oss:120b", rank = 90 },
      { provider = "openrouter", name = "anthropic/claude-sonnet-4.5", rank = 95, api_key_env = "OPENROUTER_API_KEY" },
    },
  },
})
```

### Runtime model switching

Run bare `:MHModel` to open an interactive picker: choose a provider, then pick a
model. For local Ollama the list comes from installed models. For API providers
the list is fetched live, so newly released models appear automatically without a
plugin update: the primary source is the [models.dev](https://models.dev) catalog
(keyless, covers Anthropic/OpenAI/OpenRouter, includes context window, thinking
support, and $/Mtok pricing shown in the picker); when models.dev is unreachable
or does not cover the provider (Ollama Cloud, custom OpenAI-compatible endpoints),
the provider's own model-list endpoint is used instead. The catalog is cached to
disk (`stdpath("cache")/master-hand/models-dev.json`): a copy younger than 24h is
used without any network request, and a stale copy is served when the fetch
fails, so the picker keeps working offline. Pick
`(type model name manually)` — or let the fetch fail entirely — to fall back to
free-form input.
Use `:MHModel show` to print the active config without opening the picker. Tab
completion is context-aware — it completes provider names and `key=` values
(`provider=`, `selection=`, `cloud_policy=`), installed Ollama model names as the
second argument after `ollama`, and live provider model ids as the second argument
after an API provider (also for `model=` next to a `provider=`). Model lists are
cached per session and fetched in the background: the first Tab on a cold cache
returns nothing and warms it, the next Tab completes.

```vim
:MHModel                         " open interactive model picker
:MHModel show                    " print current model config (no picker)
:MHModel auto                    " local Ollama auto-pick
:MHModel none                    " disable model calls
:MHModel qwen3-coder:latest      " infer local Ollama
:MHModel ollama qwen3-coder:latest
:MHModel fixed ollama qwen3-coder:latest " lock one model, skip routing
:MHModel selection=auto          " re-enable ranked routing
:MHModel ollama-cloud gpt-oss:120b
:MHModel pi                      " use Pi as read-only/background model provider
:MHModel codex                   " use logged-in Codex subscription CLI
:MHModel claude                  " use logged-in Claude subscription CLI
:MHModel gemini                  " use logged-in Gemini CLI
:MHModel openai gpt-4.1-mini
:MHModel openrouter anthropic/claude-sonnet-4.5
:MHModel anthropic claude-sonnet-4-5
```

Advanced key/value form:

```vim
:MHModel provider=openai model=gpt-4.1-mini endpoint=https://api.openai.com/v1/chat/completions api_key_env=OPENAI_API_KEY
:MHModel provider=ollama-cloud model=gpt-oss:120b
```

### Auth helpers

```vim
:MHAuth                         " show auth status for active provider
:MHAuth codex login             " CLI login in background (same for claude, gemini); browser may open
:MHAuth openai env:OPENAI_API_KEY
:MHAuth openrouter env:OPENROUTER_API_KEY
:MHAuth anthropic               " prompt for key with inputsecret()
:MHAuth clear                   " unset Master Hand's process-env key for active provider
```

`:MHModel` and `:MHAuth` change runtime config for the current Neovim session. Put model defaults in `setup()` for persistent config. Prefer subscription CLI login when available; otherwise use `env:VAR` or shell env vars so API keys do not enter command history.

</details>

<details>
<summary><strong>Agent handoff</strong></summary>

Agent handoff is enabled by default. Accepting a suggestion sends it to an external agent. Disable if you want feedback-only mode.

```lua
require("master-hand").setup({
  agent = {
    enabled = true,
    adapter = "codex", -- codex exec <prompt>
  },
})
```

Adapters:

- `auto` — tmux target if available, else Zellij pane if inside Zellij, else Neovim terminal split
- `pi` — runs `pi <prompt>` or `executable <prompt>`
- `codex` — runs `codex exec <prompt>`
- `tmux` — sends prompt to `agent.target` or `MASTER_HAND_TMUX_TARGET`
- `zellij` — runs `pi` (or `agent.executable`) with the prompt in a pane named `Master Hand Agent`
- `terminal` — opens a Neovim terminal split

Custom argv template:

```lua
require("master-hand").setup({
  agent = {
    enabled = true,
    command = { "pi", "$" }, -- argv only; no shell string
  },
})
```

Template variables: `$` (whole-element shorthand for the prompt), `{prompt}`, `{root}`, `{prompt_q}`, `{root_q}`. A `$` embedded inside a longer argument (for example `A=$B`) stays literal; only an element that is exactly `$` expands.

Custom agent `command` must be an argv table. Shell command strings are rejected.

Instead of relying on adapter defaults, you can state the full handoff explicitly — for example pi inside a Zellij pane:

```lua
require("master-hand").setup({
  agent = {
    enabled = true,
    command = { "zellij", "run", "--cwd", "{root}", "--", "pi", "$" },
  },
})
```

This is equivalent to the built-in `zellij` adapter, which runs `pi` (or `agent.executable`) in a pane named `Master Hand Agent`.

Tmux target example:

```lua
require("master-hand").setup({
  agent = {
    enabled = true,
    adapter = "tmux",
    target = "master-hand-agent", -- or MASTER_HAND_TMUX_TARGET
  },
})
```

Zellij example:

```lua
require("master-hand").setup({
  agent = { enabled = true, adapter = "zellij", executable = "pi" },
})
```

After handoff, Master Hand runs `:checktime` for a short window so saved external edits reload into Neovim. Use `:MHSync` to refresh manually.

</details>

<details>
<summary><strong>Configuration reference</strong></summary>

Defaults live in `lua/master-hand/config.lua`. Common options:

```lua
require("master-hand").setup({
  proactivity = "passive", -- passive | advisory | proactive | high_initiative
  suggestion_frequency_ms = 5000,
  keymaps = false, -- true or "default": install the <leader>m* preset (never overwrites existing maps)
  observation = { -- what the context snapshot may read; set false to exclude a source
    buffers = true, -- open buffer list
    edits = true, -- recent edit locations
    diagnostics = true, -- diagnostic counts and files
    git = true, -- git status, changed files, and diff
  },
  ignore = { ".git/", "node_modules/", "dist/", "build/", ".env", ".env.*" },
  model = {
    provider = "detect", -- auto-detect at setup; set an explicit provider to skip
    fallback = { provider = "ollama-cloud", name = "your-ollama-cloud-model" }, -- used when provider is pi
    timeout_ms = 60000,
    temperature = 0.2,
    max_tokens = 1200,
  },
  context = {
    max_files = 80,
    max_diff_bytes = 24000,
    max_file_bytes = 12000,
    max_search_results = 40,
    max_model_code_files = 8,
    max_model_file_bytes = 12000,
    include_related_files = true,
    include_symbols = true,
    include_index = true,
    index = { -- bounds for the deterministic local repo index
      max_files = 500,
      max_file_bytes = 20000,
      max_todos = 40,
      max_symbols = 80,
    },
  },
  commands = {
    allowlist = { "git", "make", "npm", "pnpm", "yarn", "cargo", "go", "pytest", "python", "lua", "nvim" },
    blocklist = { "rm", "sudo", "git reset", "git clean" },
    timeout_ms = 10000,
  },
  agent = {
    enabled = true, -- handoff only happens after approving a suggestion
    adapter = "auto",
    executable = nil, -- agent binary; defaults to pi, or codex when adapter says codex
    command = nil, -- argv template; "$" or {prompt} = prompt, plus {root}, {prompt_q}, {root_q}
    target = nil, -- tmux target pane/window; or MASTER_HAND_TMUX_TARGET
    timeout_ms = nil, -- optional kill timeout for dispatched agent processes; nil = unlimited (handoffs are long-running)
    auto_checktime = true, -- poll :checktime after handoff so external edits reload
    set_autoread = true, -- enable 'autoread' during the polling window
    checktime_interval_ms = 2000,
    checktime_duration_ms = 120000,
  },
  storage = { enabled = true },
  ui = {
    width = 60,
    max_width_ratio = 0.45,
    side = "right",
    focus = false, -- opening/refreshing never steals the cursor; repeat :MH jumps in
    highlights = {},
  },
})
```

List-valued setup options replace defaults rather than merging index-wise. This applies to `ignore`, `commands.allowlist`, `commands.blocklist`, and `model.ranked`/`model.candidates`; include every item you want active. Command templates (`model.command`, `model.login_command`, and `agent.command`) must be argv tables, not shell strings.

Long-term goal, feedback, and first-run state persist per project under:

```text
stdpath("state") .. "/master-hand/"
```

The filename is derived from the project root, so goals and feedback do not leak across repositories. Legacy `state.json` is still read as a seed if a project-specific state file does not exist yet.

Configurable sidebar highlight groups:

```text
MasterHandTitle MasterHandRule MasterHandSection MasterHandContext
MasterHandModel MasterHandLoading MasterHandGuidance MasterHandSuggestionIndex
MasterHandSuggestionTitle MasterHandReason MasterHandMeta
MasterHandApproval MasterHandFiles MasterHandNext MasterHandPending
MasterHandKeys MasterHandSelected
```

</details>

<details>
<summary><strong>Works with other plugins</strong></summary>

Master Hand keeps its sidebar and floats out of the way of window-management and picker plugins. No extra configuration is needed.

- **yazi.nvim** (and similar pickers that `:edit` in the previously active window): if you launch the picker while focused in the Master Hand sidebar, the picked file is moved to a normal window and the sidebar takes its window back automatically. Files opened from suggestions (`o` or the `<CR>` menu) and `:MHAsk`/`:MHReview` answer windows never open inside a floating window such as yazi's picker.
- **zellij-nav.nvim** (and other `wincmd`-based navigators, e.g. vim-tmux-navigator): the sidebar is a regular split, so `<C-h/j/k/l>` moves into and out of it, and edge navigation falls through to the multiplexer as usual. Master Hand maps only plain letters (`q`, `a`, `d`, ...) buffer-locally in the sidebar, so navigation chords keep working there. The suggestion preview float is non-focusable and never traps window navigation.
- Terminal, quickfix, and other special buffers (for example yazi's floating terminal) are excluded from the repo context sent to models.

</details>

<details>
<summary><strong>Safety model</strong></summary>

- No automatic edits or command execution.
- Accepting a suggestion dispatches to an external agent unless `agent.enabled = false`.
- Diffs must pass `git apply --check` before approval and before apply.
- Commands use argv arrays, not shell strings.
- `:MHTest` only queues the inferred command; it still passes the runner allowlist/blocklist and needs `:MHApprove`.
- Model request bodies and auth headers travel over stdin, never argv — keys stay out of `ps` output and large contexts cannot hit the kernel's per-argument exec limit (E2BIG).
- Prompt payloads redact common secret/token patterns before context is sent to a model provider.
- Provider spawn failures surface as sidebar errors instead of breaking the async suggestion flow.
- Shell metacharacters and dangerous commands are blocked.
- Approved interpreter commands (`python`, `lua`, `nvim`, shells) are marked as higher risk in pending approvals; the allowlist is a guardrail, not a sandbox.
- Pending diffs live in memory, not on disk.
- Model/provider failures degrade to local heuristic suggestions.

</details>

<details>
<summary><strong>Testing</strong></summary>

From repo root:

```sh
nvim --headless -u NONE +'set rtp+=.' -l tests/run.lua
stylua --check lua plugin tests
```

CI runs the headless suite on Neovim 0.10, 0.11, stable, and nightly. The focused test modules under `tests/test_*.lua` cover docs drift, prompt redaction, large-repo indexing budget, and async stale-callback protection.

</details>
