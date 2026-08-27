param(
    [int]$Cycles = 3,
    [string]$OutputFile = ".\\11_Repeatability_Comparison.json"
)

$ErrorActionPreference = "Stop"

function Test-EdgexReady {
    try {
        $d = Invoke-RestMethod -Uri "http://localhost:59880/api/v3/ping" -TimeoutSec 3
        $m = Invoke-RestMethod -Uri "http://localhost:59881/api/v3/ping" -TimeoutSec 3
        $c = Invoke-RestMethod -Uri "http://localhost:59882/api/v3/ping" -TimeoutSec 3
        return ($d.apiVersion -and $m.apiVersion -and $c.apiVersion)
    } catch { return $false }
}

function Test-MonolithReady {
    try {
        $r = Invoke-WebRequest -Uri "http://localhost:9090/login" -TimeoutSec 5
        return ($r.StatusCode -ge 200 -and $r.StatusCode -lt 500)
    } catch { return $false }
}

function Wait-Ready {
    param(
        [scriptblock]$Probe,
        [int]$TimeoutSeconds = 300,
        [int]$SleepSeconds = 2
    )
    $t0 = Get-Date
    $deadline = $t0.AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        if (& $Probe) {
            return [math]::Round((New-TimeSpan -Start $t0 -End (Get-Date)).TotalSeconds, 2)
        }
        Start-Sleep -Seconds $SleepSeconds
    }
    return $null
}

$edgexTimes = @()
$monoTimes = @()

for ($i = 1; $i -le $Cycles; $i++) {
    # EdgeX cycle
    docker restart edgex-core-data edgex-core-metadata edgex-core-command | Out-Null
    $edgexReady = Wait-Ready -Probe ${function:Test-EdgexReady} -TimeoutSeconds 180 -SleepSeconds 2
    $edgexTimes += $edgexReady

    # Monolithic cycle
    docker restart mytb-monolith | Out-Null
    $monoReady = Wait-Ready -Probe ${function:Test-MonolithReady} -TimeoutSeconds 300 -SleepSeconds 3
    $monoTimes += $monoReady
}

function Build-Stats {
    param([double[]]$Vals)
    $valid = @($Vals | Where-Object { $_ -ne $null })
    if ($valid.Count -eq 0) {
        return @{ count = 0; avg = $null; min = $null; max = $null }
    }
    return @{
        count = $valid.Count
        avg = [math]::Round((($valid | Measure-Object -Average).Average), 2)
        min = [math]::Round((($valid | Measure-Object -Minimum).Minimum), 2)
        max = [math]::Round((($valid | Measure-Object -Maximum).Maximum), 2)
    }
}

$payload = [ordered]@{
    generatedAt = (Get-Date).ToString("o")
    cycles = $Cycles
    edgex = @{
        samplesSeconds = $edgexTimes
        stats = Build-Stats -Vals $edgexTimes
    }
    monolithic = @{
        samplesSeconds = $monoTimes
        stats = Build-Stats -Vals $monoTimes
    }
}

($payload | ConvertTo-Json -Depth 20) | Out-File -FilePath $OutputFile -Encoding utf8
Write-Host "Repeatability comparison written to $OutputFile"
