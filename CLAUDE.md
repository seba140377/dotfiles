# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Architecture

### Configuration-Driven Design

All package installations and stow operations are defined in `config.yml`:
- `brews`: Homebrew formulas and casks to install (`cask: true` for casks)
- `custom`: Custom tools requiring specialized installation scripts (located in `custom/install_<name>.sh`)
  - `ekread`: own read-only EventKit CLI (sources in `custom/ekread/`), lists macOS calendar events and reminders as JSON for Claude Code. `install_ekread.sh` compiles it with `swiftc` into `~/.local/bin/ekread` (embedded `Info.plist` is required for the macOS access prompt). ekread re-spawns itself with disclaimed responsibility (`responsibility_spawnattrs_setdisclaim`), so macOS asks for and stores access for `ekread` itself, not for the terminal or the `claude` binary (whose missing calendar usage description would make macOS deny silently); a rebuild changes the ad-hoc signature, so access must be granted again. `custom/ekread/test.sh` runs the unit tests and CLI checks. Never add EventKit write calls (`save`/`remove`/`commit`/`reset`); the test fails on them.
  - `pkg-update`: weekly routine that keeps brew and the global mise tools current. `install_pkg-update.sh` copies the wrapper `custom/pkg-update/pkg-update-run` to `~/.local/bin` and loads the launchd agent `de.seba140377.pkg-update` (Sundays 18:00). The wrapper runs `brew update/upgrade/autoremove/cleanup` (casks without `--greedy`), `mise self-update`, then in `$HOME` `mise upgrade --global` (patch versions only, within the `<major>.<minor>` pins), `mise lock --global` and `mise prune`. It reports versions past the pins (`mise outdated --global --bump`) and drift between the installed brew packages and `brews`, but never changes a pin or the brew list. It commits only a changed `stow/mise/.config/mise/mise.lock` and the `locks/` directory next to it (no push), and only when the dotfiles checkout is on `main` and `config.toml`/`mise.lock`/`locks/` carry no changes of their own; otherwise it updates and says why it skipped the commit. Exit 1 = a step failed (the other steps still run). Each run writes `~/Library/Logs/pkg-update-report.md` (what was updated and a "Zu tun" list with copyable commands: failed steps, a skipped commit, pins to raise, brew drift). The notification comes from `terminal-notifier` (in `brews`), whose click opens that report (`-execute "open -t …"`); `osascript` cannot attach a click action and is only the fallback while notifications for terminal-notifier are not allowed (it exits 3 then). terminal-notifier is ad-hoc signed and only registers with the Notification Center when started as an app, so `install_pkg-update.sh` runs it once via `open …/terminal-notifier.app`. Log `~/Library/Logs/pkg-update.log` (last 30 runs), local notifications only. `custom/pkg-update/test.sh` runs stubbed tests against a throwaway repo.
  - `tagesplanung`: routine for the vault skill `tagesplanung` (claude-code-os). `install_tagesplanung.sh` copies the wrapper `custom/tagesplanung/tagesplanung-run` to `~/.local/bin` and loads the launchd agent `de.seba140377.tagesplanung` (daily 20:00). The wrapper runs `claude -p "/tagesplanung <mode> --routine"` in the vault with `--permission-mode dontAsk` and a narrow `--allowedTools` list (no tool outside it runs; push only to `origin main`): `morgen` (+ `woche` on Sundays), before 12:00 (run caught up after sleep) `heute` (+ `woche` on Mondays); exit 2 = ekread access missing. Log `~/Library/Logs/tagesplanung.log` (last 30 runs), local notifications only. `custom/tagesplanung/test.sh` runs stubbed tests. The routine writes only `plans/` in the vault.
