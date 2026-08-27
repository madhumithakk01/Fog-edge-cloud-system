param(
    [string]$BaseDir = ".\evidence",
    [string]$DeviceName = "Random-Integer-Device"
)

$ErrorActionPreference = "Stop"

function Save-Json {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [Parameter(Mandatory=$true)]$Data
    )
    $json = $Data | ConvertTo-Json -Depth 20
    $json | Out-File -FilePath $Path -Encoding utf8
}

if (-not (Test-Path $BaseDir)) {
    New-Item -ItemType Directory -Path $BaseDir | Out-Null
}

$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$runDir = Join-Path $BaseDir $stamp
New-Item -ItemType Directory -Path $runDir | Out-Null

Write-Host "Validation run folder: $runDir"

# 1) Container snapshot
docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}" | Out-File -FilePath (Join-Path $runDir "docker-ps.txt") -Encoding utf8

# 2) Core health checks
$pingData = [ordered]@{}
$pingData["core-data"] = Invoke-RestMethod -Uri "http://localhost:59880/api/v3/ping"
$pingData["core-metadata"] = Invoke-RestMethod -Uri "http://localhost:59881/api/v3/ping"
$pingData["core-command"] = Invoke-RestMethod -Uri "http://localhost:59882/api/v3/ping"
Save-Json -Path (Join-Path $runDir "ping.json") -Data $pingData

# 3) Device list and selection
$devices = Invoke-RestMethod -Uri "http://localhost:59881/api/v3/device/all"
Save-Json -Path (Join-Path $runDir "devices.json") -Data $devices

# 4) Telemetry for selected device (with fallback device selection)
$candidateNames = @(
    $DeviceName,
    "Random-Boolean-Device",
    "Random-UnsignedInteger-Device",
    "Random-Float-Device"
)

$selectedTelemetryDevice = $null
$events = $null

foreach ($candidate in $candidateNames) {
    for ($i = 0; $i -lt 3; $i++) {
        $events = Invoke-RestMethod -Uri "http://localhost:59880/api/v3/event/device/name/$candidate?limit=10"
        if ($events.totalCount -gt 0) {
            $selectedTelemetryDevice = $candidate
            break
        }
        Start-Sleep -Seconds 3
    }
    if ($selectedTelemetryDevice) { break }
}

if (-not $selectedTelemetryDevice) {
    $selectedTelemetryDevice = $DeviceName
}

if (($events.totalCount -eq 0) -or (-not $events.events)) {
    $events = Invoke-RestMethod -Uri "http://localhost:59880/api/v3/event/all?limit=10"
    Save-Json -Path (Join-Path $runDir "events-global.json") -Data $events
    @{ selectedTelemetryDevice = $selectedTelemetryDevice; mode = "global-fallback" } | ConvertTo-Json | Out-File -FilePath (Join-Path $runDir "telemetry-device.json") -Encoding utf8
} else {
    Save-Json -Path (Join-Path $runDir "events-$selectedTelemetryDevice.json") -Data $events
    @{ selectedTelemetryDevice = $selectedTelemetryDevice; mode = "device-specific" } | ConvertTo-Json | Out-File -FilePath (Join-Path $runDir "telemetry-device.json") -Encoding utf8
}

# 5) Command map + read + write
$commands = Invoke-RestMethod -Uri "http://localhost:59882/api/v3/device/name/$DeviceName"
Save-Json -Path (Join-Path $runDir "commands-$DeviceName.json") -Data $commands

$readResp = Invoke-RestMethod -Uri "http://localhost:59882/api/v3/device/name/$DeviceName/Int32"
Save-Json -Path (Join-Path $runDir "read-int32-$DeviceName.json") -Data $readResp

$writeBody = '{"Int32":"12345","EnableRandomization_Int32":"false"}'
$writeResp = Invoke-RestMethod -Uri "http://localhost:59882/api/v3/device/name/$DeviceName/WriteInt32Value" -Method Put -ContentType "application/json" -Body $writeBody
Save-Json -Path (Join-Path $runDir "write-int32-$DeviceName.json") -Data $writeResp

# 6) App pipeline logs
docker logs edgex-app-rules-engine --tail 200 | Out-File -FilePath (Join-Path $runDir "app-rules-engine.log") -Encoding utf8

Write-Host "Validation complete."
Write-Host "Evidence generated in: $runDir"
