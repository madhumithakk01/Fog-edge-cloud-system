param(
    [string]$TargetContainer = "edgex-core-keeper",
    [int]$TimeoutSeconds = 120,
    [string]$OutputFile = ".\evidence\dependency-impact.json"
)

$ErrorActionPreference = "Stop"

$services = @(
    @{ name = "core-data"; url = "http://localhost:59880/api/v3/ping" },
    @{ name = "core-metadata"; url = "http://localhost:59881/api/v3/ping" },
    @{ name = "core-command"; url = "http://localhost:59882/api/v3/ping" }
)

function Test-Healthy {
    param([string]$Url)
    try {
        $null = Invoke-RestMethod -Uri $Url -TimeoutSec 3
        return $true
    } catch {
        return $false
    }
}

# Pre-check baseline
$baseline = @{}
foreach ($s in $services) {
    $baseline[$s.name] = Test-Healthy -Url $s.url
}

$start = Get-Date
Write-Host "Injecting dependency fault: restarting $TargetContainer ..."
docker restart $TargetContainer | Out-Null

$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
$recoveredAt = @{}
foreach ($s in $services) { $recoveredAt[$s.name] = $null }

while ((Get-Date) -lt $deadline) {
    foreach ($s in $services) {
        if (-not $recoveredAt[$s.name]) {
            if (Test-Healthy -Url $s.url) {
                $recoveredAt[$s.name] = Get-Date
            }
        }
    }

    $allDone = $true
    foreach ($s in $services) {
        if (-not $recoveredAt[$s.name]) { $allDone = $false; break }
    }
    if ($allDone) { break }
    Start-Sleep -Seconds 2
}

$results = @()
foreach ($s in $services) {
    $t = $recoveredAt[$s.name]
    $sec = if ($t) { [math]::Round((New-TimeSpan -Start $start -End $t).TotalSeconds, 2) } else { $null }
    $results += [ordered]@{
        service = $s.name
        recovered = [bool]$t
        recoverySeconds = $sec
    }
}

$payload = [ordered]@{
    generatedAt = (Get-Date).ToString("o")
    targetContainer = $TargetContainer
    timeoutSeconds = $TimeoutSeconds
    baselineHealthy = $baseline
    results = $results
}

$outDir = Split-Path -Parent $OutputFile
if ($outDir -and -not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir | Out-Null
}

($payload | ConvertTo-Json -Depth 20) | Out-File -FilePath $OutputFile -Encoding utf8
Write-Host "Dependency impact result written to $OutputFile"
