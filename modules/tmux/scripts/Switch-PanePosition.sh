#!/usr/bin/env bash
# Swaps two panes of a window: each takes the other's place and size, and the
# focus stays with <pane> wherever it lands.
#
# The radar column (Git, Agents and the notes pane) stays put: its panes are
# sized by role, so one moved out of the column would be squeezed to the
# column's width by the next repair (Repair-Layouts.sh). Swapping one shows a
# message instead.
#
# Usage: Switch-PanePosition.sh <pane> <other>
#
# Run by prefix+m in modules/tmux/common.conf, which shows the pane numbers and
# passes the pane it was pressed in and the one chosen.
set -euo pipefail

pane=$1 other=$2
[ "$pane" != "$other" ] || exit 0

pane_role="$(tmux display-message -p -t "$pane" '#{@layout_role}')"
other_role="$(tmux display-message -p -t "$other" '#{@layout_role}')"

for role in "$pane_role" "$other_role"; do
  case "$role" in
    git | agents | notes)
      tmux display-message "The Git, Agents and Notes panes can't be swapped"
      exit 0
      ;;
  esac
done

# Without -d the -t pane gets the focus.
swap=(swap-pane -s "$other" -t "$pane")

# set_role <pane> <role>: adds it to the list, unset when <role> is empty.
set_role() {
  if [ -n "$2" ]; then
    swap+=(";" set -p -t "$1" @layout_role "$2")
  else
    swap+=(";" set -p -u -t "$1" @layout_role)
  fi
}

# The terminal role is the bottom row's fixed height (Set-NeovimLayout.sh), so
# it stays with the row rather than following the terminal out of it.
if [ "$pane_role" != "$other_role" ] &&
  { [ "$pane_role" = terminal ] || [ "$other_role" = terminal ]; }; then
  set_role "$pane" "$other_role"
  set_role "$other" "$pane_role"
fi

tmux "${swap[@]}"
