param(
    [string]$TargetContainer = "edgex-core-data",
    [string]$HealthUrl = "http://localhost:59880/api/v3/ping",
    [int]$TimeoutSeconds = 120,
    [string]$OutputFile = ".\evidence\fault-recovery.json"
)

$ErrorActionPreference = "Stop"

function Test-Healthy {
    param([string]$Url)
    try {
        $null = Invoke-RestMethod -Uri $Url -TimeoutSec 3
        return $true
    } catch {
        return $false
    }
}

$start = Get-Date

# Ensure service is initially healthy before injection
$preHealthy = Test-Healthy -Url $HealthUrl

Write-Host "Injecting fault: restarting $TargetContainer ..."
docker restart $TargetContainer | Out-Null

$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
$recovered = $false
$recoveryAt = $null

while ((Get-Date) -lt $deadline) {
    if (Test-Healthy -Url $HealthUrl) {
        $recovered = $true
        $recoveryAt = Get-Date
        break
    }
    Start-Sleep -Seconds 2
}

$end = if ($recoveryAt) { $recoveryAt } else { Get-Date }
$recoverySeconds = [math]::Round((New-TimeSpan -Start $start -End $end).TotalSeconds, 2)

$result = [ordered]@{
    generatedAt = (Get-Date).ToString("o")
    targetContainer = $TargetContainer
    healthUrl = $HealthUrl
    preHealthy = $preHealthy
    recovered = $recovered
    recoverySeconds = $recoverySeconds
    timeoutSeconds = $TimeoutSeconds
}

$outDir = Split-Path -Parent $OutputFile
if ($outDir -and -not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir | Out-Null
}

($result | ConvertTo-Json -Depth 10) | Out-File -FilePath $OutputFile -Encoding utf8
Write-Host "Fault recovery result written to $OutputFile"
