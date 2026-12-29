#!/usr/bin/env bash
# Shared helpers for the tmux binding scripts. Sourced, never run.
#
# Every pane the bindings open goes through new_pane. That chain used to be
# spelled out inline in tmux.conf, once per binding and through three levels of
# quoting:
#
#   split-window -h; select-pane -T "X"; set -p @pane_label "X"; \
#     send-keys "pwsh -C \"tool\" && exit" C-m
#
# Fifteen copies of it, each one a chance to forget the @pane_label (which is
# what Select-Pane.sh lists panes by) or to lose a backslash. Now the quoting
# lives here.
#
# Sourced by a caller that has already set `set -euo pipefail`; nothing here
# runs at source time beyond sourcing ssh-helpers.sh, which is definitions too.
# Same convention as modules/herdr/scripts/workspace-actions.sh.

source "$(dirname "${BASH_SOURCE[0]}")/ssh-helpers.sh"

# --- Failure reporting -------------------------------------------------------
# die assumes it is running inside a popup, where the message would vanish with
# the popup: it holds the popup open until the user has read it. Scripts that
# run from `run-shell -b` have no surface at all, so they use warn.
die() { printf '%s\n' "$*" >&2; read -rsn1 -p "Press any key to close..." _; exit 1; }

# warn puts the message on the tmux status line, which is the only thing a
# backgrounded run-shell can still write to once its pane context is gone.
# It exits 0 all the same: run-shell reports any other status ("... returned 1")
# in whichever pane is current, on top of the message already shown.
warn() { tmux display-message "$*"; exit 0; }

require_tools() {
  local tool
  for tool in "$@"; do
    command -v "$tool" >/dev/null || die "Required tool not found: $tool"
  done
}

# --- Directory guards --------------------------------------------------------
# The runner bindings all start with `cd <glob>` against the pane's current
# path, so pointing one at the wrong directory used to open a pane whose only
# content was pwsh's "Cannot find path" spew. directory_matches lets the caller
# check the glob first and say something useful instead.

# directory_matches <path> <glob>
# True when <path> contains at least one *directory* matching <glob>. The
# trailing slash on the pattern is what restricts the match to directories, and
# nullglob is what makes a miss expand to nothing rather than to the pattern
# itself. Both live inside the subshell so the caller's shell options and
# positional parameters are left alone.
directory_matches() {
  local path=$1 glob=$2
  (
    cd "$path" 2>/dev/null || exit 1
    shopt -s nullglob
    set -- $glob/
    [ "$#" -gt 0 ]
  )
}

# shell_quote <string>
# Quotes a string as a shell literal. Needed because the pane commands are
# *typed into* a shell by send-keys, so any path or message that reaches one has
# to survive a round of shell parsing -- an apostrophe in "There's no ..." is
# enough to break the line otherwise. %q is bash's own quoting, and the panes
# run bash, so its $'...' form for odd characters is understood at the far end.
shell_quote() {
  printf '%q' "$1"
}

# notice_command <message>
# A pane command that shows <message> and waits for a single keypress; the pane
# closes with it, as every new_pane does. Used in place of the real tool command
# when a directory guard fails: the message needs to stay on screen (a status
# line one is gone in seconds), but the pane has no reason to outlive it.
notice_command() {
  printf 'clear; echo; echo %s; echo; read -rsn1 -p %s _' \
    "$(shell_quote "$1")" "$(shell_quote 'Press any key to close...')"
}

# held_on_failure <command>
# <command>, but when it exits non-zero the pane stays open on its output until
# a key is pressed. For the radar feeds (New-ToolPane.sh -H, Set-NeovimLayout.sh):
# a feed that crashes on start would otherwise close at once, the layout would
# open it again, and the traceback would never be on screen long enough to read.
# A normal close (q, Ctrl-C) exits 0 and still closes straight away.
held_on_failure() {
  printf '%s || { echo; read -rsn1 -p %s _; }' \
    "$1" "$(shell_quote 'Press any key to close...')"
}

# --- Panes -------------------------------------------------------------------
# The standard layout's terminal row, as a percentage of the window's height:
# prefix+v fits the row back to it (Set-NeovimLayout.sh), and prefix+" opens
# the first terminal of a window at it (New-ToolPane.sh -r terminal -v).
TERMINAL_HEIGHT_PCT=16

