param(
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'

$baseUrl = 'http://localhost:63345/v1'
$tokenScript = Join-Path $PSScriptRoot 'get-local-codex-token.ps1'
$modelsPath = 'F:\PiAgent\data\models.json'

$token = & $tokenScript
if ([string]::IsNullOrWhiteSpace($token)) {
    throw 'The local Codex token could not be decrypted.'
}

$headers = @{ Authorization = "Bearer $token" }
$response = Invoke-RestMethod -Method Get -Uri "$baseUrl/models" -Headers $headers -TimeoutSec 8
$modelIds = @(
    $response.data |
        ForEach-Object { [string]$_.id } |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        Sort-Object -Unique
)

if ($modelIds.Count -eq 0) {
    throw 'The gateway returned no model IDs from /models.'
}

$defaultModel = 'gpt-5.6-luna'
if ($modelIds -notcontains $defaultModel) {
    throw "The configured default model '$defaultModel' is not advertised by the gateway."
}

$models = @(
    foreach ($id in $modelIds) {
        $model = [ordered]@{
            id = $id
            name = "Local Codex · $id"
            reasoning = [bool]($id -match '(?i)(codex|gpt-5|o[134])')
            input = @('text')
        }
        if ($id -match '^gpt-5\.6-(?:luna|sol|terra)$') {
            $model.input = @('text', 'image')
            $model.contextWindow = 1050000
            $model.maxTokens = 128000
        }
        $model
    }
)

$config = [ordered]@{
    providers = [ordered]@{
        'local-codex' = [ordered]@{
            baseUrl = $baseUrl
            api = 'openai-responses'
            apiKey = '!C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File F:/PiAgent/scripts/get-local-codex-token.ps1'
            authHeader = $true
            models = $models
        }
    }
}

$json = $config | ConvertTo-Json -Depth 10
[System.IO.File]::WriteAllText($modelsPath, $json + [Environment]::NewLine, [System.Text.UTF8Encoding]::new($false))

if (-not $Quiet) {
    Write-Host "Discovered $($modelIds.Count) model(s):"
    $modelIds | ForEach-Object { Write-Host "  $_" }
    Write-Host "Default model: $defaultModel"
}

Write-Output $defaultModel
