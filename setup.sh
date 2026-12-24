#!/usr/bin/env bash

clear

# Shell activation for brew and mise comes from the stowed stow/zsh/.config/zsh/.zprofile and .zshrc

# installl brew
if ! command -v brew &> /dev/null; then
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
else
  echo "Homebrew already installed. Skipping installation."
fi

# install mise
if [ ! -f "$HOME/.local/bin/mise" ]; then
  curl https://mise.run | sh
else
  echo "Mise already installed. Skipping installation."
fi

# Repository root (directory of this script), so setup.sh works wherever the repo is cloned
DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$DOTFILES_DIR/config.yml"
STOW_DIR="$DOTFILES_DIR/stow"

# Prepares the environment by activating mise and installing required tools
# - Activates mise for the shell
# - Installs yq (YAML processor) and gum (shell script UI tool) and puts them on PATH
#   for this script only, without 'mise use -g': that would create a real
#   ~/.config/mise/config.toml when the stowed symlink is missing, which then
#   blocks stowing the mise package
# - Runs mise install to ensure all tools are available for further use
prepare() {
  # Activate mise for the bash shell because this script is run using bash
  eval "$($HOME/.local/bin/mise activate bash)"

  $HOME/.local/bin/mise install yq@latest gum@latest > /dev/null 2>&1
  eval "$($HOME/.local/bin/mise env -s bash yq@latest gum@latest)"

  $HOME/.local/bin/mise install > /dev/null 2>&1
}

# Prepares the environment by activating mise and installing required tools
# - Activates mise for the shell
# - Installs yq (YAML processor) globally
# - Installs gum (shell script UI tool) globally
# - Runs mise install to ensure all tools are available for further use
ask_for_user_details() {
  # Get existing name and email from ~/.user_details if it exists
  NAME_FROM_CONF=""
  EMAIL_FROM_CONF=""
  if [ -f ~/.user_details ]; then
    NAME_FROM_CONF=$(yq -r '.name' ~/.user_details)
    EMAIL_FROM_CONF=$(yq -r '.email' ~/.user_details)
  fi

  echo ""
  echo "🔸 Ask for user details..."

  # ask for confirmation or allow to re-enter name and email using gum
  NAME=$(gum input --value "$NAME_FROM_CONF" --prompt "   Enter your full name: ")
  EMAIL=$(gum input --value "$EMAIL_FROM_CONF" --prompt "   Enter your email: ")

  # Create content for ~/.user_details with the provided name and email and save it
  {
    echo "name: \"$NAME\""
    echo "email: \"$EMAIL\""
  } > ~/.user_details
}

# Prompts the user for their full name and email address
# - Loads existing values from ~/.user_details if the file exists
# - Uses gum to create interactive input prompts with existing values pre-filled
# - Saves the entered name and email to ~/.user_details in YAML format
# - The stored values are used later to configure git and other tools
install_brew_packages() {
  # Iterate all brew packages from the config file
  BREW_COUNT=$(yq '.brews | length' "$CONFIG_FILE")

  eval $(/opt/homebrew/bin/brew shellenv)

  echo ""
  echo "🔸 Installing brew formulas and casks..."

  for i in $(seq 0 $((BREW_COUNT - 1))); do
    name=$(yq ".brews[$i].name" "$CONFIG_FILE")
    cask=$(yq ".brews[$i].cask" "$CONFIG_FILE")

    if [ "$cask" = "true" ]; then
      echo "   Installing cask: ${name}..."
      brew install -q --cask "$name" > /dev/null 2>&1
    else
      echo "   Installing formula: ${name}..."
      brew install -q "$name" > /dev/null 2>&1
    fi
  done
}

# Installs custom tools using installation scripts from $DOTFILES_DIR/custom/
# - Reads the list of custom packages from the config file
# - For each custom package, executes its corresponding install script
# - Install scripts are expected to be located at $DOTFILES_DIR/custom/install_<package>.sh
# - This allows for flexible installation of tools that require custom setup beyond brew
install_custom_tools() {
  # Read custom packages from config.yml
  CUSTOM_PACKAGES=$(yq -r '.custom[]' "$CONFIG_FILE" | tr '\n' ' ')

  echo ""
  echo "🔸 Installing custom tools..."

  for pkg in $CUSTOM_PACKAGES; do
    echo ""
    echo "   Installing: $pkg ..."

    bash "$DOTFILES_DIR/custom/install_$pkg.sh"
  done
}

