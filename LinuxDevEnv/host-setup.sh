# PowerShell comes from the powershell-lts package (7.6, .NET 10, supported until
# Nov 2028), not powershell (7.7+, .NET 11): PSWSMan's Enable-PSWSMan doesn't run
# on .NET 11 yet. Both packages own /usr/bin/pwsh, so drop the latter first.
if dpkg -s powershell >/dev/null 2>&1; then
  sudo apt remove -y powershell
fi

sudo apt update \
  && sudo apt install -y \
    apt-transport-https \
    curl \
    gnupg \
    software-properties-common \
  && curl -sSL -o /tmp/packages-microsoft-prod.deb https://packages.microsoft.com/config/ubuntu/24.04/packages-microsoft-prod.deb \
  && sudo dpkg -i /tmp/packages-microsoft-prod.deb \
  && rm -f /tmp/packages-microsoft-prod.deb \
  && sudo apt update \
  && sudo apt install -y \
    apt-utils \
    bat \
    build-essential \
    fd-find \
    git \
    htop \
    iproute2 \
    iputils-ping \
    less \
    locales \
    lsb-release \
    make \
    man-db \
    maven \
    net-tools \
    openjdk-21-jdk-headless \
    openjdk-25-jre-headless \
    pandoc \
    pkg-config \
    postgresql-client \
    powershell-lts \
    procps \
    pipx \
    python3 \
    python3-pip \
    python3-venv \
    ripgrep \
    silversearcher-ag \
    strace \
    tmux \
    tzdata \
    unzip \
    wget \
  && sudo apt autoremove -y \
  && sudo rm -rf /var/lib/apt/lists/* \
  && sudo locale-gen en_US.UTF-8;

echo "Setting environment variables"
environment_file="/etc/environment"
if ! grep -q "^TZ" $environment_file; then
    echo "TZ=America/Sao_Paulo" | sudo tee -a $environment_file
fi
if ! grep -q "^LANG" $environment_file; then
    echo "LANG=en_US.UTF-8" | sudo tee -a $environment_file
fi
if ! grep -q "^LC_ALL" $environment_file; then
    echo "LC_ALL=en_US.UTF-8" | sudo tee -a $environment_file
fi
if ! grep -q "^LANGUAGE" $environment_file; then
    echo "LANGUAGE=en_US.UTF-8" | sudo tee -a $environment_file
fi
if ! grep -q "^TERM" $environment_file; then
    echo "TERM=xterm-256color" | sudo tee -a $environment_file
fi
if ! grep -q "^DOTNET_WATCH_RESTART_ON_RUDE_EDIT" $environment_file; then
    echo "DOTNET_WATCH_RESTART_ON_RUDE_EDIT=1" | sudo tee -a $environment_file
fi
# Skip the telemetry upload and first-run banner on every dotnet invocation
if ! grep -q "^DOTNET_CLI_TELEMETRY_OPTOUT" $environment_file; then
    echo "DOTNET_CLI_TELEMETRY_OPTOUT=1" | sudo tee -a $environment_file
fi
if ! grep -q "^DOTNET_NOLOGO" $environment_file; then
    echo "DOTNET_NOLOGO=1" | sudo tee -a $environment_file
fi
# The first-run experience re-extracts bundled assets; nothing here needs it
if ! grep -q "^DOTNET_SKIP_FIRST_TIME_EXPERIENCE" $environment_file; then
    echo "DOTNET_SKIP_FIRST_TIME_EXPERIENCE=1" | sudo tee -a $environment_file
fi

# The pwsh profile takes the machine's shared ssh-agent as is, without asking it
# for its keys (linux-profile.ps1), so a key that left the agent is put back by
# ssh itself the first time it is used. At the top of the file: an option after the
# first Host block would only apply to that host.
echo "Letting ssh add keys back to the agent on first use"
ssh_config="$HOME/.ssh/config"
mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
if ! grep -qs "^AddKeysToAgent" "$ssh_config"; then
    { printf 'AddKeysToAgent yes\n\n'; cat "$ssh_config" 2>/dev/null; } > "$ssh_config.tmp" &&
        mv "$ssh_config.tmp" "$ssh_config" && chmod 600 "$ssh_config"
fi

echo "Installing fzf (newer version)"
pwsh -NoProfile -Command "Invoke-WebRequest https://github.com/junegunn/fzf/releases/download/v0.54.3/fzf-0.54.3-linux_amd64.tar.gz -OutFile fzf.tar.gz && tar -xzvf ./fzf.tar.gz -C $HOME/.local/bin && rm ./fzf.tar.gz"

# Make fdfind be callable as fd
sudo pwsh -NoProfile -Command 'New-Item -Type HardLink -Path /usr/bin/fd -Target /usr/bin/fdfind'

# Get the current modules path and make a symbolic link to it on $HOME/.modules
script_path="$(cd "$(dirname "$0")" && pwd)"
modules_path="$script_path/../modules"
echo "Creating symbolink link on $HOME/.modules to $modules_path"
pwsh -NoProfile -Command "New-Item -Type SymbolicLink -Path $HOME/.modules -Target $modules_path"
sudo pwsh -NoProfile -Command "New-Item -Type SymbolicLink -Path /root/.modules -Target $modules_path"

# dotnet installation
sudo pwsh -NoProfile -Command "$HOME/.modules/dotnet/ubuntu-24-04-dotnet-setup.ps1"

# PowerShell modules installation
pwsh -NoProfile -File "$HOME/.modules/powershell/pwsh-setup.ps1"

# NeoVim Installation
pwsh -NoProfile -File "$HOME/.modules/neovim-install/Install-Neovim.ps1"

# Debugger installation
pwsh -NoProfile -File "$HOME/.modules/debugging/Install-NetCoreDbg.ps1"
pwsh -NoProfile -File "$HOME/.modules/debugging/Install-JavaDebug.ps1"

# Node installation
pwsh -NoProfile -File $HOME/.modules/node/Setup-NVS.ps1 &&
pwsh -NoProfile -File $HOME/.modules/node/Setup-NVS.ps1

# NeoVim Requirements
pwsh -NoProfile -File $HOME/.modules/neovim-base/neovim-setup.ps1

# Tree-sitter CLI (required by nvim-treesitter's main branch, and by the
# :TSUpdate that runs when lazy.nvim installs it below)
pwsh -NoProfile -File $HOME/.modules/neovim-treesitter/Install-TreeSitterCli.ps1

# Azure-CLI and its extensions. The pipx venv runs on the system python3, so an
# OS upgrade that moves to a new Python leaves az unable to import its own
# packages; reinstall it then, since `pipx install` sees it installed and stops
export PATH="$HOME/.local/bin:$PATH"
if ! az --version >/dev/null 2>&1; then
  if pipx list --short 2>/dev/null | grep -q '^azure-cli '; then
    pipx reinstall azure-cli
  else
    pipx install azure-cli
  fi
fi
chmod +x $HOME/.modules/azure-cli-extensions/azure-extensions-setup.sh && $HOME/.modules/azure-cli-extensions/azure-extensions-setup.sh

# Delta diff installation
pwsh -NoProfile -File $HOME/.modules/git/delta-setup.ps1

# Every repository's .notes (the tmux layout's Notes pane) stays out of git:
# make sure the global excludes file delta-setup.ps1 points git at lists it.
git_excludes="$(git config --global core.excludesFile || true)"
git_excludes="${git_excludes/#\~/$HOME}"
git_excludes="${git_excludes//\$HOME/$HOME}"
if [ -n "$git_excludes" ] && ! grep -qxF .notes "$git_excludes" 2>/dev/null; then
  echo ".notes" >> "$git_excludes"
  echo "Added .notes to the global gitignore ($git_excludes)"
fi

# herdr (terminal multiplexer used as the runtime for coding agents; also
# installs the agent state hooks and the Claude Code agent skill)
pwsh -NoProfile -File $HOME/.modules/herdr/Install-Herdr.ps1

# sqlcmd (SQL Server command-line client; go-sqlcmd's release binary)
pwsh -NoProfile -File $HOME/.modules/sqlcmd/Install-Sqlcmd.ps1

# pdf2md and pdfcat (PDFs as Markdown, in the terminal and in NeoVim)
pwsh -NoProfile -File $HOME/.modules/pdf/Install-PdfTools.ps1

# agent-radar (reads each coding agent's screen to say which one is waiting on
# you; bound to prefix + t then a/A, and summarised in the status bar). No
# installer: the scripts run in place out of $HOME/.modules, so only the
# executable bit has to be guaranteed.
chmod +x $HOME/.modules/agent-radar/scripts/* $HOME/.modules/agent-radar/hooks/*

# git-radar (one row per tmux session: branch, commits to push/pull and
# working-tree counts; bound to prefix + R). Same story -- no installer,
# it runs in place out of $HOME/.modules and shares the sampling machinery in
# modules/tmux/scripts/radar_cache.py.
chmod +x $HOME/.modules/git-radar/scripts/*

# scripts (your own scripts, picked in a pane with prefix + s). No
# installer either: the picker and the library run in place out of
# $HOME/.modules, so a committed script is live without re-running this.
chmod +x $HOME/.modules/scripts/scripts/* $HOME/.modules/scripts/library/*

# tmux config (no plugins: the theme and status bar are modules/tmux's own)
pwsh -NoProfile -Command "'source $HOME/.modules/wsl2/tmux.conf' > $HOME/.tmux.conf"

# Claude Code skills. Every folder in modules/skills is linked into
# ~/.claude/skills under its own name, which keeps edits to them live without a
# reinstall. herdr's skill is the exception: it is generated from its own binary
# by Install-Herdr.ps1 above.
pwsh -NoProfile -Command "New-Item -Type Directory -Path $HOME/.claude/skills -Force"
for skill in "$modules_path"/skills/*/; do
  skill="${skill%/}"
  pwsh -NoProfile -Command "New-Item -Force -Type SymbolicLink -Path $HOME/.claude/skills/$(basename "$skill") -Target $skill"