# content_row <pane>
# Sets content_row_args to the split-window arguments, after the -v and -l,
# that put a new row under the whole content area of <pane>'s window --
# every pane right of the radar column -- whichever pane is split: the first
# terminal of prefix+" (New-ToolPane.sh) and prefix+V (Set-NeovimLayout.sh).
#
# tmux can't split a part of a row of panes, so the split goes under the whole
# window (-f), column included, and the column panes are moved straight back to
# the left edge (-f -h -b), full height again, at the sizes they had. new_pane
# hands its split arguments to tmux as they are, so the moves ride along after
# a ";" in the split's own command list: tmux does not redraw in between, and
# the squeezed column never shows. The same arguments work after a join-pane,
# which is how Set-NeovimLayout.sh puts its new row in. -d leaves the focus on
# the new row. Without a column the whole window is the content area, and -f
# alone does it.
content_row() {
  local window=$1 id left width height role first anchor i
  local -a column=() widths=() heights=() top_row=()
  content_row_args=(-f)
  while IFS='|' read -r id left width height role _; do
    case "$role" in
      git | agents | notes) [ "$left" != 0 ] || { column+=("$id") widths+=("$width") heights+=("$height"); } ;;
    esac
  done < <(tmux list-panes -t "$window" -F '#{pane_id}|#{pane_left}|#{pane_width}|#{pane_height}|#{@layout_role}|#{pane_top}' |
    sort -t'|' -k6,6n)
  [ "${#column[@]}" -gt 0 ] || return 0
  anchor="$(tmux list-panes -t "$window" -F '#{pane_id} #{pane_left} #{pane_top}' |
    awk -v left=$((widths[0] + 1)) '$2 == left && $3 == 0 { print $1; exit }')"
  [ -n "$anchor" ] || return 0

  first=${column[0]}
  content_row_args+=(";" move-pane -d -f -h -b -l "${widths[0]}" -s "$first" -t "$anchor")
  # The rest go under the first from the bottom up, each split off it, so each
  # takes its own height from the first, which is left the remainder.
  for ((i = ${#column[@]} - 1; i > 0; i--)); do
    content_row_args+=(";" move-pane -d -v -l "${heights[i]}" -s "${column[i]}" -t "$first")
  done
  # Putting the column back takes its width unevenly from the content panes,
  # so the ones along the top get the widths they had back -- all but the
  # last, which is left what remains.
  while read -r id width; do
    top_row+=("$id $width")
  done < <(tmux list-panes -t "$window" -F '#{pane_left} #{pane_top} #{pane_id} #{pane_width}' |
    awk -v column="${widths[0]}" '$1 > column && $2 == 0 { print $1, $3, $4 }' | sort -n | cut -d' ' -f2-)
  for ((i = 0; i < ${#top_row[@]} - 1; i++)); do
    read -r id width <<<"${top_row[i]}"
    content_row_args+=(";" resize-pane -x "$width" -t "$id")
  done
}

# Titles a pane twice over: `select-pane -T` is what the pane border shows, and
# @pane_label is what Select-Pane.sh reads. Both are needed -- the border title
# is rewritten by any program that emits OSC 2 (pwsh does), while the option
# stays put for the lifetime of the pane.
label_pane() {
  tmux select-pane -t "$1" -T "$2" \; set -p -t "$1" @pane_label "$2"
}

# --- Batches -----------------------------------------------------------------
# Every tmux call that changes something is a screen update of its own -- even
# setting a user option redraws every client -- so a script that splits,
# labels, resizes and records in separate calls shows each step on its way to
# the result. tmux runs a command list before it redraws, so whatever is queued
# here reaches the screen in one go. As Switch-PaneZoom.sh's (which does not
# source this file).
#
# queue <command...> adds a command to the batch; send_batch hands the batch to
# tmux and empties it. tmux drops the rest of a list after a command that
# fails, so a command queued here must be one that cannot.
batch=()
queue() { batch+=("$@" ";"); }
send_batch() {
  [ "${#batch[@]}" -eq 0 ] || tmux "${batch[@]}"
  batch=()
}

# queue_label <pane> <label>
# label_pane, queued.
queue_label() {
  queue select-pane -t "$1" -T "$2"
  queue set -p -t "$1" @pane_label "$2"
}

# pwsh_invocation <command> [no-exit] [no-pwsh]
# Builds the pwsh invocation the bindings send. Without the second argument
# pwsh runs the command and exits with it; with it, pwsh stays interactive
# afterwards. An empty command opens a plain interactive pwsh -- that is what
# the prefix+% and prefix+" terminal splits want. The third leaves pwsh out:
# the command is run by the pane's bash as it is. An ssh session runs the same
# call on the remote (see ssh-helpers.sh).
#
# A pwsh that runs the command and exits gets PWSH_LEAN=1: the profile then
# skips its prompt-only parts (PSReadLine, completers, oh-my-posh) but keeps the
# environment, ssh-agent and code-scripts the tool needs. The interactive ones
# -- the empty command and no-exit -- keep the full profile.
#
# Either way the pane closes when pwsh does: new_pane sees to that.
pwsh_invocation() {
  local command=$1 no_exit=${2:-} no_pwsh=${3:-}
  if [ -n "$no_pwsh" ]; then
    printf '%s' "$command"
  elif [ -z "$command" ]; then
    printf 'pwsh'
  elif [ -n "$no_exit" ]; then
    printf 'pwsh -NoExit -Command "%s"' "$command"
  else
    printf 'PWSH_LEAN=1 pwsh -Command "%s"' "$command"
  fi
}

# pane_command <pane> <command> [no-exit] [no-pwsh]
# What a new pane split off <pane> should run: pwsh_invocation, or the same thing
# over ssh when <pane> belongs to a session opened with prefix+n. Every
# pane-creating script builds its command through here, which is what lets the
# bindings in common.conf stay unaware of ssh sessions.
pane_command() {
  if [ -n "$(ssh_option "$1" @ssh_target)" ]; then
    ssh_command "$@"
  else
    pwsh_invocation "${@:2}"
  fi
}

# closing_line <command>
# The line to type into a pane's shell so the pane runs <command> and then
# closes, whatever way <command> ends: success, failure, or a Ctrl-C.
#
# The shell execs a bash that runs <command>, so no interactive shell is left
# for the pane to fall back to -- when <command> is over, the pane's process is
# gone and tmux closes it. This used to be `<command> && exit`, which left a
# bare shell behind on any failure, and on a cancel: an interactive bash drops
# the rest of the line when a job dies of SIGINT, so not even `; exit` would
# have run. A lone command, like the plain pwsh calls, is exec'd by that bash in
# turn, so there is no extra process between the pane and pwsh.
closing_line() {
  printf 'exec bash -c %s' "$(sq "$1")"
}

# new_pane <target> <label> <command> [split-window args...]
# Splits <target>'s window, labels the new pane, starts <command> in it and
# prints the new pane id. The pane closes when <command> ends (closing_line).
#
# The command is typed into the pane with send-keys rather than handed to
# split-window as its shell-command so it starts from the user's interactive
# shell, with everything that shell's profile puts in the environment.
new_pane() {
  local target=$1 label=$2 command=$3
  shift 3
  local pane
  pane="$(tmux split-window -t "$target" -c '#{pane_current_path}' -P -F '#{pane_id}' "$@")"
  tmux select-pane -t "$pane" -T "$label" \; set -p -t "$pane" @pane_label "$label" \; \
    send-keys -t "$pane" "$(closing_line "$command")" C-m
  printf '%s' "$pane"
}

# new_direct_pane <target> <label> <command> [split-window args...]
# new_pane, but <command> is the pane's own process, handed to split-window,
# instead of a line typed into an interactive shell -- no bash prompt, no
# ~/.bashrc to load first. For a plain local pwsh (prefix+% and prefix+"),
# whose profile sets what it would have taken from the bashrc
# (powershell-config/linux-profile.ps1). The pane closes when <command> ends.
new_direct_pane() {
  local target=$1 label=$2 command=$3
  shift 3
  local pane arg
  local -a split=() rest=()
  # The args may carry more commands after the split's own (content_row's
  # "; move-pane ..."): the shell-command goes before the first ";", or it
  # would land on the last of them instead.
  for arg in "$@"; do
    if [ "${#rest[@]}" -gt 0 ] || [ "$arg" = ";" ]; then rest+=("$arg"); else split+=("$arg"); fi
  done
  pane="$(tmux split-window -t "$target" -c '#{pane_current_path}' -P -F '#{pane_id}' "${split[@]}" "exec $command" "${rest[@]}")"
  label_pane "$pane" "$label"
  printf '%s' "$pane"
}

# new_window <target> <label> <command>
# new_pane, but in a new window of <target>'s session -- at the next free index,
# like tmux's own new-window -- instead of a split. Prints the new pane id.
new_window() {
  local target=$1 label=$2 command=$3
  local session pane
  session="$(tmux display-message -p -t "$target" '#{session_id}')"
  pane="$(tmux new-window -t "$session:" -c "$(tmux display-message -p -t "$target" '#{pane_current_path}')" -P -F '#{pane_id}')"
  label_pane "$pane" "$label"
  tmux send-keys -t "$pane" "$(closing_line "$command")" C-m
  printf '%s' "$pane"
}

# replace_pane <pane> <label> <command>
# new_pane, but in <pane> itself instead of a split: whatever runs there is
# killed and the pane respawned -- same id, same spot, same size -- in its
# current directory, where <command> starts the way it does in a new pane. No
# pane closes on the way, so neither the pane-died nor the after-kill-pane hook
# (Restore-PickerPane.sh) fires. Prints the pane id.
#
# respawn-pane reruns the pane's own command: none, for every pane new_pane or
# a new session opens, which means the user's login shell. Anything else gets
# that shell explicitly, as Restore-PickerPane.sh does. One command list, so
# the pane turns into <command> in one screen update.
replace_pane() {
  local pane=$1 label=$2 command=$3
  local path start
  IFS='|' read -r path start < <(tmux display-message -p -t "$pane" '#{pane_current_path}|#{pane_start_command}')
  if [ -n "$start" ]; then
    queue respawn-pane -k -t "$pane" -c "$path" "exec ${SHELL:-bash} -l"
  else
    queue respawn-pane -k -t "$pane" -c "$path"
  fi
  queue_label "$pane" "$label"
  queue send-keys -t "$pane" "$(closing_line "$command")" C-m
  send_batch
  printf '%s' "$pane"
}

# --- Pane kinds ----------------------------------------------------------------
# What the picker pane of the default layout offers (Select-PaneKind.sh), in
# the order it lists them: the first is what Enter picks straight away, unless
# the pane.picker setting puts another one there (pane_setting). steward.nvim's
# settings.schema.json lists them too, as the values of pane.open and pane.picker.
PANE_KINDS=("NeoVim" "Terminal" "Claude Code" "Copilot" "Codex" "Open Code" "Workhorse" "Workhorse (builds)" "Paperboy" "Steward" "Notes" "Inquerier (database)" "Scripts")

# pane_kind <pane> <kind>
# Sets kind_command, kind_no_exit and kind_no_pwsh to what a pane of <kind> runs, ready for
# pane_command -- or, when kind_local is set, to run here as it is, without it. The one place these commands are spelled for the layout
# (Set-NeovimLayout.sh), the picker, prefix+e and prefix+E -- the prefix+t bindings in
# common.conf use the same strings.
#
# A remote without this dev-environment has no pwsh profile and no ~/.modules,
# so NeoVim is plain nvim there and the terminal a plain login shell.
pane_kind() {
  local pane=$1 kind=$2 bare=""
  if [ -n "$(ssh_option "$pane" @ssh_target)" ] && ! ssh_is_devenv "$pane"; then
    bare="yes"
  fi
  kind_no_exit=""
  kind_no_pwsh=""
  kind_local=""
  case "$kind" in
    NeoVim)
      # No no-exit: quitting NeoVim closes its pane, as quitting an agent does,
      # instead of leaving a pwsh prompt where the editor was. No node to pick
      # first: the LSP servers and Copilot bring their own (lsp.lua, ai.lua).
      kind_command="nvim"
      ;;
    "NeoVim (NORC)")
      # prefix+E: NeoVim without the vimrc or plugins, so no LSP packages to
      # install first, and run straight from bash -- no pwsh to start or
      # profile to load. Not in PANE_KINDS -- the picker does not offer it.
      kind_command="nvim -u NORC"
      kind_no_pwsh="no-pwsh"
      ;;
    Notes)
      # The picker's Notes and the layout's notes pane (Set-NeovimLayout.sh):
      # NeoVim on the repository's .notes, with the notes profile
      # (nvim-config/notes.lua) -- bare but for tmux navigation and a
      # transparent background; it creates the file when missing and deletes
      # it on <Leader>d -- or, on an ssh host without the modules, NORC. The
      # root is found where the command runs, so the same string serves a
      # local pane and a remote one.
      local profile="~/.config/nvim/notes.lua"
      [ -n "$bare" ] && profile="NORC"
      kind_command="nvim -u $profile \"\$(git rev-parse --show-toplevel 2>/dev/null || pwd)/.notes\""
      kind_no_pwsh="no-pwsh"
      ;;
    Terminal)
      # Refresh git state, load the fzf helpers and build the project if it
      # needs it, then leave the shell open.
      kind_no_exit="no-exit"
      if [ -n "$bare" ]; then
        kind_command=""
      else
        kind_command='psgit && psfzf && Build-DotnetProjectIfNeeded'
      fi
      ;;
    "Claude Code") kind_command="claude" ;;
    Copilot)
      # The Copilot CLI is a node package.
      if [ -n "$bare" ]; then
        kind_command="copilot --max-ai-credits 500"
      else
        kind_command="Use-NodeVersion && copilot --max-ai-credits 500"
      fi
      ;;
    Workhorse | "Workhorse (builds)" | Paperboy | Steward)
      # NeoVim opened on workhorse.nvim's last query or the pipelines of the
      # pane's repository (every pipeline outside one), paperboy.nvim's inbox,
      # or steward.nvim's project folders -- the projects.json prefix+/ reads
      # (nvim-config/lua/plugins/personal.lua). Through pwsh like NeoVim, whose
      # profile is what sets $PAPERBOY_EWS_URL and the Azure DevOps settings.
      # g:no_statusline drops the status bar (config/options.lua): the plugin's
      # view is the whole pane. --cmd, not -c, so it is set before the config
      # reads it. Single quotes: pwsh_invocation wraps the whole command in
      # double ones.
      local startup="Workhorse resume"
      [ "$kind" = "Workhorse (builds)" ] && startup="Workhorse builds here"
      [ "$kind" = Paperboy ] && startup="Paperboy inbox"
      [ "$kind" = Steward ] && startup="Steward projects"
      kind_command="nvim --cmd 'let g:no_statusline = 1' -c '$startup'"
      ;;
    "Inquerier (database)")
      # NeoVim with inquerier.nvim on and its windows open
      # (nvim-config/lua/plugins/inquerier.lua). Through pwsh like NeoVim, and
      # with its status bar, which shows the connection and any open
      # transaction. Single quotes: pwsh_invocation wraps the whole command in
      # double ones.
      kind_command="nvim -c 'Inquerier'"
      ;;
    Codex) kind_command="codex" ;;
    "Open Code") kind_command="nvs use latest && opencode" ;;
    Scripts)
      # prefix+s's script picker (modules/scripts), asking in this pane. Local,
      # like the picker pane itself: fzf is here, and Select-Script.sh hands the
      # chosen script to pane_command on its own, so in an ssh session it still
      # lists and runs the remote's library.
      kind_command="bash ~/.modules/scripts/scripts/Select-Script.sh"
      kind_local="local"
      ;;
    *) return 1 ;;
  esac
}

