#!/usr/bin/env python3
"""The settings per project that the tmux scripts read, from the file steward.nvim
(:Steward settings) edits and NeoVim reads its own sections of:

    ${XDG_CONFIG_HOME:-~/.config}/dev-environment/project-settings.json

    {
      "version": 1,
      "projects": {
        "default":   { "pane": { "picker": "Claude Code" } },
        "./queries": { "pane": { "open": "Inquerier (database)" } }
      }
    }

The ones read here (pane_setting in tmux-helpers.sh), each a name in its
PANE_KINDS:

    pane.open      what the main pane is in a new session and once the last pane
                   but the radar column closes, or Picker (the default) to be
                   asked (Set-NeovimLayout.sh, Restore-PickerPane.sh)
    pane.picker    what the picker offers first, so what Enter alone picks;
                   NeoVim by default (Select-PaneKind.sh)

A project's key is read as a themes.json key is (themes.py):

    Directory      path-like: the sessions on that folder or one under it, the
                   deepest one winning. Relative to the code folder (./name for
                   one of its folders), ~/... or absolute
    SessionName    anything else: the session of that name or prefix+$ label
    default        every other project

Each setting comes from the deepest Directory that has it, else from the
SessionName, else from default. An ssh or Docker session is on none of this
machine's folders, so it only takes default's.

    project_settings.py <setting> <session> <path> [<ssh_target>]
        the setting (pane.open) for the session, or nothing
"""

from __future__ import annotations

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import project_folders  # noqa: E402
import themes  # noqa: E402
import tmux_link  # noqa: E402

VERSION = 1


def settings_path() -> str:
    return os.path.join(os.path.dirname(project_folders.settings_path()), "project-settings.json")


def load(path: str | None = None) -> dict[str, dict]:
    """{project key: its settings}; empty when the file is missing, or broken
    (with a warning on stderr)."""
    path = path or settings_path()
    try:
        with open(path, encoding="utf-8") as file:
            data = json.load(file)
    except FileNotFoundError:
        return {}
    except (OSError, ValueError) as error:
        print(f"project_settings: ignoring {path}: {error}", file=sys.stderr)
        return {}
    if not isinstance(data, dict) or data.get("version", VERSION) != VERSION:
        print(f"project_settings: ignoring {path}: not a version {VERSION} object", file=sys.stderr)
        return {}
    projects = data.get("projects")
    if not isinstance(projects, dict):
        return {}
    return {key.strip(): value for key, value in projects.items() if isinstance(value, dict)}


def _value(settings: dict, setting: str) -> str | None:
    """The text at a dotted path, or None."""
    value = settings
    for part in setting.split("."):
        value = value.get(part) if isinstance(value, dict) else None
    return value if isinstance(value, str) and value else None


def _label(session: str) -> str | None:
    """The session's prefix+$ label, from Set-SessionLabel.sh's file: a hook
    copies it to @session_label, maybe after a new session is laid out."""
    cache = os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache")
    try:
        with open(os.path.join(cache, "tmux", "session-names"), encoding="utf-8") as file:
            for line in file:
                name, label, target, *_ = line.rstrip("\n").split("\t") + ["", ""]
                if name == session and not target:
                    return label
    except (OSError, ValueError):
        pass
    return None


def setting_for(projects: dict[str, dict], setting: str, session: str, path: str,
                target: str = "") -> str | None:
    """The setting for a session, or None when nothing sets it."""
    values = {key: _value(settings, setting) for key, settings in projects.items()}
    values = {key: value for key, value in values.items() if value}
    by_name = by_dir = None
    if not target and any(key != "default" for key in values):
        root = tmux_link.code_folder()
        here = os.path.realpath(path)
        names = {session, _label(session)}
        deepest = -1
        for key, value in values.items():
            kind = themes.key_kind(key)[0]
            if kind == "session" and key in names:
                by_name = by_name or value
            elif kind == "directory":
                folder = os.path.realpath(project_folders.resolve(key, root))
                if os.path.commonpath([here, folder]) == folder and len(folder) > deepest:
                    deepest, by_dir = len(folder), value
    return by_dir or by_name or values.get("default")


def main(argv: list[str]) -> int:
    if len(argv) not in (3, 4):
        print(__doc__, file=sys.stderr)
        return 2
    value = setting_for(load(), *argv)
    if value:
        print(value)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