# Installs the global mise tools
# - The repo's stow/mise/.config/mise/config.toml is the single source of the
#   tool list (pins as <major>.<minor>), with the exact versions in mise.lock next to it
# - Points mise at that file directly, so this also works before stow_dotfiles
#   has linked it to ~/.config/mise/config.toml on a new machine
install_mise_tools() {
  echo ""
  echo "🔸 Installing global mise tools..."

  MISE_GLOBAL_CONFIG_FILE="$DOTFILES_DIR/stow/mise/.config/mise/config.toml" \
    "$HOME/.local/bin/mise" install
}

# Installs global npm packages as specified in config.yml
# - Writes them to ~/.default-npm-packages, which mise installs into every Node
#   version it installs from now on (e.g. a version pinned by a project)
# - Installs them into every Node version mise has already installed, not only
#   the global one, so tools like openwiki also work in projects that pin another version
install_global_npm_packages() {
  # Read npm packages from config.yml
  NPM_PACKAGES=$(yq -r '.npm[]' "$CONFIG_FILE" | tr '\n' ' ')
  NODE_VERSIONS=$($HOME/.local/bin/mise ls --installed node --json | yq -p json -r '.[].version' | tr '\n' ' ')

  echo ""
  echo "🔸 Installing global npm packages..."

  yq -r '.npm[]' "$CONFIG_FILE" > "$HOME/.default-npm-packages"

  for version in $NODE_VERSIONS; do
    for pkg in $NPM_PACKAGES; do
      echo "   Installing: $pkg (node@$version) ..."

      $HOME/.local/bin/mise exec "node@$version" -- npm install --global "$pkg" > /dev/null 2>&1
    done
  done
}

# Installs global pip packages as specified in config.yml
# - Reads the list of pip packages from the config file
# - Iterates through each package and installs it using 'pip install'
# - All output is suppressed for cleaner terminal display
install_global_pip_packages() {
  # Read pip packages from config.yml
  PIP_PACKAGES=$(yq -r '.pip[]' "$CONFIG_FILE" | tr '\n' ' ')

  echo ""
  echo "🔸 Installing global pip packages..."

  for pkg in $PIP_PACKAGES; do
    echo "   Installing: $pkg ..."

    pip install "$pkg" > /dev/null 2>&1
  done
}

# Ensures Claude Code plugin marketplaces and plugins from config.yml are installed
# - Adds each marketplace (GitHub owner/repo) unless it is already registered
# - Installs each plugin (<plugin>@<marketplace>) unless it is already installed
# - Refreshes marketplaces so already installed plugins can be updated
# - Safe to re-run on fresh and existing installations
install_claude_plugins() {
  CLAUDE="$HOME/.local/bin/claude"

  echo ""
  echo "🔸 Installing Claude Code plugins..."

  if [ ! -x "$CLAUDE" ]; then
    echo "   Claude Code not found at $CLAUDE. Run ./setup.sh --custom first."
    return 1
  fi

  MARKETPLACES=$(yq -r '.claude.marketplaces[]' "$CONFIG_FILE" | tr '\n' ' ')
  PLUGINS=$(yq -r '.claude.plugins[]' "$CONFIG_FILE" | tr '\n' ' ')

  failed=0

  known_repos=$("$CLAUDE" plugin marketplace list --json | jq -r '.[].repo // empty')
  for repo in $MARKETPLACES; do
    if echo "$known_repos" | grep -qxF "$repo"; then
      echo "   Marketplace already added: $repo"
    else
      echo "   Adding marketplace: $repo ..."
      "$CLAUDE" plugin marketplace add "$repo" > /dev/null || failed=$((failed + 1))
    fi
  done

  "$CLAUDE" plugin marketplace update > /dev/null 2>&1

  installed=$("$CLAUDE" plugin list --json | jq -r '.[].id // empty')
  for plugin in $PLUGINS; do
    if echo "$installed" | grep -qxF "$plugin"; then
      echo "   Plugin already installed: $plugin"
    else
      echo "   Installing plugin: $plugin ..."
      "$CLAUDE" plugin install "$plugin" --scope user > /dev/null || failed=$((failed + 1))
    fi
  done

  if [ "$failed" -gt 0 ]; then
    echo "   ❌ $failed marketplace/plugin operation(s) failed — check the errors above and config.yml"
    return 1
  fi
}

