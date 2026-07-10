# Changelog

All notable changes to Master Hand are tracked here.

## Unreleased

### Added

- `:MHCancel`, `<Plug>(MasterHandCancel)`, and sidebar `c` cancel active model work and ignore late results.
- Actionable sidebar guidance for loading, model/auth failures, missing repository tools/context, and empty suggestions.
- Async stale-callback protection for suggestion/model refreshes.
- Prompt redaction for common secret and token patterns before model calls.
- Sidebar model/auth status and last provider error visibility.
- Higher-risk metadata for approved interpreter command actions.
- Focused tests for docs drift, redaction, large-repo indexing budget, and async callback races.
- Lua formatting/diagnostic config and explicit Neovim 0.10/0.11/stable/nightly CI matrix.

### Changed

- Provider transport and CLI helpers now live under `lua/master-hand/providers/` behind the existing public provider API.
- Testing docs include the formatter check alongside the canonical headless suite.

### Security

- Model prompt payloads redact common API keys, tokens, password/secret assignments, and private key blocks.
