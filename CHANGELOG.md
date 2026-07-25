# Changelog

All notable changes to Master Hand are tracked here.

## Unreleased

### Added

- Zero-config provider auto-detection: the default `model.provider = "detect"` resolves at setup to the first available of the `pi`/`codex`/`claude`/`gemini` CLIs, `ANTHROPIC`/`OPENAI`/`OPENROUTER` key envs, or local Ollama, degrading to heuristics-only with sidebar guidance. The sidebar model line shows the detected source.
- `:MH <subcommand>`: the whole command surface behind one Tab-completable command (`:MH ask`, `:MH review`, `:MH model ...`); `model`/`auth`/`reset` complete their own arguments.
- Opt-in keymap preset `keymaps = "default"` installing the `<leader>m*` set without overwriting existing mappings; new normal-mode `<Plug>(MasterHandExplain)`.
- Feedback memory: accept/dismiss/postpone reactions persist per project, ride each model request so dismissed suggestions are not resuggested, and surface in `:MHHistory` with an accept rate.
- Loading spinner shows elapsed seconds during model calls.
- `:MHCancel`, `<Plug>(MasterHandCancel)`, and sidebar `c` cancel active model work and ignore late results.
- Actionable sidebar guidance for loading, model/auth failures, missing repository tools/context, and empty suggestions.
- Async stale-callback protection for suggestion/model refreshes.
- Prompt redaction for common secret and token patterns before model calls.
- Sidebar model/auth status and last provider error visibility.
- Higher-risk metadata for approved interpreter command actions.
- Focused tests for docs drift, redaction, large-repo indexing budget, and async callback races.
- Lua formatting/diagnostic config and explicit Neovim 0.10/0.11/stable/nightly CI matrix.

### Changed

- Model reply cache keys on meaningful context (mode, user goals, branch, diff, changed files, diagnostics, feedback, on-disk code excerpts) instead of the exact request payload, so unsaved typing and recent-edit noise no longer bust the cache.
- Provider transport and CLI helpers now live under `lua/master-hand/providers/` behind the existing public provider API.
- Testing docs include the formatter check alongside the canonical headless suite.

### Security

- Model prompt payloads redact common API keys, tokens, password/secret assignments, and private key blocks.
