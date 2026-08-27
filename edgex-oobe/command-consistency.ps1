param(
    [string]$DeviceName = "Random-Integer-Device",
    [int]$Iterations = 8,
    [string]$OutputFile = ".\evidence\command-consistency.json"
)

$ErrorActionPreference = "Stop"

function Invoke-Write {
    param(
        [string]$Device,
        [int]$Value
    )
    $body = "{`"Int32`":`"$Value`",`"EnableRandomization_Int32`":`"false`"}"
    return Invoke-RestMethod -Uri "http://localhost:59882/api/v3/device/name/$Device/WriteInt32Value" -Method Put -ContentType "application/json" -Body $body
}

function Invoke-Read {
    param([string]$Device)
    return Invoke-RestMethod -Uri "http://localhost:59882/api/v3/device/name/$Device/Int32"
}

$records = @()
$matchCount = 0

for ($i = 1; $i -le $Iterations; $i++) {
    # Deterministic changing test value for traceability
    $target = 1000 + ($i * 37)

    $swWrite = [System.Diagnostics.Stopwatch]::StartNew()
    $writeResp = Invoke-Write -Device $DeviceName -Value $target
    $swWrite.Stop()

    Start-Sleep -Milliseconds 250

    $swRead = [System.Diagnostics.Stopwatch]::StartNew()
    $readResp = Invoke-Read -Device $DeviceName
    $swRead.Stop()

    $observed = [int]$readResp.event.readings[0].value
    $isMatch = ($observed -eq $target)
    if ($isMatch) { $matchCount++ }

    $records += [ordered]@{
        iteration = $i
        targetValue = $target
        observedValue = $observed
        matched = $isMatch
        writeStatusCode = $writeResp.statusCode
        writeMs = [math]::Round($swWrite.Elapsed.TotalMilliseconds, 2)
        readMs = [math]::Round($swRead.Elapsed.TotalMilliseconds, 2)
    }
}

$matchRate = [math]::Round((($matchCount / $Iterations) * 100), 2)
$avgWrite = [math]::Round((($records.writeMs | Measure-Object -Average).Average), 2)
$avgRead = [math]::Round((($records.readMs | Measure-Object -Average).Average), 2)

$result = [ordered]@{
    generatedAt = (Get-Date).ToString("o")
    deviceName = $DeviceName
    iterations = $Iterations
    matchCount = $matchCount
    matchRatePercent = $matchRate
    averageWriteMs = $avgWrite
    averageReadMs = $avgRead
    records = $records
}

$outDir = Split-Path -Parent $OutputFile
if ($outDir -and -not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir | Out-Null
}

($result | ConvertTo-Json -Depth 20) | Out-File -FilePath $OutputFile -Encoding utf8
Write-Host "Command consistency result written to $OutputFile"
