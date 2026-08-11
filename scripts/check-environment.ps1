$ErrorActionPreference = 'Continue'

$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')

Write-Output "Node:  $(node --version)"
Write-Output "npm:   $(npm --version)"
Write-Output "Git:   $(git --version)"
Write-Output "Pi:    $(pi --version)"
Write-Output "Codex: $(codex --version)"
Write-Output ''
Write-Output 'Pi packages:'
pi list
Write-Output ''
Write-Output 'Pi local Codex provider:'
pi auth check --provider local-codex --json --no-refresh 2>&1
pi --list-models local-codex 2>&1
Write-Output ''
Write-Output 'Local gateway:'
& (Join-Path $PSScriptRoot 'check-local-codex.ps1') 2>&1
Write-Output ''
Write-Output 'Codex CLI login:'
cmd.exe /d /c "codex login status 2>&1"
