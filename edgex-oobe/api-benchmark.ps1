param(
    [int]$Iterations = 10,
    [string]$OutputFile = ".\evidence\api-benchmark.json"
)

$ErrorActionPreference = "Stop"

function Measure-Endpoint {
    param(
        [string]$Name,
        [string]$Url,
        [int]$Count
    )

    # Warm-up request to avoid cold-start distortion in steady-state stats
    $null = Invoke-RestMethod -Uri $Url -TimeoutSec 5

    $durations = @()
    for ($i = 0; $i -lt $Count; $i++) {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $null = Invoke-RestMethod -Uri $Url -TimeoutSec 5
        $sw.Stop()
        $durations += [math]::Round($sw.Elapsed.TotalMilliseconds, 2)
    }

    $avg = [math]::Round((($durations | Measure-Object -Average).Average), 2)
    $min = [math]::Round((($durations | Measure-Object -Minimum).Minimum), 2)
    $max = [math]::Round((($durations | Measure-Object -Maximum).Maximum), 2)

    $sorted = @($durations | Sort-Object)
    $trimmed = if ($sorted.Count -gt 2) { $sorted[1..($sorted.Count-2)] } else { $sorted }
    $trimmedAvg = [math]::Round((($trimmed | Measure-Object -Average).Average), 2)

    return [ordered]@{
        name = $Name
        url = $Url
        iterations = $Count
        avgMs = $avg
        steadyStateAvgMs = $trimmedAvg
        minMs = $min
        maxMs = $max
        samplesMs = $durations
    }
}

$targets = @(
    @{ name = "core-data-ping"; url = "http://localhost:59880/api/v3/ping" },
    @{ name = "core-metadata-ping"; url = "http://localhost:59881/api/v3/ping" },
    @{ name = "core-command-ping"; url = "http://localhost:59882/api/v3/ping" },
    @{ name = "event-all-limit5"; url = "http://localhost:59880/api/v3/event/all?limit=5" }
)

$results = @()
foreach ($t in $targets) {
    $results += Measure-Endpoint -Name $t.name -Url $t.url -Count $Iterations
}

$summary = [ordered]@{
    generatedAt = (Get-Date).ToString("o")
    iterations = $Iterations
    endpoints = $results
}

$outDir = Split-Path -Parent $OutputFile
if ($outDir -and -not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir | Out-Null
}

($summary | ConvertTo-Json -Depth 20) | Out-File -FilePath $OutputFile -Encoding utf8
Write-Host "API benchmark written to $OutputFile"