# Points Claude Code's statusLine at the stowed wrapper (stow/claude/.claude/statusline-wrapper.sh)
# - Only touches the .statusLine key; all other settings are preserved
# - Backs up settings.json before changing it; no-op if already configured
configure_claude_statusline() {
  SETTINGS="$HOME/.claude/settings.json"
  STATUSLINE_CMD="~/.claude/statusline-wrapper.sh"

  echo ""
  echo "🔸 Configuring Claude Code statusline..."

  [ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"

  if [ "$(jq -r '.statusLine.command // empty' "$SETTINGS")" = "$STATUSLINE_CMD" ]; then
    echo "   Statusline already configured"
    return 0
  fi

  echo "   Configuring statusline ..."
  cp "$SETTINGS" "$SETTINGS.bak"
  jq --arg cmd "$STATUSLINE_CMD" '.statusLine = {type: "command", command: $cmd, padding: 0}' \
    "$SETTINGS.bak" > "$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS"
}

# Registers the MCP servers from config.yml in user scope (~/.claude.json), so they
# are available in every project
# - Each command runs as 'sh -c <command>'; it must not contain secrets
# - No-op if a server is already registered with the same command; a changed
#   command replaces the registration; servers not in config.yml are left alone
configure_claude_mcp_servers() {
  CLAUDE="$HOME/.local/bin/claude"
  CLAUDE_JSON="$HOME/.claude.json"

  echo ""
  echo "🔸 Configuring Claude Code MCP servers..."

  if [ ! -x "$CLAUDE" ]; then
    echo "   Claude Code not found at $CLAUDE. Run ./setup.sh --custom first."
    return 1
  fi

  MCP_COUNT=$(yq '.claude.mcp_servers // [] | length' "$CONFIG_FILE")
  failed=0

  for ((i = 0; i < MCP_COUNT; i++)); do
    name=$(yq -r ".claude.mcp_servers[$i].name" "$CONFIG_FILE")
    command=$(yq -r ".claude.mcp_servers[$i].command" "$CONFIG_FILE")

    state=$(jq -r --arg name "$name" --arg cmd "$command" '.mcpServers[$name]
      | if . == null then "missing"
        elif .command == "sh" and .args == ["-c", $cmd] then "current"
        else "changed" end' "$CLAUDE_JSON" 2> /dev/null)

    if [ "$state" = "current" ]; then
      echo "   MCP server already configured: $name"
      continue
    fi

    echo "   Configuring MCP server: $name ..."
    if [ "$state" = "changed" ]; then
      "$CLAUDE" mcp remove --scope user "$name" > /dev/null || { failed=$((failed + 1)); continue; }
    fi
    "$CLAUDE" mcp add --scope user "$name" -- sh -c "$command" > /dev/null || failed=$((failed + 1))
  done

  if [ "$failed" -gt 0 ]; then
    echo "   ❌ $failed MCP server(s) could not be configured — check the errors above and config.yml"
    return 1
  fi
}

# Adds the permissions.deny rules from config.yml to Claude Code's settings
# - Only touches .permissions.deny; existing rules are kept (union)
# - Backs up settings.json before changing it; no-op if all rules are present
configure_claude_permissions() {
  SETTINGS="$HOME/.claude/settings.json"

  echo ""
  echo "🔸 Configuring Claude Code permissions..."

  [ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"

  DENY=$(yq -o=json '.claude.permissions.deny // []' "$CONFIG_FILE")
  missing=$(jq --argjson deny "$DENY" '$deny - (.permissions.deny // []) | length' "$SETTINGS")
  if [ "$missing" -eq 0 ]; then
    echo "   Permissions already configured"
    return 0
  fi

  echo "   Adding $missing deny rule(s) ..."
  cp "$SETTINGS" "$SETTINGS.bak"
  jq --argjson deny "$DENY" '.permissions.deny = ((.permissions.deny // []) + $deny | unique)' \
    "$SETTINGS.bak" > "$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS"
}

# Installs development tools and language runtimes globally using mise
# - Reads the list of mise packages from the config file
# - Iterates through each package (e.g., node, python, ruby)
# - Installs each tool globally using 'mise use -g'
# - All output is suppressed for cleaner terminal display
stow_dotfiles() {
  echo ""
  echo "🔸 Stowing dotfiles..."

  # Read stows from config.yml
  STOWS=$(yq -r '.stows[]' "$CONFIG_FILE" | tr '\n' ' ')

  for stow in $STOWS; do
    echo "   Stowing: $stow ..."
    stow -d "$STOW_DIR" -t "$HOME" --ignore='\.DS_Store' "$stow"
    # stow -d "$STOW_DIR" -t "$HOME" "$stow" --adopt
  done
}

# Uses GNU Stow to symlink dotfiles from the repository to the home directory
# - Reads the list of stow packages from the config file
# - For each package, creates symlinks from $STOW_DIR/<package>/ to ~/
# - This allows version-controlled dotfiles to be easily managed and deployed
# - Stow automatically handles directory structures and prevents conflicts
create_user_specific_files() {
  cat > ~/.gitconfig.local <<EOF
[user]
  name = $NAME
  email = $EMAIL
EOF
}

# === Main script ===

# Check for --dotfiles flag
if [ "$1" = "--dotfiles" ]; then
  prepare
  stow_dotfiles
  echo ""
  echo "✅ Dotfiles stowed successfully!"
  exit 0
fi

# Check for --brew  flag
if [ "$1" = "--brew" ]; then
  prepare
  install_brew_packages
  echo ""
  echo "✅ Brew packages installed successfully!"
  exit 0
fi

# Check for --custom flag
if [ "$1" = "--custom" ]; then
  prepare
  install_custom_tools
  echo ""
  echo "✅ Custom tools installed successfully!"
  exit 0
fi

# Check for --mise flag
if [ "$1" = "--mise" ]; then
  prepare
  install_mise_tools
  echo ""
  echo "✅ Mise tools installed successfully!"
  exit 0
fi

# Check for --npm flag
if [ "$1" = "--npm" ]; then
  prepare
  install_global_npm_packages
  echo ""
  echo "✅ Global npm packages installed successfully!"
  exit 0
fi

# Check for --pip flag
if [ "$1" = "--pip" ]; then
  prepare
  install_global_pip_packages
  echo ""
  echo "✅ Global pip packages installed successfully!"
  exit 0
fi

# Check for --claude flag
if [ "$1" = "--claude" ]; then
  prepare
  install_claude_plugins
  plugins_status=$?
  configure_claude_statusline
  configure_claude_permissions
  configure_claude_mcp_servers
  mcp_status=$?
  [ "$plugins_status" -ne 0 ] || [ "$mcp_status" -ne 0 ] && exit 1
  echo ""
  echo "✅ Claude Code installed successfully!"
  exit 0
fi

prepare
ask_for_user_details
install_brew_packages
install_custom_tools
install_mise_tools
install_claude_plugins || setup_failed=1
configure_claude_statusline
configure_claude_permissions
configure_claude_mcp_servers || setup_failed=1
install_global_npm_packages
install_global_pip_packages
stow_dotfiles
create_user_specific_files

if [ -n "$setup_failed" ]; then
  echo ""
  echo "❌ Setup finished with errors — see the messages above"
  exit 1
fi

readme=$(cat <<EOF
# ✅ Setup completed successfully!
EOF
)

echo "$readme" | gum format -t markdown
echo ""
