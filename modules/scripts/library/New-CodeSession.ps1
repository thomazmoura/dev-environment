#!/usr/bin/env pwsh
# Opens a tmux session with the standard layout for a folder (the current one by default).
#
# Usage: New-CodeSession.ps1 [-Path <folder>]
# Hands the folder, made absolute, to modules/tmux/scripts/New-CodeSession.sh,
# the script behind prefix+/ and prefix+C-c. Inside tmux the client is switched
# to the session. Outside tmux -- with no server running yet, or one this
# terminal is not attached to -- the session is opened detached, at this
# terminal's size (starting the server if needed), and attached to through
# Connect-Tmux.sh, as vtmux does (DevHelpers.psm1).
param(
  [string] $Path = '.'
)

$folder = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).ProviderPath
$scripts = "$HOME/.modules/tmux/scripts"

if($env:TMUX) {
  & "$scripts/New-CodeSession.sh" $folder
  exit $LASTEXITCODE
}

$size = $Host.UI.RawUI.WindowSize
$session = @(& "$scripts/New-CodeSession.sh" -d -x $size.Width -y $size.Height $folder | Where-Object { $_ })
if($LASTEXITCODE -ne 0 -or -not $session) { exit 1 }
& "$scripts/Connect-Tmux.sh" $session[-1]
exit $LASTEXITCODE
