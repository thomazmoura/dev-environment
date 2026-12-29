#!/usr/bin/env bash
# The picker pane of the default layout, and the pane opener behind prefix+e,
# prefix+E, prefix+Space and prefix+S-Space.
#
# Without a kind it runs inside a pane: an fzf list of what the pane could be
# (PANE_KINDS in tmux-helpers.sh -- NeoVim, Terminal, the coding agents,
# Workhorse, Paperboy, Steward, the repository's .notes, the database UI, the script library), and the pane turns into whatever
# is chosen -- Scripts into prefix+s's script picker, asking right here. Enter straight away picks NeoVim,
# or the project's pane.picker setting (:Steward settings, project_settings.py),
# which is listed first.
# Enter on something that is not an option asks again; Esc or C-c closes the
# pane, and Restore-PickerPane.sh puts the project's pane.open, or a new picker,
# back if that leaves the window with nothing but the Git, Agents and Notes panes.
# Set-NeovimLayout.sh starts it in the main pane of every new session, so a
# session opens on Git, Agents and this question rather than on a NeoVim you
# may not want -- unless the project's pane.open setting answers it beforehand.
#
# With a kind it splits a new pane off -t running that kind, the way
# New-ToolPane.sh does -- prefix+e and prefix+- then e open NeoVim that way,
# prefix+E and prefix+- then E a bare NeoVim (NORC), run by bash, not pwsh.
# The kind Picker splits off
# a new pane that asks, the way the layout's picker does -- prefix+Space and
# prefix+- then Space. With -w the new pane is a window of its own instead of
# a split: prefix+c opens a picker that way, in place of tmux's bare new-window.
# With -r it takes -t's own place instead: whatever runs there is killed and
# the pane respawned as the kind, at the very same bounds -- prefix+S-Space
# turns the pane into a fresh picker that way, a quick NeoVim reset. When that
# pane is the only one in a laid-out window but the Git, Agents and Notes panes,
# it becomes the project's pane.open instead, as it does when it closes
# (main_pane_kind), and a picker only without one.
# Besides -r, a new pane is the only way to get one outside a new session:
# nothing types the picker into a pane that is already there.
#
# In an ssh session (prefix+n) the picker itself runs here, where fzf is, and
# the chosen tool runs on the remote like every other pane (pane_command) --
# but for Scripts, a picker too, which runs here and does that itself.
#
# Usage: Select-PaneKind.sh [-t <target>] [-v | -w | -r] [kind]
#   -t <target>   with a kind: the pane the split is relative to; bindings pass
#                 "#{pane_id}". Without one: the pane to turn (default $TMUX_PANE)
#   -v            with a kind: split below instead of to the right
#   -w            with a kind: open it in a new window instead of a split
#   -r            with a kind: replace the target pane with it instead of a split
#   kind          one of PANE_KINDS, or Picker for a new pane that asks (with
#                 -r on a window's last content pane, the project's pane.open);
#                 omitted, this pane asks
set -euo pipefail

source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/tmux-helpers.sh"

target=""
direction="-h"
window=""
replace=""
while getopts ":t:vwr" option; do
  case "$option" in
    t) target="$OPTARG" ;;
    v) direction="-v" ;;
    w) window="yes" ;;
    r) replace="yes" ;;
    *) die "Select-PaneKind.sh: unknown option -$OPTARG" ;;
  esac
done
shift $((OPTIND - 1))

kind="${1:-}"

# A kind given: a new pane of it. This runs from `run-shell -b`, so failures
# go to the status line.
if [ -n "$kind" ]; then
  origin="$(current_pane "$target")"
  open() {
    if [ -n "$window" ]; then
      new_window "$origin" "$1" "$2" >/dev/null
    elif [ -n "$replace" ]; then
      replace_pane "$origin" "$1" "$2" >/dev/null
      # A layout pane keeps its place in the layout under its new kind: the
      # picker's role, NeoVim's, or none, as when the picker turns into it.
      if [ -n "$(tmux display-message -p -t "$origin" '#{@layout_role}')" ]; then
        case "$1" in
          Picker) tmux set -p -t "$origin" @layout_role picker ;;
          NeoVim) tmux set -p -t "$origin" @layout_role neovim ;;
          *) tmux set -p -u -t "$origin" @layout_role ;;
        esac
      fi
    else
      new_pane "$origin" "$1" "$2" "$direction" >/dev/null
    fi
  }
  # Always local, like the layout's picker: fzf runs here, and the pane hands
  # what it becomes to pane_command itself.
  if [ "$kind" = Picker ]; then
    if [ -n "$replace" ] && is_last_content_pane "$origin"; then
      main_pane_kind "$origin"
      replace_pane "$origin" "$opened" "$opened_command" >/dev/null
      tmux set -p -t "$origin" @layout_role "$opened_role"
      exit 0
    fi
    open "Picker" "bash ~/.modules/tmux/scripts/Select-PaneKind.sh"
    exit 0
  fi
  pane_kind "$origin" "$kind" || warn "Select-PaneKind.sh: unknown kind $kind"
  if [ -n "$kind_local" ]; then
    open "$kind" "$kind_command"
  else
    open "$kind" "$(pane_command "$origin" "$kind_command" "$kind_no_exit" "$kind_no_pwsh")"
  fi
  exit 0
fi

# No kind: this pane asks. Enter on something that is not an option brings the
# list back; Esc or C-c ends the script and so closes the pane. Putting a pane
# back when that leaves the window with no content pane is the pane-died hook's
# job (Restore-PickerPane.sh), not this loop's.
require_tools tmux fzf
pane="$(current_pane "${target:-${TMUX_PANE:-}}")"
# The preferred kind goes to the top rather than under the cursor, so it is
# still the best match that Enter takes once a query is typed.
preferred="$(pane_setting "$pane" picker)"
kinds=()
[ -z "$preferred" ] || kinds+=("$preferred")
for kind in "${PANE_KINDS[@]}"; do
  [ "$kind" = "$preferred" ] || kinds+=("$kind")
done
while :; do
  status=0
  kind="$(printf '%s\n' "${kinds[@]}" |
    fzf --reverse --no-sort --prompt='pane> ' --header='What should this pane be?')" || status=$?
  # 1 is fzf's "no match": Enter on a query that matches nothing. Anything
  # else -- 130 for Esc or C-c, 2 for an error -- closes the pane.
  [ "$status" -eq 0 ] || [ "$status" -eq 1 ] || exit 0
  [ -n "$kind" ] && pane_kind "$pane" "$kind" && break
done

label_pane "$pane" "$kind"

# The layout's role for this pane follows what it became: NeoVim takes the
# neovim role, so prefix+v and prefix+V see the editor they expect; anything
# else gives the role up, so prefix+V knows NeoVim is missing and brings it.
if [ "$(tmux display-message -p -t "$pane" '#{@layout_role}')" = picker ]; then
  if [ "$kind" = NeoVim ]; then
    tmux set -p -t "$pane" @layout_role neovim
  else
    tmux set -p -u -t "$pane" @layout_role
  fi
fi

clear
if [ -n "$kind_local" ]; then
  exec bash -c "$kind_command"
fi
exec bash -c "$(pane_command "$pane" "$kind_command" "$kind_no_exit")"
