$ErrorActionPreference = 'Stop'

$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')
$env:HTTP_PROXY = 'http://127.0.0.1:18082'
$env:HTTPS_PROXY = 'http://127.0.0.1:18082'
$env:ALL_PROXY = 'socks5://127.0.0.1:18080'
$env:NO_PROXY = 'localhost,127.0.0.1,::1'
$env:PI_CODING_AGENT_DIR = 'F:\PiAgent\data'
[Console]::InputEncoding = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$Host.UI.RawUI.WindowTitle = 'Pi Agent · WeChat · Codex'
Set-Location -LiteralPath 'F:\PiAgent\workspace'

$modelId = 'gpt-5.6-luna'
$syncScript = Join-Path $PSScriptRoot 'sync-local-codex-models.ps1'

try {
    $syncedModel = & $syncScript -Quiet
    if (-not [string]::IsNullOrWhiteSpace($syncedModel)) {
        $modelId = $syncedModel.Trim()
    }
}
catch {
    Write-Warning 'Local Codex gateway is not reachable at http://localhost:63345/v1. Pi will open, but model calls will fail until the gateway is running.'
}

pi --provider local-codex --model $modelId --thinking max --tools read,grep,find,ls,codex_delegate
