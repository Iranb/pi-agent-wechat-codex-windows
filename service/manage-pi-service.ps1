param(
    [ValidateSet('status', 'start', 'stop', 'restart', 'logs', 'test-codex', 'test-pi-codex')]
    [string]$Action = 'status'
)

$ErrorActionPreference = 'Stop'
$serviceName = 'PiAgentWeChat'
$logsDir = 'F:\PiAgent\logs'

switch ($Action) {
    'start' { Start-Service -Name $serviceName }
    'stop' { Stop-Service -Name $serviceName -Force }
    'restart' { Restart-Service -Name $serviceName -Force }
    'logs' {
        Get-Content -LiteralPath (Join-Path $logsDir 'service.log') -Tail 40 -ErrorAction SilentlyContinue
        Get-Content -LiteralPath (Join-Path $logsDir 'pi.stderr.log') -Tail 80 -ErrorAction SilentlyContinue
        return
    }
    'test-codex' {
        $testStatePath = Join-Path $logsDir 'codex-selftest-state.json'
        $startedAt = Get-Date
        & sc.exe control $serviceName 200 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'The service rejected the Codex self-test command.' }
        $deadline = (Get-Date).AddSeconds(130)
        do {
            Start-Sleep -Seconds 1
            $testState = if (Test-Path -LiteralPath $testStatePath) {
                Get-Content -Raw -Encoding UTF8 -LiteralPath $testStatePath | ConvertFrom-Json
            } else { $null }
            $updated = if ($testState) { [DateTimeOffset]::Parse($testState.updatedAt).LocalDateTime } else { [DateTime]::MinValue }
        } while ((Get-Date) -lt $deadline -and (!$testState -or $updated -lt $startedAt -or $testState.state -eq 'running'))
        if (-not $testState -or $updated -lt $startedAt) { throw 'Codex self-test did not produce a result.' }
        $testState
        return
    }
    'test-pi-codex' {
        $testStatePath = Join-Path $logsDir 'pi-codex-selftest-state.json'
        $startedAt = Get-Date
        & sc.exe control $serviceName 201 | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'The service rejected the Pi-to-Codex self-test command.' }
        $deadline = (Get-Date).AddSeconds(190)
        do {
            Start-Sleep -Seconds 1
            $testState = if (Test-Path -LiteralPath $testStatePath) {
                Get-Content -Raw -Encoding UTF8 -LiteralPath $testStatePath | ConvertFrom-Json
            } else { $null }
            $updated = if ($testState) { [DateTimeOffset]::Parse($testState.updatedAt).LocalDateTime } else { [DateTime]::MinValue }
        } while ((Get-Date) -lt $deadline -and (!$testState -or $updated -lt $startedAt -or $testState.state -eq 'running'))
        if (-not $testState -or $updated -lt $startedAt) { throw 'Pi-to-Codex self-test did not produce a result.' }
        $testState
        return
    }
}

$service = Get-CimInstance Win32_Service -Filter "Name='$serviceName'"
$statePath = Join-Path $logsDir 'service-state.json'
$state = if (Test-Path -LiteralPath $statePath) { Get-Content -Raw -Encoding UTF8 -LiteralPath $statePath | ConvertFrom-Json } else { $null }
[pscustomobject]@{
    Service = $service.Name
    WindowsState = $service.State
    StartMode = $service.StartMode
    PiPid = $state.pid
    PiState = $state.state
    UpdatedAt = $state.updatedAt
    Error = $state.error
}
