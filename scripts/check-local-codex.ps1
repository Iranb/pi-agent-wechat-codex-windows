$ErrorActionPreference = 'Stop'

try {
    $defaultModel = & (Join-Path $PSScriptRoot 'sync-local-codex-models.ps1')
    Write-Host "Local Codex gateway is ready. Pi default: $defaultModel"
}
catch {
    Write-Error "Local Codex gateway check failed: $($_.Exception.Message)"
    exit 1
}