# pane_setting <pane> <open|picker>
# Prints the kind project-settings.json sets for <pane>'s session
# (project_settings.py): what its main pane opens as (open, see main_pane_kind)
# or what its picker offers first (picker). Nothing when it is not set, or is not in PANE_KINDS --
# which says so in the status line -- and nothing for an open of Picker, which
# is what not setting it means.
pane_setting() {
  local pane=$1 setting=$2 session path target value kind
  [ -f "${XDG_CONFIG_HOME:-$HOME/.config}/dev-environment/project-settings.json" ] || return 0
  session="$(tmux display-message -p -t "$pane" '#{session_name}')"
  path="$(tmux display-message -p -t "$pane" '#{session_path}')"
  target="$(ssh_option "$pane" @ssh_target)"
  value="$(python3 "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/project_settings.py" \
    "pane.$setting" "$session" "$path" "$target" 2>/dev/null)" || return 0
  [ -n "$value" ] || return 0
  [ "$setting" != open ] || [ "$value" != Picker ] || return 0
  for kind in "${PANE_KINDS[@]}"; do
    [ "$kind" != "$value" ] || { printf '%s' "$kind"; return 0; }
  done
  tmux display-message "project-settings.json: pane.$setting is not a pane kind: $value"
}

# main_pane_kind <pane>
# Sets opened, opened_command and opened_role to what the main pane of <pane>'s
# window opens as when nothing else is there to work in -- in a new session, once
# the last pane but the radar column has closed, or when prefix+S-Space replaces
# that pane: the project's pane.open,
# or the picker when it has none. The role is the @layout_role the picker leaves
# a pane it turned into that kind: NeoVim's, or none (empty).
main_pane_kind() {
  local pane=$1
  opened="$(pane_setting "$pane" open)"
  opened_role=""
  if [ -z "$opened" ]; then
    # Always local: fzf runs here.
    opened=Picker opened_role=picker
    opened_command="bash ~/.modules/tmux/scripts/Select-PaneKind.sh"
    return 0
  fi
  [ "$opened" != NeoVim ] || opened_role=neovim
  pane_kind "$pane" "$opened"
  opened_command=$kind_command
  [ -n "$kind_local" ] || opened_command="$(pane_command "$pane" "$kind_command" "$kind_no_exit" "$kind_no_pwsh")"
}