done

# Codex skills, adapted from Claude Code and linked so repository edits stay live.
pwsh -NoProfile -File "$modules_path/codex-skills/Install-Skills.ps1"

# GitHub Copilot CLI skills, linked the same way.
pwsh -NoProfile -File "$modules_path/copilot-skills/Install-Skills.ps1"

# Claude Code status line (the vim mode as a Nerd Font icon, in place of the
# built-in "-- INSERT --"). The script runs in place out of $HOME/.modules;
# only the statusLine key of ~/.claude/settings.json is set.
chmod +x $HOME/.modules/claude/statusline.py
pwsh -NoProfile -File $HOME/.modules/claude/Install-ClaudeStatusLine.ps1

# NeoVim LSP Configuration
pwsh -NoProfile -File $HOME/.modules/neovim-lsp/Setup-NeoVimLSP.ps1

# Postgres Language Server (VS Code extension Supabase.postgrestools)
pwsh -NoProfile -File "$script_path/Install-PostgresLanguageServer.ps1"

# Shell config folders and .files
pwsh -NoProfile -Command "New-Item -ItemType SymbolicLink -Path $HOME/.vim -Target $HOME/.local/share/nvim/site"

pwsh -NoProfile -Command "New-Item -Type SymbolicLink -Path $HOME/.shell -Target $modules_path/shell"

