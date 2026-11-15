. "$HOME/.modules/powershell/Check-Failure.ps1"

Write-Output "`n->> Installing the node-based Language Servers (with their own node)"
. "$HOME/.modules/neovim-lsp/Install-LanguageServerNodePackages.ps1"

Write-Output "`n->> Creating default Language Servers folder"
New-Item -Force -Type Directory -Path $HOME/.language-servers
Push-Location $HOME/.language-servers

Write-Output "`n->> Installing the Roslyn Language Server (.NET LSP)"
# Replaces OmniSharp, which was archived upstream. This is the same server VS Code's
# C# extension uses, and roslyn.nvim finds it on PATH via ~/.dotnet/tools.
# The Azure DevOps feed is updated several times a day; nuget.org lags well behind.
$RoslynFeed = "https://pkgs.dev.azure.com/azure-public/vside/_packaging/vs-impl/nuget/v3/index.json"
& dotnet tool update --global roslyn-language-server --prerelease --source $RoslynFeed

Write-Output "`n->> Copying custom language config files to user folder"
Copy-Item "$HOME/.modules/neovim-lsp/editorconfig" "$HOME/.editorconfig"


Write-Output "`n->> Installing PowerShell Editor Services (PowerShell LSP)"
# nvim-lspconfig starts it with 4.x's -LogLevel names (Information...), which 3.x
# rejects at startup. Emptied first so an update leaves none of the previous version's DLLs behind.
Invoke-WebRequest "https://github.com/PowerShell/PowerShellEditorServices/releases/download/v4.7.0/PowerShellEditorServices.zip" -OutFile "PowerShellEditorServices.zip"
Remove-Item -Recurse -Force -Path $HOME/.language-servers/powershell -ErrorAction SilentlyContinue
New-Item -Force -Type Directory -Path $HOME/.language-servers/powershell
& Expand-Archive -Force -Path "PowerShellEditorServices.zip" -DestinationPath "$HOME/.language-servers/powershell"
& Remove-Item "PowerShellEditorServices.zip"
# 4.x takes -LogPath (~/.cache/nvim/powershell_es.log, from nvim-lspconfig) as a folder
# and won't start while 3.x's log file of the same name is there.
$OldPsesLog = "$HOME/.cache/nvim/powershell_es.log"
if (Test-Path -PathType Leaf $OldPsesLog) { Remove-Item -Force $OldPsesLog }


Write-Output "`n->> Installing Lua Language Server"
Invoke-WebRequest "https://github.com/LuaLS/lua-language-server/releases/download/3.6.13/lua-language-server-3.6.13-linux-x64.tar.gz" -OutFile "lua-language-server-3.6.13-linux-x64.tar.gz"
New-Item -Force -Type Directory -Path $HOME/.language-servers/lua
& tar -xzvf "./lua-language-server-3.6.13-linux-x64.tar.gz" -C "$HOME/.language-servers/lua"
& Remove-Item "./lua-language-server-3.6.13-linux-x64.tar.gz"


Write-Output "`n->> Installing the Postgres Language Server"
New-Item -Force -Type Directory -Path $HOME/.language-servers/postgres
Invoke-WebRequest "https://github.com/supabase-community/postgres-language-server/releases/download/0.28.2/postgres-language-server_x86_64-unknown-linux-gnu" -OutFile "$HOME/.language-servers/postgres/postgres-language-server"
& chmod +x "$HOME/.language-servers/postgres/postgres-language-server"


Write-Output "`n->> Installing the Eclipse JDT Language Server (Java LSP)"
# jdtls, the server behind VS Code's Java extension, started by nvim-jdtls
# (lua/plugins/lsp.lua) on the Java 25 runtime it needs (projects build on the
# JDK 21, as JavaSE-21). Its debug and test
# bundles come from modules/debugging/Install-JavaDebug.ps1. Emptied first, so an
# update leaves none of the previous version's plugins behind.
$JdtlsVersion = "1.63.0"
$JdtlsBuild = "202610191322"
$JdtlsMarker = "$HOME/.language-servers/jdtls/.version"
if( !(Test-Path $JdtlsMarker) -or ([string](Get-Content $JdtlsMarker -Raw)).Trim() -ne "$JdtlsVersion-$JdtlsBuild" ) {
  Invoke-WebRequest "https://download.eclipse.org/jdtls/milestones/$JdtlsVersion/jdt-language-server-$JdtlsVersion-$JdtlsBuild.tar.gz" -OutFile "jdtls.tar.gz"
  Remove-Item -Recurse -Force -Path $HOME/.language-servers/jdtls -ErrorAction SilentlyContinue
  New-Item -Force -Type Directory -Path $HOME/.language-servers/jdtls | Out-Null
  & tar -xzf "./jdtls.tar.gz" -C "$HOME/.language-servers/jdtls"
  & Remove-Item "./jdtls.tar.gz"
  Set-Content -Path $JdtlsMarker -Value "$JdtlsVersion-$JdtlsBuild"
}


Write-Output "`n->> Installing SQL Tools Service (SQL Server LSP)"
# The server behind VS Code's mssql extension, self-contained (no dotnet needed).
# Emptied first so an update leaves none of the previous version's DLLs behind.
Invoke-WebRequest "https://github.com/microsoft/sqltoolsservice/releases/download/6.0.20261002.1/Microsoft.SqlTools.ServiceLayer-linux-x64-net10.0.tar.gz" -OutFile "sqltoolsservice.tar.gz"
Remove-Item -Recurse -Force -Path $HOME/.language-servers/sqlserver -ErrorAction SilentlyContinue
New-Item -Force -Type Directory -Path $HOME/.language-servers/sqlserver
& tar -xzf "./sqltoolsservice.tar.gz" -C "$HOME/.language-servers/sqlserver"
& Remove-Item "./sqltoolsservice.tar.gz"


Write-Output "`n->> Building sql-assist (our SQL Server and Postgres language servers, modules/sql-assist)"
. "$HOME/.modules/sql-assist/Build-SqlAssist.ps1"

Pop-Location

Throw-ExceptionOnNativeFailure

