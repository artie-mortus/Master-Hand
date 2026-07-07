# Release Checklist

1. Run local verification:
   ```sh
   nvim --headless -u NONE +'set rtp+=.' -l tests/run.lua
   stylua --check lua plugin tests
   ```
2. Run `:checkhealth master-hand` in a normal Neovim session.
3. Smoke test sidebar open/refresh, `:MHAsk`, model picker, and agent handoff disabled/enabled paths.
4. Confirm README, vimdoc, and `CHANGELOG.md` mention user-visible changes.
5. Confirm no secrets are present in docs, screenshots, or generated release artifacts.
6. Tag with semantic version and push after CI passes.
