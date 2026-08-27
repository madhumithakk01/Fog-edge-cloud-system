param(
    [string]$OutputFile = ".\evidence\docker-runtime-snapshot.json"
)

$ErrorActionPreference = "Stop"

$containers = docker ps --format "{{.Names}}"

$statsLines = docker stats --no-stream --format "{{.Name}}|{{.CPUPerc}}|{{.MemUsage}}|{{.NetIO}}|{{.BlockIO}}"
$stats = @()
foreach ($line in $statsLines) {
    $parts = $line -split "\|", 5
    $stats += [ordered]@{
        name = $parts[0]
        cpuPercent = $parts[1]
        memUsage = $parts[2]
        netIO = $parts[3]
        blockIO = $parts[4]
    }
}

$inspectData = @()
foreach ($c in $containers) {
    $running = docker inspect --format "{{.State.Running}}" $c
    $status = docker inspect --format "{{.State.Status}}" $c
    $restartCount = docker inspect --format "{{.RestartCount}}" $c
    $startedAt = docker inspect --format "{{.State.StartedAt}}" $c
    $inspectData += [ordered]@{
        name = $c
        running = [bool]::Parse($running)
        status = $status
        restartCount = [int]$restartCount
        startedAt = $startedAt
    }
}

$payload = [ordered]@{
    generatedAt = (Get-Date).ToString("o")
    containerCount = @($containers).Count
    stats = $stats
    states = $inspectData
}

$outDir = Split-Path -Parent $OutputFile
if ($outDir -and -not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir | Out-Null
}

($payload | ConvertTo-Json -Depth 20) | Out-File -FilePath $OutputFile -Encoding utf8
Write-Host "Docker runtime snapshot written to $OutputFile"
