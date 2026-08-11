$ErrorActionPreference = 'Stop'
$serviceName = 'PiAgentWeChat'
$service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
if (-not $service) {
    Write-Output 'PiAgentWeChat is not installed.'
    return
}

if ($service.Status -ne 'Stopped') {
    Stop-Service -Name $serviceName -Force
    $service.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(20))
}

& sc.exe delete $serviceName | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Unable to unregister PiAgentWeChat.' }
Write-Output 'PiAgentWeChat was removed. Pi settings, credentials, sessions, and logs were preserved.'
