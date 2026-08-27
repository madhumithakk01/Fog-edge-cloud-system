param(
    [string]$DeviceName = "Random-Integer-Device",
    [string]$OutputFile = ".\evidence\volume-persistence.json"
)

$ErrorActionPreference = "Stop"

function Wait-CoreReady {
    param([int]$TimeoutSeconds = 180)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        try {
            $d = Invoke-RestMethod -Uri "http://localhost:59880/api/v3/ping" -TimeoutSec 3
            $m = Invoke-RestMethod -Uri "http://localhost:59881/api/v3/ping" -TimeoutSec 3
            $c = Invoke-RestMethod -Uri "http://localhost:59882/api/v3/ping" -TimeoutSec 3
            if ($d.apiVersion -and $m.apiVersion -and $c.apiVersion) { return $true }
        } catch {}
        Start-Sleep -Seconds 2
    }
    return $false
}

function Write-Int32 {
    param([int]$Value)
    $body = "{`"Int32`":`"$Value`",`"EnableRandomization_Int32`":`"false`"}"
    return Invoke-RestMethod -Uri "http://localhost:59882/api/v3/device/name/$DeviceName/WriteInt32Value" -Method Put -ContentType "application/json" -Body $body
}

function Read-Int32 {
    $resp = Invoke-RestMethod -Uri "http://localhost:59882/api/v3/device/name/$DeviceName/Int32"
    return [int]$resp.event.readings[0].value
}

function Wait-DeviceAvailable {
    param([int]$TimeoutSeconds = 120)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        try {
            $null = Invoke-RestMethod -Uri "http://localhost:59881/api/v3/device/name/$DeviceName" -TimeoutSec 3
            return $true
        } catch {}
        Start-Sleep -Seconds 2
    }
    return $false
}

$marker = 700000 + (Get-Random -Minimum 1000 -Maximum 9999)

if (-not (Wait-CoreReady)) {
    throw "Core services are not ready before persistence test."
}

# Write marker before recreation
$writeBefore = Write-Int32 -Value $marker
Start-Sleep -Milliseconds 300
$readBefore = Read-Int32

# Recreate containers while preserving volumes
docker compose down | Out-Null
docker compose up -d | Out-Null

if (-not (Wait-CoreReady)) {
    throw "Core services did not recover after compose recreation."
}

if (-not (Wait-DeviceAvailable)) {
    throw "Device $DeviceName not available after compose recreation."
}

Start-Sleep -Milliseconds 500
$readAfter = Read-Int32

$persisted = ($readAfter -eq $marker)

$result = [ordered]@{
    generatedAt = (Get-Date).ToString("o")
    deviceName = $DeviceName
    markerValue = $marker
    writeBeforeStatus = $writeBefore.statusCode
    readBeforeValue = $readBefore
    readAfterValue = $readAfter
    persistedAcrossRecreate = $persisted
    notes = "Compose down/up executed without explicit volume removal."
}

$outDir = Split-Path -Parent $OutputFile
if ($outDir -and -not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir | Out-Null
}

($result | ConvertTo-Json -Depth 10) | Out-File -FilePath $OutputFile -Encoding utf8
Write-Host "Volume persistence result written to $OutputFile"
