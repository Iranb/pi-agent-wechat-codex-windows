$ErrorActionPreference = 'Stop'

$serviceName = 'PiAgentWeChat'
$serviceDir = 'F:\PiAgent\service'
$sourceFile = Join-Path $serviceDir 'PiAgentService.cs'
$exeFile = Join-Path $serviceDir 'PiAgentService.exe'
$secretPath = 'F:\PiAgent\data\secrets\local-codex-token.dpapi'
$tokenScript = 'F:\PiAgent\scripts\get-local-codex-token.ps1'
$csc = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'

$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = [Security.Principal.WindowsPrincipal]::new($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run this script as Administrator.'
}

foreach ($required in @($sourceFile, $secretPath, $tokenScript, $csc)) {
    if (-not (Test-Path -LiteralPath $required)) { throw "Missing file: $required" }
}

New-Item -ItemType Directory -Force -Path 'F:\PiAgent\logs' | Out-Null

# Seed an isolated Codex state directory for the LocalSystem account. Codex
# keeps refreshing this copy during service runs, while the desktop login stays
# separate. Official Codex headless guidance explicitly supports copying the
# authenticated auth.json cache to the headless environment.
$codexAuthSource = 'C:\Users\Administrator\.codex\auth.json'
$codexHome = 'F:\PiAgent\service\codex-home'
$codexAuthTarget = Join-Path $codexHome 'auth.json'
if (-not (Test-Path -LiteralPath $codexAuthSource)) { throw 'Codex auth.json was not found. Sign in to Codex first.' }
New-Item -ItemType Directory -Force -Path $codexHome | Out-Null
Copy-Item -LiteralPath $codexAuthSource -Destination $codexAuthTarget -Force
& icacls.exe $codexHome /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)(F)' '*S-1-5-32-544:(OI)(CI)(F)' | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Unable to set Codex service auth ACL.' }
& icacls.exe $codexHome /grant '*S-1-5-18:(F)' '*S-1-5-32-544:(F)' /T /C | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Unable to propagate Codex service auth ACL.' }

# pi-wechat-assistant 0.3.0 assumes the interactive user's home directory.
# Make it honor Pi's documented config directory so it also works as LocalSystem.
$wechatPackage = 'F:\PiAgent\data\npm\node_modules\pi-wechat-assistant\src'
$wechatAuth = Join-Path $wechatPackage 'auth.ts'
$wechatLogger = Join-Path $wechatPackage 'logger.ts'
if (Test-Path -LiteralPath $wechatAuth) {
    $content = [IO.File]::ReadAllText($wechatAuth, [Text.Encoding]::UTF8)
    if ($content -notmatch 'const AGENT_DIR = process\.env\.PI_CODING_AGENT_DIR') {
        $content = $content.Replace(
            "const STATE_DIR = path.join(os.homedir(), '.pi', 'agent', 'wechat-assistant')",
            "const AGENT_DIR = process.env.PI_CODING_AGENT_DIR ?? path.join(os.homedir(), '.pi', 'agent')`nconst STATE_DIR = path.join(AGENT_DIR, 'wechat-assistant')"
        )
        [IO.File]::WriteAllText($wechatAuth, $content, [Text.UTF8Encoding]::new($false))
    }
}
if (Test-Path -LiteralPath $wechatLogger) {
    $content = [IO.File]::ReadAllText($wechatLogger, [Text.Encoding]::UTF8)
    $content = $content.Replace(
        "?? path.join(os.homedir(), '.pi', 'agent', 'wechat-assistant', 'debug.log')",
        "?? path.join(process.env.PI_CODING_AGENT_DIR ?? path.join(os.homedir(), '.pi', 'agent'), 'wechat-assistant', 'debug.log')"
    )
    [IO.File]::WriteAllText($wechatLogger, $content, [Text.UTF8Encoding]::new($false))
}

# Read through the compatibility helper, then re-encrypt with machine-scoped
# DPAPI. The plaintext is never written to disk or printed.
$plainToken = (& 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -NoLogo -NoProfile -ExecutionPolicy Bypass -File $tokenScript | Out-String).Trim()
if ([string]::IsNullOrWhiteSpace($plainToken)) { throw 'Unable to decrypt the local gateway token.' }
Add-Type -AssemblyName System.Security
$plainBytes = [Text.Encoding]::UTF8.GetBytes($plainToken)
try {
    $cipherBytes = [Security.Cryptography.ProtectedData]::Protect(
        $plainBytes,
        $null,
        [Security.Cryptography.DataProtectionScope]::LocalMachine
    )
    [IO.File]::WriteAllText($secretPath, [Convert]::ToBase64String($cipherBytes), [Text.UTF8Encoding]::new($false))
}
finally {
    [Array]::Clear($plainBytes, 0, $plainBytes.Length)
    $plainToken = $null
}

& icacls.exe $secretPath /inheritance:r /grant:r '*S-1-5-18:(F)' '*S-1-5-32-544:(F)' | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Unable to set token ACL.' }

# The service environment does not inherit the Store-installed pwsh alias.
# Use the built-in Windows PowerShell path in the Pi provider command.
$modelsPath = 'F:\PiAgent\data\models.json'
$models = Get-Content -Raw -Encoding UTF8 -LiteralPath $modelsPath | ConvertFrom-Json
$models.providers.'local-codex'.apiKey = '!C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File F:/PiAgent/scripts/get-local-codex-token.ps1'
$modelsJson = $models | ConvertTo-Json -Depth 20
[IO.File]::WriteAllText($modelsPath, $modelsJson + [Environment]::NewLine, [Text.UTF8Encoding]::new($false))

$existing = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if ($existing -and $existing.Status -ne 'Stopped') {
    Stop-Service -Name $serviceName -Force
    $existing.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(20))
}

& $csc /nologo /target:exe /optimize+ /out:$exeFile /reference:System.ServiceProcess.dll $sourceFile
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $exeFile)) { throw 'Pi service host compilation failed.' }

$existing = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if ($existing) {
    & sc.exe delete $serviceName | Out-Null
    Start-Sleep -Milliseconds 700
}

& sc.exe create $serviceName binPath= ('"' + $exeFile + '"') start= delayed-auto obj= LocalSystem DisplayName= 'Pi Agent - WeChat' | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Windows service registration failed.' }
& sc.exe description $serviceName 'Pi Agent background service with WeChat bridge and Codex delegation.' | Out-Null
& sc.exe failure $serviceName reset= 86400 actions= restart/5000/restart/15000/restart/60000 | Out-Null
& sc.exe failureflag $serviceName 1 | Out-Null

Start-Service -Name $serviceName
(Get-Service -Name $serviceName).WaitForStatus('Running', [TimeSpan]::FromSeconds(20))
Write-Output 'PiAgentWeChat service installed and started.'
