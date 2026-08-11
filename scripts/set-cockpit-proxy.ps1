$ErrorActionPreference = 'Stop'

$proxyUrl = 'socks5://127.0.0.1:18080'
$cockpitRoot = 'C:\Users\Administrator\.antigravity_cockpit'
$utf8 = [System.Text.UTF8Encoding]::new($false)

function Save-JsonFile {
    param(
        [Parameter(Mandatory)] [string]$Path,
        [Parameter(Mandatory)] $Value,
        [switch]$Compress
    )

    $json = if ($Compress) {
        $Value | ConvertTo-Json -Depth 30 -Compress
    }
    else {
        $Value | ConvertTo-Json -Depth 30
    }
    [System.IO.File]::WriteAllText($Path, $json + [Environment]::NewLine, $utf8)
}

$globalPath = Join-Path $cockpitRoot 'config.json'
$globalConfig = Get-Content -Raw -Encoding UTF8 -LiteralPath $globalPath | ConvertFrom-Json
$globalConfig.global_proxy_enabled = $true
$globalConfig.global_proxy_url = $proxyUrl
$globalConfig.global_proxy_no_proxy = '127.0.0.1,localhost,::1'
Save-JsonFile -Path $globalPath -Value $globalConfig

$sidecarPath = Join-Path $cockpitRoot 'codex_local_access_sidecar\config.json'
$sidecarConfig = Get-Content -Raw -Encoding UTF8 -LiteralPath $sidecarPath | ConvertFrom-Json
$sidecarConfig.'proxy-url' = $proxyUrl
Save-JsonFile -Path $sidecarPath -Value $sidecarConfig

$updatedAccounts = 0
$authRoot = Join-Path $cockpitRoot 'codex_local_access_sidecar\auths'
Get-ChildItem -LiteralPath $authRoot -File -Filter '*.json' | ForEach-Object {
    $auth = Get-Content -Raw -Encoding UTF8 -LiteralPath $_.FullName | ConvertFrom-Json
    if ($auth.type -eq 'codex' -and -not $auth.disabled) {
        $auth.proxy_url = $proxyUrl
        Save-JsonFile -Path $_.FullName -Value $auth -Compress
        $updatedAccounts++
    }
}

Write-Output "Cockpit proxy: $proxyUrl"
Write-Output "Updated Codex accounts: $updatedAccounts"