pwsh -NoProfile -Command "New-Item -Type Directory $HOME/.config -Force"
pwsh -NoProfile -Command "New-Item -Type SymbolicLink -Path $HOME/.config/powershell -Target $modules_path/powershell-config"

pwsh -NoProfile -Command "New-Item -Type SymbolicLink -Path $HOME/.config/nvim -Target $modules_path/nvim-config"

# herdr config (the file, not the directory: herdr writes its logs, sockets and
# session state next to it and those must not land in the repo)
pwsh -NoProfile -Command "New-Item -Type Directory -Path $HOME/.config/herdr -Force"
pwsh -NoProfile -Command "New-Item -Force -Type SymbolicLink -Path $HOME/.config/herdr/config.toml -Target $modules_path/herdr/config.toml"

# Terminal emulators (both act as hosts for tmux)
pwsh -NoProfile -Command "New-Item -Force -Type SymbolicLink -Path $HOME/.config/ghostty -Target $modules_path/ghostty"
pwsh -NoProfile -Command "New-Item -Force -Type SymbolicLink -Path $HOME/.wezterm.lua -Target $modules_path/wezterm/wezterm.lua"

# Ghostty background image: the photo is not part of this repo. Whichever
# of ~/.terminal-background.{png,jpg,jpeg} exists is wired into the
# optional `config-file = ?background.conf` include; with none present the
# include is simply absent and Ghostty stays on the theme background.
# (wezterm.lua probes the same paths on its own.)
ghostty_background=""
for ext in png jpg jpeg; do
    if [ -f "$HOME/.terminal-background.$ext" ]; then
        ghostty_background="$HOME/.terminal-background.$ext"
        break
    fi
done
if [ -n "$ghostty_background" ]; then
    sed "s|@IMAGE@|$ghostty_background|" \
        "$modules_path/ghostty/background.conf.template" \
        > "$modules_path/ghostty/background.conf"
else
    rm -f "$modules_path/ghostty/background.conf"
fi

pwsh -NoProfile -Command "New-Item -Type Directory -Path $HOME/.local/share/nvim -Force"
pwsh -NoProfile -Command "New-Item -Type SymbolicLink -Path $HOME/.local/share/nvim/site -Target $modules_path/vim"

# NeoVim plugins (lazy.nvim, pinned by modules/nvim-config/lazy-lock.json).
# Needs both the ~/.config/nvim and the site symlinks above.
$HOME/neovim/bin/nvim --headless "+Lazy! restore" +qa || $HOME/neovim/bin/nvim --headless "+Lazy! restore" +qa