- `npm`: Global npm packages to install. `setup.sh` installs them into every Node version mise has installed and writes them to `~/.default-npm-packages`, which mise installs into every Node version it installs later (e.g. one pinned by a project), so global CLIs work regardless of a project's Node pin. Only CLIs needed everywhere belong here; a CLI used by a single project goes into that project's `mise.toml` as `"npm:<pkg>"`
- `pip`: Global pip packages to install
- `claude`: Claude Code plugin `marketplaces` (GitHub `owner/repo`) and `plugins` (`<plugin>@<marketplace>`) to ensure are installed, `mcp_servers` registered in user scope (`name`, `command` run as `sh -c`; `configure_claude_mcp_servers` in `setup.sh` calls `claude mcp add --scope user`, because `~/.claude.json` holds Claude Code's own state and cannot be stowed), plus `permissions.deny` rules merged into `~/.claude/settings.json` (currently: all write tools of the claude.ai Gmail, Google Calendar, Google Drive and Slack connectors, which stay read-only, and every tool of the `paperless` MCP server that can delete, including `bulk_edit_*` and the mail rule tools; check for new ones when raising its pin)
- `stows`: Directories to symlink using GNU Stow

### Directory Structure Pattern

Each stow package (e.g., `stow/zsh/`, `stow/git/`, `stow/mise/`) contains a directory tree that mirrors the home directory structure. Most packages follow the XDG layout under `.config/`. When stowed, files are symlinked to their corresponding locations:
- `stow/nvim/.config/nvim/` → `~/.config/nvim/` (LazyVim-based config)
- `stow/claude/.claude/` → `~/.claude/` (only `statusline.sh`, `statusline-wrapper.sh` and the global `CLAUDE.md` with user-wide Claude Code instructions; the rest of `~/.claude/` is not managed by stow)
- `stow/vscode/Library/Application Support/Code/User/` → `~/Library/Application Support/Code/User/` (only `settings.json` and `keybindings.json`; these belong to the default profile; additional VS Code profiles only pick them up if they are set to use the default profile's settings/keybindings)

The stow target is always `$HOME`, independent of where the repo is cloned (currently `~/projects/seba140377/src/dotfiles`): all packages live under `stow/`, which is the stow directory: `setup.sh` calls `stow -d <repo>/stow -t "$HOME"`, and `.stowrc` (`--dir=stow --target=~`) does the same for manual `stow <package>` commands run from the repo root. Repo-level files (`setup.sh`, `config.yml`, `custom/`, docs) sit outside `stow/` and are never stowed. `setup.sh` stows without `--adopt`: existing real files at target paths in `$HOME` cause a stow conflict for that package instead of being pulled into the repo. Resolve by moving the file away, or run `stow --adopt <package>` manually and check `git diff`.

### ZSH Configuration Architecture

ZSH uses `ZDOTDIR=~/.config/zsh`. This is set by `/etc/zshenv` (outside the repo, a manual prerequisite; `setup.sh` does not create it). There is no `~/.zshrc`.

Files in `stow/zsh/.config/zsh/`:
- `.zshrc`: history, shell options, `mise activate`, `compinit`, then sources modular scripts from `$ZDOTDIR/zshrc.d/` and runs `welcome-banner.sh`. `VERBOSE` and `BANNER` flags at the top control startup output.
- `completions/`: Checked-in completion files for `mise` and `zellij` (built-in generation doesn't work; regenerate manually after upgrading those tools — see comments in `enable.mise.zsh` / `enable.zellij.zsh`)

Scripts renamed to `*.zsh_disabled` are not loaded (currently: helm, homelab-cli, kubectl). Rename back to `.zsh` to enable.

Plugins are managed without a plugin manager by `enable.plugins.zsh`: `_zplugin_load <owner> <repo>` shallow-clones into `$ZDOTDIR/plugins/` on first use; `zplugin-update` pulls all of them. Loaded: zsh-autosuggestions, zsh-history-substring-search, zsh-vi-mode, fast-syntax-highlighting.

Some scripts skip setup inside Claude Code (`$CLAUDECODE == 1`): the `cat`→`bat` alias and the `cd`→zoxide override.

### User-Specific Configuration

The setup process creates `~/.user_details` (YAML format with name/email) and generates `~/.gitconfig.local` to include user-specific git configuration. The main `.gitconfig` includes this via:
```
[include]
    path = .gitconfig.local
```

### mise Configuration Hierarchy

There are two mise configuration files:
- **`mise.toml`** (repository root): Project-specific configuration; its `enter` hook runs `mise i` and `pre-commit install` when entering the directory
- **`stow/mise/.config/mise/config.toml`** (stowed to `~/.config/mise/config.toml`): the single source of the global tools, `experimental = true`, `lockfile_platforms = ["macos-arm64"]` and environment variables (SOPS/Age configuration). `mise.lock` next to it (also stowed) holds the exact versions; mise writes it through the symlink. `npm:` tools also get their dependency lock under `locks/<tool>/<version>/`, which `mise.lock` references by digest: commit both.

Every global tool is pinned as `<major>.<minor>` (`node` included, no `latest` or `lts`), so `mise upgrade --global` only brings patch versions, which the `pkg-update` routine applies weekly. `setup.sh --mise` installs from the repo file via `MISE_GLOBAL_CONFIG_FILE`, so it also works before stowing. To raise a pin, run `mise upgrade --bump <tool>` in `~` (it rewrites the TOML through the symlink), then `mise lock --global`, and commit both files.

**User-wide secrets** live in `~/.config/mise/.creds.env.yaml` (SOPS/age), loaded by `_.file` in the global `[env]` with `redact = true`. The file is local only: this repo is public, so never commit it (`.gitignore` covers the case that stow links the whole directory). mise silently skips it while it is missing. While it exists, every shell and task sees the values, and tasks without `#MISE raw=true` get no terminal. Another application that needs a secret gets its variable there and a row in the README table.

### Global mise Tasks

Task scripts in `stow/mise/.config/mise/tasks/` are stowed to `~/.config/mise/tasks/` and become available as `mise run <task>` in any project once mise is activated (`mise tasks` lists them).

Global tasks start outside the project, so each one first changes to `$MISE_ORIGINAL_CWD` (the directory `mise run` was called from). mise only picks up executable files as tasks; sourced helpers are non-executable `.sh` files, e.g. `tasks/worktree/lib/`.

- `worktree:add <branch> [--open]` / `worktree:finish [branch]` (`tasks/worktree/`): create a worktree at `<repo>.worktrees/<branch>` (`/` → `-`, VS Code's layout) and merge it back into `main` with `--no-ff` (no push), deleting branch and checkout. Inside a herdr session (`HERDR_ENV=1`) the worktree gets its own herdr workspace. `--carry <file>` (repeatable) moves an untracked file of the calling checkout to the same path in the worktree, skips a committed unchanged one and refuses a modified tracked one, all checked before anything is created. `--agent <prompt>` (herdr only) starts Claude Code in the left pane with `herdr agent start` (retried while the pane's shell is still starting, `agent_pane_busy`), waits until it is idle and submits the prompt with `herdr agent prompt` (no command-line length limit); the global `~/.claude/CLAUDE.md` (section "Worktree session") tells Claude when to use it. `lib/vscode-workspace.sh` adds `<repo>.worktrees` as a root folder to the first `*.code-workspace` in `$VSCODE_WORKSPACES` (default `~/.config/vscode`, not stowed, not versioned) that has the repo or a folder above it as a root folder, and removes it after the last worktree; files are written with `jq --tab` and no final newline, as VS Code writes them. `lib/ui.sh` is a trimmed copy of the `ui_*` helpers of the sflabio umbrella repo's `.mise/common.sh`.

## Common Commands

### Full System Setup
```bash
./setup.sh
```
Installs Homebrew and mise, prompts for user details, installs brew/custom/mise tools, Claude Code plugins, npm and pip packages, stows dotfiles, and writes `~/.gitconfig.local`. Paths (`config.yml`, `custom/`, the stow directory) are resolved relative to the script via `DOTFILES_DIR`, so it can be run from any directory.

### Partial Setup Flags
```bash
./setup.sh --dotfiles  # Only symlink dotfiles (stow), no package installation
./setup.sh --brew      # Only install Homebrew formulas and casks
./setup.sh --custom    # Only run custom/install_*.sh scripts
./setup.sh --mise      # Only install mise-managed tools
./setup.sh --npm       # Only install global npm packages
./setup.sh --pip       # Only install global pip packages
./setup.sh --claude    # Only add Claude Code marketplaces, install plugins, set the statusLine, merge permissions.deny in ~/.claude/settings.json and register MCP servers (idempotent; needs ~/.local/bin/claude)
```
Useful for testing configuration changes or re-running a single install step without a full setup.

### Teardown/Uninstall
```bash
./teardown.sh
```
**Note**: Currently disabled. The script needs to be manually uncommented before use. Would unstow all dotfiles.

### Adding Packages
- **Homebrew**: add to `brews` in `config.yml` (with `cask: true` for casks), run `./setup.sh --brew`
- **mise tool**: add to `[tools]` in `stow/mise/.config/mise/config.toml` as `<major>.<minor>`, run `./setup.sh --mise`, then `mise lock --global` in `~`; commit `config.toml`, `mise.lock` and, for `npm:` tools, `locks/`
- **Custom tool**: create an idempotent `custom/install_<name>.sh`, add `<name>` to `custom` in `config.yml`
- **Stow package**: create `stow/<name>/<path-from-home>/...`, add to `stows` in `config.yml`, run `stow <name>`
- **Shell integration**: add `stow/zsh/.config/zsh/zshrc.d/enable.<tool>.zsh` guarded by `command -v <tool>`

## Important Files

- `stow/nvim/.config/nvim/`: Neovim (LazyVim) configuration, adapted from omerxx/dotfiles
- `stow/herdr/.config/herdr/`: herdr configuration and herdr-plus plugin config (plugin auto-installed by `enable.herdr.zsh`)
- `stow/vscode/Library/Application Support/Code/User/settings.json`: VS Code user settings (incl. `terminal.integrated.rightClickBehavior: nothing` so herdr gets the right-click); `keybindings.json` next to it
- `stow/claude/.claude/statusline.sh`: Claude Code statusline generated by [cc-statusline](https://github.com/chongdashu/cc-statusline) (`npx @chongdashu/cc-statusline@latest init`, then move the result from `~/.claude/statusline.sh` into the repo and `stow -R claude` — the generator ignores `--output` and writes nothing with `--no-install`)
- `stow/claude/.claude/statusline-wrapper.sh`: The actual `statusLine` command; forwards the JSON payload to Orca's hook (`~/.orca/agent-hooks/claude-statusline.sh`, if present) in the background, then runs `statusline.sh`. `configure_claude_statusline` in `setup.sh` writes only the `.statusLine` key and `configure_claude_permissions` only adds to `.permissions.deny` of `~/.claude/settings.json` (backup in `settings.json.bak`); `settings.json` itself is not stowed
