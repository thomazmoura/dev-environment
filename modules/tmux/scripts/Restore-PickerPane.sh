#!/usr/bin/env bash
# Keeps a laid-out window from running out of panes to work in: when a pane
# closes and what is left of the window is nothing, or only the Git and Agents
# feeds (and the notes pane), the project's pane.open (:Steward settings,
# main_pane_kind in tmux-helpers.sh) takes the closed pane's place -- the picker
# (Select-PaneKind.sh) unless one is set.
#
# tmux has no hook that fires before a pane closes, so the layout windows get
# the next best thing: Set-NeovimLayout.sh marks them @layout_window and turns
# remain-on-exit on, so a pane whose command ends stays behind, dead, and the
# pane-died hook hands it here before it is gone. Here it is either killed --
# the window still has a pane to work in, and it closes as it always did -- or
# respawned as that kind, in the very spot it held, and focused. A window's last pane is
# only ever respawned, so the window and the session outlive it; prefix+C-b x on
# it still closes them, since kill-pane never leaves a dead pane.
#
# A pane that ends within $retry_seconds of being reopened here comes back as
# the picker whatever pane.open says: a tool that fails at once (not installed,
# say) would otherwise reopen forever. It is also the way to something else:
# close the pane again right away.
#
# The picker never reopens itself: Esc or C-c in it just ends it, and it comes
# through here like any other pane -- killed if the window still has a content
# pane, respawned as pane.open or a fresh picker if only the feeds are left.
#
# prefix+C-b x is the one close with no dead pane to hand over. The
# after-kill-pane hook runs this without a pane: it looks through every layout
# window for one left with only the feeds, and has Set-NeovimLayout.sh put the
# main pane back beside them -- the same repair prefix+v makes. A window whose
# last pane was killed is gone by then, as it should be.
#
# Windows laid out before this existed have neither option until prefix+v (or
# prefix+V) is run in them once.
#
# Usage: Restore-PickerPane.sh [pane]
#   pane   a dead pane, from the pane-died hook. Omitted, every layout window is
#          checked instead.
#
# Registered in modules/tmux/common.conf.
set -uo pipefail

source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/tmux-helpers.sh"

# A hook has nobody to report a failure to.
die() { exit 0; }

dead="${1:-}"
retry_seconds=10

# A window zoomed with prefix+z whose zoomed pane has just closed gets its
# stashed panes back first: without them it looks like only the feeds are
# left, and the stash would be stranded.
"$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/Switch-PaneZoom.sh" --sweep || true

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

if [ -n "$dead" ]; then
  # '|' rather than spaces: read collapses runs of whitespace, which would
  # shift the fields of a window that has no @layout_window.
  IFS='|' read -r pane_dead layout_window reopened_at start < <(tmux display-message -p -t "$dead" \
    '#{pane_dead}|#{@layout_window}|#{@main_reopened_at}|#{pane_start_command}' 2>/dev/null) || exit 0
  # Gone already, alive again, or remain-on-exit someone else asked for.
  [ "$pane_dead" = 1 ] && [ "$layout_window" = yes ] || exit 0

  if ! only_feeds "$dead" "$dead"; then
    tmux kill-pane -t "$dead"
    exit 0
  fi

  main_pane_kind "$dead"
  now=$(date +%s)
  if [ "$opened" != Picker ] && [ $((now - ${reopened_at:-0})) -lt "$retry_seconds" ]; then
    opened=Picker opened_role=picker
    opened_command="bash ~/.modules/tmux/scripts/Select-PaneKind.sh"
  fi

  # respawn-pane reruns the pane's own command: none, for every pane new_pane
  # or a new session opens, which means the user's login shell -- the shell
  # new_pane types into, for its profile's environment. Anything else gets
  # that shell explicitly. One command list, so the pane turns into its new
  # kind in one screen update.
  if [ -n "$start" ]; then
    queue respawn-pane -t "$dead" "exec ${SHELL:-bash} -l"
  else
    queue respawn-pane -t "$dead"
  fi
  queue_label "$dead" "$opened"
  queue set -p -t "$dead" @layout_role "$opened_role"
  queue set -p -t "$dead" @main_reopened_at "$now"
  # The pane takes the focus, as it does when Set-NeovimLayout.sh puts one
  # back: a pane that closed while another one was focused -- a feed, say --
  # would otherwise leave a new picker waiting unnoticed. Touching the git
  # feed first keeps C-h from the pane landing on Git, as it does there.
  git=$(tmux list-panes -t "$dead" -F '#{pane_id}|#{@layout_role}' | sed -n 's/|git$//p' | head -n1)
  [ -z "$git" ] || queue select-pane -t "$git"
  queue select-pane -t "$dead"
  queue send-keys -t "$dead" "$(closing_line "$opened_command")" C-m
  send_batch
  exit 0
fi

# No dead pane: a kill-pane. after-kill-pane can't say which window lost the
# pane, so all of them are checked; there are never many. A window with a dead
# pane in it is left to that pane's own pane-died run, which respawns it, rather
# than getting a second one from here.
while IFS='|' read -r window layout_window pane; do
  [ "$layout_window" = yes ] || continue
  ! tmux list-panes -t "$window" -F '#{pane_dead}' | grep -qx 1 || continue
  only_feeds "$window" || continue
  # -k: Repair-Layouts.sh, on the same hook, may have put the main pane back
  # while this waited for the layout lock. Without it the focus would then go to
  # $pane, a feed; a main pane this run brings back is focused either way.
  "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/Set-NeovimLayout.sh" -k "$pane"
done < <(tmux list-windows -a -F '#{window_id}|#{@layout_window}|#{pane_id}')

exit 0
