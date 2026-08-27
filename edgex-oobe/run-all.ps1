param(
    [string]$EvidenceRoot = ".\evidence"
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $EvidenceRoot)) {
    New-Item -ItemType Directory -Path $EvidenceRoot | Out-Null
}

Write-Host "Step 1/3: Measuring startup readiness..."
powershell -ExecutionPolicy Bypass -File ".\measure-startup.ps1" | Out-Host

Write-Host "Step 2/3: Running end-to-end validation..."
powershell -ExecutionPolicy Bypass -File ".\run-validation.ps1" | Out-Host

# Identify latest timestamped validation folder
$latest = Get-ChildItem -Path $EvidenceRoot -Directory |
    Where-Object { $_.Name -match '^\d{8}-\d{6}$' } |
    Sort-Object Name -Descending |
    Select-Object -First 1

$startupPath = Join-Path $EvidenceRoot "startup-metrics.json"
$summaryPath = Join-Path $EvidenceRoot "study-summary.json"

$startup = $null
if (Test-Path $startupPath) {
    $startup = Get-Content $startupPath -Raw | ConvertFrom-Json
}

$validationMeta = [ordered]@{
    latestValidationFolder = if ($latest) { $latest.FullName } else { $null }
    generatedAt = (Get-Date).ToString("o")
}

$summary = [ordered]@{
    startupMetrics = $startup
    validation = $validationMeta
}

($summary | ConvertTo-Json -Depth 20) | Out-File -FilePath $summaryPath -Encoding utf8

Write-Host "Step 3/3: Summary generated at $summaryPath"
