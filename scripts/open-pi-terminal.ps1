$ErrorActionPreference = 'Stop'

$terminal = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\wt.exe'
if (-not (Test-Path -LiteralPath $terminal)) {
    throw 'Windows Terminal is not installed or its app execution alias is unavailable.'
}

$startScript = Join-Path $PSScriptRoot 'start-pi.ps1'
& $terminal -w new --size '120,36' powershell.exe -NoLogo -NoExit -ExecutionPolicy Bypass -File $startScript
