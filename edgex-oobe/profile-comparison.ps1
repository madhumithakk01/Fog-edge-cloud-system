param(
    [string]$ComposeRepoPath = ".\edgex-compose",
    [string]$OutputFile = ".\evidence\profile-comparison.json"
)

$ErrorActionPreference = "Stop"

function Get-ComposeServices {
    param([string]$FilePath)
    $result = docker compose -f $FilePath config --services
    return @($result)
}

if (-not (Test-Path $ComposeRepoPath)) {
    throw "Compose repo not found at $ComposeRepoPath"
}

$defaultFile = Join-Path $ComposeRepoPath "docker-compose.yml"
$nosectyFile = Join-Path $ComposeRepoPath "docker-compose-no-secty.yml"

if (-not (Test-Path $defaultFile)) { throw "Missing $defaultFile" }
if (-not (Test-Path $nosectyFile)) { throw "Missing $nosectyFile" }

$defaultServices = Get-ComposeServices -FilePath $defaultFile
$noSectyServices = Get-ComposeServices -FilePath $nosectyFile

$onlyDefault = @($defaultServices | Where-Object { $_ -notin $noSectyServices })
$onlyNoSecty = @($noSectyServices | Where-Object { $_ -notin $defaultServices })
$common = @($defaultServices | Where-Object { $_ -in $noSectyServices })

$summary = [ordered]@{
    generatedAt = (Get-Date).ToString("o")
    counts = @{
        default = $defaultServices.Count
        noSecty = $noSectyServices.Count
        common = $common.Count
        onlyDefault = $onlyDefault.Count
        onlyNoSecty = $onlyNoSecty.Count
    }
    defaultServices = $defaultServices
    noSectyServices = $noSectyServices
    onlyInDefault = $onlyDefault
    onlyInNoSecty = $onlyNoSecty
}

$outDir = Split-Path -Parent $OutputFile
if ($outDir -and -not (Test-Path $outDir)) {
    New-Item -ItemType Directory -Path $outDir | Out-Null
}

($summary | ConvertTo-Json -Depth 20) | Out-File -FilePath $OutputFile -Encoding utf8
Write-Host "Profile comparison written to $OutputFile"
