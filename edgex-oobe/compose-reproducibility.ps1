param(
    [int]$TimeoutSeconds = 300,
    [string]$OutputFile = ".\evidence\compose-reproducibility.json"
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

$urls = @(
    @{ name = "core-data"; url = "http://localhost:59880/api/v3/ping" },
    @{ name = "core-metadata"; url = "http://localhost:59881/api/v3/ping" },
    @{ name = "core-command"; url = "http://localhost:59882/api/v3/ping" }
)

Write-Host "Bringing stack down..."
docker compose down | Out-Null

Write-Host "Bringing stack up..."
$t0 = Get-Date
docker compose up -d | Out-Null

$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
$readyAt = @{}
foreach ($u in $urls) { $readyAt[$u.name] = $null }

while ((Get-Date) -lt $deadline) {
    foreach ($u in $urls) {
        if (-not $readyAt[$u.name]) {
            if (Test-Healthy -Url $u.url) {
                $readyAt[$u.name] = Get-Date
            }
        }
    }

    $allReady = $true
    foreach ($u in $urls) {
        if (-not $readyAt[$u.name]) { $allReady = $false; break }
    }
    if ($allReady) { break }
    Start-Sleep -Seconds 2
}

$results = @()
foreach ($u in $urls) {
    $t = $readyAt[$u.name]
    $sec = if ($t) { [math]::Round((New-TimeSpan -Start $t0 -End $t).TotalSeconds, 2) } else { $null }
    $results += [ordered]@{
        service = $u.name
        ready = [bool]$t
        readinessSeconds = $sec
    }
}

$allReadyFinal = ($results | Where-Object { -not $_.ready }).Count -eq 0
$overall = if ($allReadyFinal) {
    [math]::Round((($results.readinessSeconds | Measure-Object -Maximum).Maximum), 2)
} else { $null }

$payload = [ordered]@{
    generatedAt = (Get-Date).ToString("o")
    timeoutSeconds = $TimeoutSeconds
    allCoreReady = $allReadyFinal
    overallReadinessSeconds = $overall
    perService = $results
}

$outDir = Split-Path -Parent $OutputFile
if ($outDir -and -not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir | Out-Null
}

($payload | ConvertTo-Json -Depth 20) | Out-File -FilePath $OutputFile -Encoding utf8
Write-Host "Reproducibility result written to $OutputFile"
