param(
    [string]$BrokerContainer = "edgex-mqtt-broker",
    [string]$AppContainer = "edgex-app-rules-engine",
    [string]$AppHealthUrl = "http://localhost:59701/api/v3/ping",
    [int]$TimeoutSeconds = 120,
    [string]$OutputFile = ".\evidence\messagebus-impact.json"
)

$ErrorActionPreference = "Stop"

function Get-AppLogs {
    param(
        [int]$Tail = 300,
        [string]$Since = $null
    )
    if ($Since) {
        return (docker logs $AppContainer --since $Since --tail $Tail 2>&1)
    }
    return (docker logs $AppContainer --tail $Tail 2>&1)
}

function Test-AppHealthy {
    param([string]$Url)
    try {
        $null = Invoke-RestMethod -Uri $Url -TimeoutSec 3
        return $true
    } catch {
        return $false
    }
}

$start = Get-Date
$sinceToken = $start.ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")

Write-Host "Injecting message bus fault: restarting $BrokerContainer ..."
docker restart $BrokerContainer | Out-Null

$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
$reconnected = $false
$reconnectedAt = $null
$lastObservedLine = ""
$healthRecovered = $false

while ((Get-Date) -lt $deadline) {
    $lines = Get-AppLogs -Tail 200 -Since $sinceToken
    # Evidence of active broker connectivity/pipeline readiness after disruption
    $match = $lines | Where-Object {
        ($_ -match "Connected to mqtt Message Bus") -or
        ($_ -match "Waiting for messages from the MessageBus") -or
        ($_ -match "Subscribing to topic: edgex/events/#")
    } | Select-Object -Last 1

    if ($match) {
        $reconnected = $true
        $reconnectedAt = Get-Date
        $lastObservedLine = $match
        break
    }
    if (Test-AppHealthy -Url $AppHealthUrl) {
        $reconnected = $true
        $healthRecovered = $true
        $reconnectedAt = Get-Date
        $lastObservedLine = "Recovered via app health endpoint: $AppHealthUrl"
        break
    }
    Start-Sleep -Seconds 2
}

$elapsed = if ($reconnectedAt) {
    [math]::Round((New-TimeSpan -Start $start -End $reconnectedAt).TotalSeconds, 2)
} else {
    [math]::Round((New-TimeSpan -Start $start -End (Get-Date)).TotalSeconds, 2)
}

$result = [ordered]@{
    generatedAt = (Get-Date).ToString("o")
    brokerContainer = $BrokerContainer
    appContainer = $AppContainer
    appHealthUrl = $AppHealthUrl
    timeoutSeconds = $TimeoutSeconds
    recovered = $reconnected
    recoveredByHealthPing = $healthRecovered
    recoverySeconds = $elapsed
    observedLogLine = $lastObservedLine
}

$outDir = Split-Path -Parent $OutputFile
if ($outDir -and -not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir | Out-Null
}

($result | ConvertTo-Json -Depth 10) | Out-File -FilePath $OutputFile -Encoding utf8
Write-Host "Message bus impact result written to $OutputFile"