# Spell files (needs the site symlink above, since it writes through it)
pwsh -NoProfile -File $HOME/.modules/neovim-base/Install-SpellFiles.ps1

# $CODE_FOLDER from steward.nvim's code-folder setting, for every shell and ssh
# command (modules/tmux/scripts/code-folder-env.sh): on the first line of
# ~/.bashrc, above its "not interactive, return" guard, which is where an
# `ssh host cmd` still reads it.
code_folder_env='[ -r "$HOME/.modules/tmux/scripts/code-folder-env.sh" ] && . "$HOME/.modules/tmux/scripts/code-folder-env.sh" # dev-environment: CODE_FOLDER'
touch "$HOME/.bashrc"
if ! grep -qF '# dev-environment: CODE_FOLDER' "$HOME/.bashrc"; then
    if [ -s "$HOME/.bashrc" ]; then
        sed -i "1i\\$code_folder_env" "$HOME/.bashrc"
    else
        echo "$code_folder_env" > "$HOME/.bashrc"
    fi
fi

# The script library (modules/scripts/library, prefix,s) on PATH, so its scripts
# also run by name from any shell. First line of ~/.bashrc too, so an
# `ssh host <script>` finds them. pwsh adds it in linux-profile.ps1.
scripts_path='[ -d "$HOME/.modules/scripts/library" ] && export PATH="$PATH:$HOME/.modules/scripts/library" # dev-environment: scripts library'
if ! grep -qF '# dev-environment: scripts library' "$HOME/.bashrc"; then
    sed -i "1i\\$scripts_path" "$HOME/.bashrc"
fi

# User environment variables
pwsh -NoProfile -Command "if ( ! (Test-Path $HOME/.profile.ps1) ) { New-Item -Path $HOME/.profile.ps1 }"
powershell_profile="$HOME/.profile.ps1"
if ! grep -q "^\$env:ASPNETCORE_Kestrel__Certificates__Default__Path" $powershell_profile; then
    echo "\$env:ASPNETCORE_Kestrel__Certificates__Default__Path=\"$HOME/.shared/aspnet-localhost.pfx\"" | tee -a $powershell_profile
fi
if ! grep -q "^\$env:ASPNETCORE_Kestrel__Certificates__Default__Password" $powershell_profile; then
    echo "\$env:ASPNETCORE_Kestrel__Certificates__Default__Password=\"p455W0rd\"" | tee -a $powershell_profile
fi
if ! grep -q "^\$env:DOTNET_SKIP_AUTO_URLS" $powershell_profile; then
    echo "\$env:DOTNET_SKIP_AUTO_URLS=\$True" | tee -a $powershell_profile
fi
if ! grep -q "^\$env:DOTNET_WATCH_RESTART_ON_RUDE_EDIT" $powershell_profile; then
    echo "\$env:DOTNET_WATCH_RESTART_ON_RUDE_EDIT=1" | tee -a $powershell_profile
fi
if ! grep -q "^\$env:DOTNET_CLI_TELEMETRY_OPTOUT" $powershell_profile; then
    echo "\$env:DOTNET_CLI_TELEMETRY_OPTOUT=1" | tee -a $powershell_profile
fi
if ! grep -q "^\$env:DOTNET_NOLOGO" $powershell_profile; then
    echo "\$env:DOTNET_NOLOGO=1" | tee -a $powershell_profile
fi
if ! grep -q "^\$env:DOTNET_ROOT" $powershell_profile; then
    echo "\$env:DOTNET_ROOT='/usr/share/dotnet'" | tee -a $powershell_profile
fi
if ! grep -q "^\$env:PATH" $powershell_profile; then # To add clip.exe, explorer.exe and win32yank.exe
    echo "\$env:PATH="\${env:PATH}:/mnt/c/Windows/system32:/mnt/c/Windows:/mnt/c/Program Files/Neovim/bin/"
" | tee -a $powershell_profile
fi

# Create a symbolic link to win32yank.exe
sudo pwsh -Command 'if (Test-Path "/mnt/c/Program Files/Neovim/bin/win32yank.exe") { New-Item -Force -Type SymbolicLink -Path "/usr/bin/win32yank.exe" -Target "/mnt/c/Program Files/Neovim/bin/win32yank.exe" }'

# Increase the number of inotify watchers
if ! grep -q "^fs\.inotify\.max_user_instances" /etc/sysctl.conf; then
    echo fs.inotify.max_user_instances=524288 | sudo tee -a /etc/sysctl.conf && sudo sysctl -p
fi

# What the ssh clients reaching tmux here need from sshd (asks for sudo)
echo "Setting up sshd for the ssh clients"
"$script_path/sshd-setup.sh"

# Run environment initialization
pwsh -File $HOME/.modules/wsl2/Start-DevSession.ps1

