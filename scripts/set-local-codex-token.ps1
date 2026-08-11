param(
    [Security.SecureString]$Token
)

$ErrorActionPreference = 'Stop'
$rootDir = Split-Path -Parent $PSScriptRoot
$secretDir = Join-Path $rootDir 'data\secrets'
$secretPath = Join-Path $secretDir 'local-codex-token.dpapi'

if (-not $Token) {
    $Token = Read-Host 'Local OpenAI-compatible gateway token' -AsSecureString
}

New-Item -ItemType Directory -Force -Path $secretDir | Out-Null
$encrypted = ConvertFrom-SecureString -SecureString $Token
[IO.File]::WriteAllText($secretPath, $encrypted + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))
& icacls.exe $secretPath /inheritance:r /grant:r ("$([Security.Principal.WindowsIdentity]::GetCurrent().Name):(F)") '*S-1-5-32-544:(F)' | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Unable to protect the gateway token file ACL.' }

Write-Output "Encrypted gateway token saved to $secretPath"
