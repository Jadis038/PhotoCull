# 开发环境变量（独立便携工具链，位于仓库同级 toolchain\ 目录）
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$WsRoot = "C:\Users\16774\.gemini\antigravity\scratch\PhotoCull"
if ($PSScriptRoot -and (Test-Path (Join-Path $PSScriptRoot '..\src'))) {
    $WsRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
}
$TcRoot = Join-Path $WsRoot "toolchain"
$env:DOTNET_ROOT = Join-Path $TcRoot "dotnet"
if ($env:PATH -notlike "*$($env:DOTNET_ROOT)*") { $env:PATH = "$env:DOTNET_ROOT;$env:PATH" }
$env:WIX_EXE = Join-Path $TcRoot "wix\wix.exe"
$env:DOTNET_CLI_TELEMETRY_OPTOUT = "1"
$env:DOTNET_NOLOGO = "1"
$env:DOTNET_SKIP_FIRST_TIME_EXPERIENCE = "1"
$env:DOTNET_CLI_HOME = Join-Path $TcRoot "clihome"
$env:NUGET_PACKAGES = Join-Path $TcRoot "nugetcache"
$env:NUGET_HTTP_CACHE_PATH = Join-Path $TcRoot "nugethttpcache"
$env:TEMP = Join-Path $TcRoot "tmp"
$env:TMP = $env:TEMP
$env:YING_SHAI_DATA = Join-Path $TcRoot "appdata\影·筛"
New-Item -ItemType Directory -Force $env:TEMP | Out-Null
$global:REPO = Join-Path $WsRoot "yingshai"
