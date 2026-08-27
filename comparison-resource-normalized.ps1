param(
    [string]$OutputFile = ".\\12_Resource_Comparison.json"
)

$ErrorActionPreference = "Stop"

function Parse-MiB {
    param([string]$MemUsage)
    # Input example: "11.69MiB / 7.708GiB" or "1.627GiB / 7.708GiB"
    $left = ($MemUsage -split "/")[0].Trim()
    if ($left -match "([0-9]*\.?[0-9]+)\s*MiB") {
        return [double]$matches[1]
    }
    if ($left -match "([0-9]*\.?[0-9]+)\s*GiB") {
        return [math]::Round(([double]$matches[1] * 1024), 2)
    }
    if ($left -match "([0-9]*\.?[0-9]+)\s*KiB") {
        return [math]::Round(([double]$matches[1] / 1024), 4)
    }
    return $null
}

function Parse-CPU {
    param([string]$Cpu)
    if ($Cpu -match "([0-9]*\.?[0-9]+)%") { return [double]$matches[1] }
    return $null
}

$edgeNames = @(
    "edgex-core-data",
    "edgex-core-metadata",
    "edgex-core-command",
    "edgex-app-rules-engine",
    "edgex-device-virtual",
    "edgex-postgres",
    "edgex-mqtt-broker"
)

$edgeTotalMem = 0.0
$edgeTotalCpu = 0.0
$edgeRows = @()
foreach ($n in $edgeNames) {
    $line = docker stats --no-stream --format "{{.Name}}|{{.CPUPerc}}|{{.MemUsage}}" $n
    $p = $line -split "\|", 3
    $cpu = Parse-CPU -Cpu $p[1]
    $mem = Parse-MiB -MemUsage $p[2]
    $edgeTotalCpu += $cpu
    $edgeTotalMem += $mem
    $edgeRows += @{ name = $n; cpuPercent = $cpu; memMiB = $mem }
}

$monoLine = docker stats --no-stream --format "{{.Name}}|{{.CPUPerc}}|{{.MemUsage}}" mytb-monolith
$m = $monoLine -split "\|", 3
$monoCpu = Parse-CPU -Cpu $m[1]
$monoMem = Parse-MiB -MemUsage $m[2]

$payload = [ordered]@{
    generatedAt = (Get-Date).ToString("o")
    edgexAggregate = @{
        serviceCount = $edgeNames.Count
        cpuPercentSum = [math]::Round($edgeTotalCpu, 2)
        memMiBSum = [math]::Round($edgeTotalMem, 2)
        services = $edgeRows
    }
    monolithic = @{
        name = "mytb-monolith"
        cpuPercent = [math]::Round($monoCpu, 2)
        memMiB = [math]::Round($monoMem, 2)
    }
}

($payload | ConvertTo-Json -Depth 20) | Out-File -FilePath $OutputFile -Encoding utf8
Write-Host "Resource comparison written to $OutputFile"
