param(
    [string]$OutputDir = ".\evidence\startup-logs",
    [int]$Tail = 120
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $OutputDir)) {
    New-Item -ItemType Directory -Path $OutputDir | Out-Null
}

$containers = @(
    "edgex-core-keeper",
    "edgex-core-common-config-bootstrapper",
    "edgex-core-metadata",
    "edgex-core-data",
    "edgex-core-command",
    "edgex-device-virtual",
    "edgex-app-rules-engine"
)

foreach ($c in $containers) {
    $out = Join-Path $OutputDir "$c.log"
    docker logs $c --tail $Tail | Out-File -FilePath $out -Encoding utf8
}

$manifest = [ordered]@{
    generatedAt = (Get-Date).ToString("o")
    logTailLines = $Tail
    containers = $containers
    outputDir = (Resolve-Path $OutputDir).Path
}

($manifest | ConvertTo-Json -Depth 10) | Out-File -FilePath (Join-Path $OutputDir "manifest.json") -Encoding utf8
Write-Host "Startup logs collected at $OutputDir"
