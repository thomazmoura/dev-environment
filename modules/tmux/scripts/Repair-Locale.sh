#!/usr/bin/env bash
# Writes the tmux commands that drop the locale variables naming a locale this
# machine does not have from the server's global environment, for common.conf
# to source-file at load.
#
# Usage: Repair-Locale.sh <file>
#   Run from common.conf with a blocking run-shell, before the first session's
#   panes start, which then sources <file>. It never calls back into tmux:
#   a blocking run-shell would hold the server while it did. Its environment is
#   the server's global one, which is what it checks.
#
# ssh carries the client's LANG and LC_* along (`SendEnv LANG LC_*`), and a
# tmux server started by an ssh command keeps them: tmux-link from Apollo,
# whose desktop sets LC_CTYPE and the rest to pt_BR.UTF-8, left every pane on
# Abelha, which has no pt_BR locale, with them. A variable whose locale is
# missing is unset, so LANG and LC_ALL decide; LANG itself becomes C.UTF-8.
# Only the locale categories: LC_TERMINAL=Termux and the like stay.
#
# A machine with the locale installed keeps it, and a reload finds nothing to
# do: the file is then empty.

out="${1:?file}"
mkdir -p "$(dirname "$out")"

# Lowercase, codeset without the dash: pt_BR.UTF-8 and locale -a's pt_BR.utf8
# are the same locale.
normalize() { printf '%s' "$1" | tr 'A-Z' 'a-z' | sed 's/utf-8/utf8/'; }

available="$(locale -a 2>/dev/null | while IFS= read -r l; do normalize "$l"; echo; done)"
present() {
  local name
  name="$(normalize "$1")"
  case "$name" in c | posix | c.utf8) return 0 ;; esac
  grep -qxF -- "$name" <<<"$available"
}

{
  for var in LANG LC_ALL LC_CTYPE LC_NUMERIC LC_TIME LC_COLLATE LC_MONETARY \
    LC_MESSAGES LC_PAPER LC_NAME LC_ADDRESS LC_TELEPHONE LC_MEASUREMENT \
    LC_IDENTIFICATION; do
    value="${!var:-}"
    [ -n "$value" ] && ! present "$value" || continue
    if [ "$var" = LANG ]; then
      printf 'set-environment -g LANG C.UTF-8\n'
    else
      printf 'set-environment -gu %s\n' "$var"
    fi
  done
} >"$out"
