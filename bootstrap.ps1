param(
    [string]$InstallRoot = 'F:\PiAgent',
    [string]$GatewayBaseUrl = 'http://localhost:63345/v1',
    [string]$DefaultModel = 'gpt-5.6-luna',
    [string]$HttpProxy = 'http://127.0.0.1:18082',
    [string]$SocksProxy = 'socks5://127.0.0.1:18080',
    [Security.SecureString]$GatewayToken
)

$ErrorActionPreference = 'Stop'
$repoRoot = $PSScriptRoot
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run bootstrap.ps1 from an elevated PowerShell window.'
}

$resolvedRoot = [IO.Path]::GetFullPath($InstallRoot).TrimEnd('\')
if ([string]::IsNullOrWhiteSpace($resolvedRoot) -or $resolvedRoot.Length -lt 4) {
    throw 'InstallRoot must be a specific absolute directory.'
}

$nodeExe = (Get-Command node.exe -ErrorAction Stop).Source
$npmExe = (Get-Command npm.cmd -ErrorAction Stop).Source
$gitExe = (Get-Command git.exe -ErrorAction Stop).Source
$null = $gitExe

$npmRoot = (& $npmExe root -g).Trim()
$piCli = Join-Path $npmRoot '@earendil-works\pi-coding-agent\dist\cli.js'
if (-not (Test-Path -LiteralPath $piCli)) {
    Write-Host 'Installing Pi coding agent globally...'
    & $npmExe install -g '@earendil-works/pi-coding-agent'
    if ($LASTEXITCODE -ne 0) { throw 'Unable to install Pi coding agent.' }
}
if (-not (Test-Path -LiteralPath $piCli)) { throw "Pi CLI not found: $piCli" }

$codexCandidates = @(
    Get-ChildItem -Path (Join-Path $env:USERPROFILE '.codex\packages\standalone\releases\*\bin\codex.exe') -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-Object -ExpandProperty FullName
)
if ($codexCandidates.Count -eq 0) {
    $codexCommand = Get-Command codex.exe -ErrorAction Stop
    $codexCandidates = @($codexCommand.Source)
}
$codexExe = $codexCandidates[0]
$codexAuth = Join-Path $env:USERPROFILE '.codex\auth.json'
if (-not (Test-Path -LiteralPath $codexAuth)) { throw 'Codex auth.json not found. Sign in with Codex before installing.' }

foreach ($dir in @('data', 'logs', 'scripts', 'service', 'tray', 'workspace')) {
    New-Item -ItemType Directory -Force -Path (Join-Path $resolvedRoot $dir) | Out-Null
}

foreach ($sourceDir in @('scripts', 'service', 'tray', 'workspace')) {
    $source = Join-Path $repoRoot $sourceDir
    $destination = Join-Path $resolvedRoot $sourceDir
    Get-ChildItem -LiteralPath $source -Force | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination $destination -Recurse -Force
    }
}

# Render the working copy for this machine. Repository sources remain portable templates.
$ownerProfile = $env:USERPROFILE.TrimEnd('\')
$renderFiles = Get-ChildItem -LiteralPath $resolvedRoot -Recurse -File -Include '*.ps1','*.cs','*.md','*.json','*.ts'
foreach ($file in $renderFiles) {
    $content = [IO.File]::ReadAllText($file.FullName, [Text.Encoding]::UTF8)
    $content = $content.Replace('F:\PiAgent', $resolvedRoot)
    $content = $content.Replace('C:\Program Files\nodejs\node.exe', $nodeExe)
    $content = $content.Replace('C:\Users\Administrator\AppData\Roaming\npm\node_modules\@earendil-works\pi-coding-agent\dist\cli.js', $piCli)
    $content = $content.Replace('C:\Users\Administrator\.codex\packages\standalone\releases\0.147.0-x86_64-pc-windows-msvc\bin\codex.exe', $codexExe)
    $content = $content.Replace('C:\Users\Administrator', $ownerProfile)
    $content = $content.Replace('http://localhost:63345/v1', $GatewayBaseUrl.TrimEnd('/'))
    $content = $content.Replace('gpt-5.6-luna', $DefaultModel)
    $content = $content.Replace('http://127.0.0.1:18082', $HttpProxy)
    $content = $content.Replace('socks5://127.0.0.1:18080', $SocksProxy)
    [IO.File]::WriteAllText($file.FullName, $content, [Text.UTF8Encoding]::new($false))
}

$setToken = Join-Path $resolvedRoot 'scripts\set-local-codex-token.ps1'
if ($GatewayToken) { & $setToken -Token $GatewayToken } else { & $setToken }

$env:PI_CODING_AGENT_DIR = Join-Path $resolvedRoot 'data'
Write-Host 'Installing the Pi WeChat package...'
& $nodeExe $piCli install 'npm:pi-wechat-assistant'
if ($LASTEXITCODE -ne 0) { throw 'Unable to install pi-wechat-assistant.' }

Write-Host 'Synchronizing the local model catalog...'
& (Join-Path $resolvedRoot 'scripts\sync-local-codex-models.ps1') -Quiet | Out-Null

Write-Host 'Installing the Windows service...'
& (Join-Path $resolvedRoot 'service\install-pi-service.ps1')

$csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$traySource = Join-Path $resolvedRoot 'tray\PiAgentTray.cs'
$trayExe = Join-Path $resolvedRoot 'tray\PiAgentTray.exe'
& $csc /nologo /target:winexe /optimize+ /out:$trayExe /reference:System.Windows.Forms.dll /reference:System.Drawing.dll /reference:System.ServiceProcess.dll /reference:System.Core.dll $traySource
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $trayExe)) { throw 'Pi tray compilation failed.' }

$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
New-ItemProperty -LiteralPath $runKey -Name PiAgentTray -Value ('"' + $trayExe + '"') -PropertyType String -Force | Out-Null
Get-Process -Name PiAgentTray -ErrorAction SilentlyContinue | Stop-Process -Force
Start-Process -FilePath $trayExe -WindowStyle Hidden

Write-Host ''
Write-Host 'Installation complete.' -ForegroundColor Green
Write-Host "Root: $resolvedRoot"
Write-Host 'Next: open Pi and run /wechat login, /wechat start, and /wechat autostart.'