# only_feeds <window> [except]
# True when every live pane of <window> but <except> is a Git or Agents feed or
# the notes pane --
# labels rather than @layout_role, so a feed opened with prefix+r/R counts
# too -- or when there is no such pane at all.
only_feeds() {
  local window=$1 except=${2:-} id pane_dead label
  while IFS='|' read -r id pane_dead label; do
    [ "$id" != "$except" ] && [ "$pane_dead" != 1 ] || continue
    case "$label" in
      Git | Agents | Notes) ;;
      *) return 1 ;;
    esac
  done < <(tmux list-panes -t "$window" -F '#{pane_id}|#{pane_dead}|#{@pane_label}' 2>/dev/null)
}

# is_last_content_pane <pane>
# True when <pane> is the one pane to work in of a laid-out window: every other
# one is a feed or the notes pane, and it is not one itself. Not in a window
# zoomed with prefix+z, whose other panes are only parked elsewhere.
is_last_content_pane() {
  local pane=$1 layout_window zoomed label
  IFS='|' read -r layout_window zoomed label < <(tmux display-message -p -t "$pane" \
    '#{@layout_window}|#{@zoom_stash}|#{@pane_label}')
  [ "$layout_window" = yes ] && [ -z "$zoomed" ] || return 1
  case "$label" in
    Git | Agents | Notes) return 1 ;;
  esac
  only_feeds "$pane" "$pane"
}

# has_notes <pane>
# Whether the project of <pane>'s session keeps notes: a .notes file at the root
# of the repository the session was opened on (or in that directory, outside a
# repository). Exits 0 for yes, 1 for no and 2 when an ssh session's host could
# not be asked -- a caller should then leave things as they are.
has_notes() {
  local pane=$1 dir root status=0
  if [ -n "$(ssh_option "$pane" @ssh_target)" ]; then
    remote_has_notes "$pane" || status=$?
    case "$status" in
      0) return 0 ;;
      255) return 2 ;;
      *) return 1 ;;
    esac
  fi
  dir="$(tmux display-message -p -t "$pane" '#{session_path}')"
  root="$(git -C "$dir" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$dir")"
  [ -f "$root/.notes" ]
}

# current_pane [target]
# Resolves a binding's target to a concrete pane id, so nothing downstream
# depends on pane indexes or on which client is attached. Bindings pass
# "#{pane_id}"; an empty argument falls back to whatever tmux considers current.
current_pane() {
  if [ -n "${1:-}" ]; then
    tmux display-message -p -t "$1" '#{pane_id}'
  else
    tmux display-message -p '#{pane_id}'
  fi
}
