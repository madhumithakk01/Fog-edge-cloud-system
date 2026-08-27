param(
    [string]$ContainerName = "mytb-monolith",
    [string]$HealthUrl = "http://localhost:9090/login",
    [int]$TimeoutSeconds = 600,
    [string]$OutputFile = ".\\monolithic-metrics.json"
)

$ErrorActionPreference = "Stop"

function Test-Endpoint {
    param([string]$Url)
    try {
        $resp = Invoke-WebRequest -Uri $Url -TimeoutSec 5
        return ($resp.StatusCode -ge 200 -and $resp.StatusCode -lt 500)
    } catch {
        return $false
    }
}

function Measure-Latency {
    param([string]$Url, [int]$Count = 8)
    $samples = @()
    for ($i = 0; $i -lt $Count; $i++) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $null = Invoke-WebRequest -Uri $Url -TimeoutSec 5
        $sw.Stop()
        $samples += [math]::Round($sw.Elapsed.TotalMilliseconds, 2)
    }
    $avg = [math]::Round((($samples | Measure-Object -Average).Average), 2)
    $min = [math]::Round((($samples | Measure-Object -Minimum).Minimum), 2)
    $max = [math]::Round((($samples | Measure-Object -Maximum).Maximum), 2)
    return [ordered]@{ avgMs = $avg; minMs = $min; maxMs = $max; samplesMs = $samples }
}

$start = Get-Date
$deadline = $start.AddSeconds($TimeoutSeconds)
$ready = $false
$readyAt = $null

while ((Get-Date) -lt $deadline) {
    if (Test-Endpoint -Url $HealthUrl) {
        $ready = $true
        $readyAt = Get-Date
        break
    }
    Start-Sleep -Seconds 5
}

$readySeconds = if ($readyAt) { [math]::Round((New-TimeSpan -Start $start -End $readyAt).TotalSeconds, 2) } else { $null }

$latency = $null
if ($ready) {
    $latency = Measure-Latency -Url $HealthUrl -Count 6
}

$inspectRunning = docker inspect --format "{{.State.Running}}" $ContainerName
$inspectStatus = docker inspect --format "{{.State.Status}}" $ContainerName
$inspectRestart = docker inspect --format "{{.RestartCount}}" $ContainerName
$statsLine = docker stats --no-stream --format "{{.Name}}|{{.CPUPerc}}|{{.MemUsage}}" $ContainerName
$parts = $statsLine -split "\|", 3

$payload = [ordered]@{
    generatedAt = (Get-Date).ToString("o")
    containerName = $ContainerName
    endpoint = $HealthUrl
    ready = $ready
    readinessSeconds = $readySeconds
    latency = $latency
    state = @{
        running = [bool]::Parse($inspectRunning)
        status = $inspectStatus
        restartCount = [int]$inspectRestart
    }
    runtime = @{
        cpuPercent = $parts[1]
        memUsage = $parts[2]
    }
}

($payload | ConvertTo-Json -Depth 20) | Out-File -FilePath $OutputFile -Encoding utf8
Write-Host "Monolithic benchmark written to $OutputFile"
