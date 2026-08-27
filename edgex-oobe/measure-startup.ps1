param(
    [string]$OutputFile = ".\evidence\startup-metrics.json"
)

$ErrorActionPreference = "Stop"

function Test-PingEndpoint {
    param([string]$Url)
    try {
        $null = Invoke-RestMethod -Uri $Url -TimeoutSec 3
        return $true
    } catch {
        return $false
    }
}

Write-Host "Starting EdgeX stack..."
$t0 = Get-Date
docker compose up -d | Out-Null

Write-Host "Waiting for core services to become healthy..."
$deadline = (Get-Date).AddMinutes(10)
$coreDataReady = $false
$coreMetadataReady = $false
$coreCommandReady = $false

while ((Get-Date) -lt $deadline) {
    if (-not $coreDataReady) { $coreDataReady = Test-PingEndpoint -Url "http://localhost:59880/api/v3/ping" }
    if (-not $coreMetadataReady) { $coreMetadataReady = Test-PingEndpoint -Url "http://localhost:59881/api/v3/ping" }
    if (-not $coreCommandReady) { $coreCommandReady = Test-PingEndpoint -Url "http://localhost:59882/api/v3/ping" }
    if ($coreDataReady -and $coreMetadataReady -and $coreCommandReady) { break }
    Start-Sleep -Seconds 2
}

$t1 = Get-Date
$allReady = $coreDataReady -and $coreMetadataReady -and $coreCommandReady
$readySeconds = [math]::Round((New-TimeSpan -Start $t0 -End $t1).TotalSeconds, 2)

$containers = docker ps --format "{{.Names}}" | Measure-Object | Select-Object -ExpandProperty Count

$result = [ordered]@{
    startedAt = $t0.ToString("o")
    checkedAt = $t1.ToString("o")
    allCoreReady = $allReady
    coreDataReady = $coreDataReady
    coreMetadataReady = $coreMetadataReady
    coreCommandReady = $coreCommandReady
    readinessSeconds = $readySeconds
    runningContainerCount = $containers
}

$outDir = Split-Path -Parent $OutputFile
if ($outDir -and -not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir | Out-Null
}

($result | ConvertTo-Json -Depth 10) | Out-File -FilePath $OutputFile -Encoding utf8
Write-Host "Startup metrics written to $OutputFile"
