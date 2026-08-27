param(
    [string]$ContainerName = "mytb-monolith",
    [string]$HealthUrl = "http://localhost:9090/login",
    [int]$TimeoutSeconds = 300,
    [string]$OutputFile = ".\\monolithic-recovery.json"
)

$ErrorActionPreference = "Stop"

function Test-Endpoint {
    param([string]$Url)
    try {
        $resp = Invoke-WebRequest -Uri $Url -TimeoutSec 5
        return ($resp.StatusCode -ge 200 -and $resp.StatusCode -lt 500)
    } catch {
        return $false
    }
}

$preHealthy = Test-Endpoint -Url $HealthUrl
$t0 = Get-Date
docker restart $ContainerName | Out-Null

$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
$recovered = $false
$recoveredAt = $null
while ((Get-Date) -lt $deadline) {
    if (Test-Endpoint -Url $HealthUrl) {
        $recovered = $true
        $recoveredAt = Get-Date
        break
    }
    Start-Sleep -Seconds 3
}

$elapsed = if ($recoveredAt) { [math]::Round((New-TimeSpan -Start $t0 -End $recoveredAt).TotalSeconds, 2) } else { $null }
$restartCount = docker inspect --format "{{.RestartCount}}" $ContainerName

$payload = [ordered]@{
    generatedAt = (Get-Date).ToString("o")
    containerName = $ContainerName
    preHealthy = $preHealthy
    recovered = $recovered
    recoverySeconds = $elapsed
    restartCount = [int]$restartCount
}

($payload | ConvertTo-Json -Depth 10) | Out-File -FilePath $OutputFile -Encoding utf8
Write-Host "Monolithic recovery result written to $OutputFile"
