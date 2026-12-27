# AGENTS.md

Personal dotfiles + dev environment. Each tool is a folder in `modules/`, deployed to a Docker image (Debian trixie), to an Ubuntu/WSL2 host (`~/.modules` → this repo's `modules/`, so edits take effect without re-running setup), and to Dev Containers. There are no tests, and the only build step is `modules/sql-assist` (C#, rebuilt with its `Build-SqlAssist.ps1`).

## Where things are

| When asked about | Look in | Details |
|---|---|---|
| tmux bindings (`prefix,t,s`, `prefix+n`), layouts, picker/tool panes, popups, ssh/Docker sessions, status bar | `modules/tmux/` (`common.conf` + `scripts/`), `modules/wsl2/tmux.conf` | `.claude/skills/tmux-config/SKILL.md` |
| Linked machines (`prefix,n` to a dev-environment host, `prefix,t,l`), moving the client between machines' tmux servers, `tmux-link` on Termux | `modules/tmux/scripts/` (`tmux_link.py`, `Connect-Tmux.sh`, `Switch-LinkSession.sh`, `link-helpers.sh`), `Termux/` | `.claude/skills/tmux-config/SKILL.md` |
| Git pane / git-radar, Agents pane / agent-radar, agent notifications | `modules/git-radar/`, `modules/agent-radar/` | `.claude/skills/radars/SKILL.md` |
| NeoVim, the Notes pane, Workhorse/Paperboy in NeoVim | `modules/nvim-config/` | `.claude/skills/nvim-config/SKILL.md` |
| Dockerfiles, CI, `host-setup.sh`, symlinks, new modules/tools/LSP servers | `*Dockerfile`, `LinuxDevEnv/`, `modules/entrypoint-config/` | `.claude/skills/deploy/SKILL.md` |
| PowerShell profile and its environment (`~/.profile.ps1`) | `modules/powershell-config/` | |
| PDFs as Markdown (`pdfcat`, `pdf2md`, opening a `*.pdf` in NeoVim) | `modules/pdf/`, `modules/nvim-config/lua/config/pdf.lua` | the scripts' header comments |
| Script library (`prefix,s`) | `modules/scripts/` | its `README.md` |
| sql-assist, our SQL Server and Postgres language servers (formatting, Expand * and Toggle ; code actions, join/INSERT completion, `<Leader>r`'s statements) | `modules/sql-assist/` (C#: `sqlserver/`, `postgres/`, shared `common/`) | its `README.md` |
| Inquerier, the SQL client (`<Leader>db`, the picker pane's Inquerier) | `<code folder>/inquerier.nvim` (its own repository), `modules/nvim-config/lua/plugins/inquerier.lua` | its `README.md` and `AGENTS.md` |
| Drawer, the file explorer (`<Leader>e`) | `<code folder>/drawer.nvim` (its own repository), `modules/nvim-config/lua/plugins/editor.lua` | its `README.md` and `AGENTS.md` |
| .NET debugging in NeoVim (`<Leader>dr`/`dR` projects, `<Leader>dt` tests, attaching to `dotnet watch`), netcoredbg | `modules/nvim-config/lua/config/dotnet_debug/`, `modules/debugging/` | its `README.md` |
| Project folders file (`~/.config/dev-environment/projects.json`) and steward.nvim (`:Steward projects`, `~/code/steward.nvim`) | `modules/tmux/scripts/project_folders.py`, `Get-ProjectFolders.py` | `.claude/skills/tmux-config/SKILL.md` |
| Settings per project (`~/.config/dev-environment/project-settings.json`, `:Steward settings`): the pane a session opens on and the picker's first option | `modules/tmux/scripts/project_settings.py` | `.claude/skills/tmux-config/SKILL.md` |
| Global Claude Code skills (linked into `~/.claude/skills`) | `modules/skills/` | |

Read the matching skill file before changing an area (Claude Code loads it automatically).

## Rules

- **Language:** PowerShell for new module scripts, bash where a tool or tmux needs it. Every setup script is idempotent.
- **Header comments:** scripts open with a comment saying what they're for and which binding calls them. Keep them accurate, and match the surrounding comment style.
- **Platforms:** Docker scripts must work on Debian. Host-only, machine-specific setup goes in its own script in `LinuxDevEnv/`.
- **Never:**
  - commit binaries or downloaded artifacts;
  - edit `.docker-variables`;
  - move or rename a module without updating every reference to it (see the deploy skill).
