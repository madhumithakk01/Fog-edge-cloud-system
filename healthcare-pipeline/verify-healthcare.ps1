# Run from: healthcare-pipeline (or any folder — uses absolute project paths)
# Usage: powershell -ExecutionPolicy Bypass -File .\verify-healthcare.ps1

$ErrorActionPreference = "Continue"
$root = Split-Path -Parent $PSScriptRoot
$edgexDir = Join-Path $root "edgex-oobe"
$metricsDir = Join-Path $PSScriptRoot "metrics"
$xlsx = Join-Path $metricsDir "healthcare_metrics.xlsx"

Write-Host "`n=== 1) EdgeX + MQTT broker (must be Up) ===" -ForegroundColor Cyan
docker ps -a --format "table {{.Names}}\t{{.Status}}" | Select-String -Pattern "edgex-mqtt-broker|edgex-core-data|edgex-postgres"

Write-Host "`n=== 2) Healthcare containers ===" -ForegroundColor Cyan
docker ps -a --format "table {{.Names}}\t{{.Status}}\t{{.State}}" | Select-String -Pattern "healthcare-"

Write-Host "`n=== 3) Restart counts (non-zero = crash loop) ===" -ForegroundColor Cyan
foreach ($n in @("healthcare-edge","healthcare-fog1","healthcare-fog2","healthcare-cloud","healthcare-cloud-ml")) {
  $j = docker inspect $n --format '{{.RestartCount}}' 2>$null
  if ($LASTEXITCODE -eq 0) { Write-Host "  $n RestartCount=$j" }
}

Write-Host "`n=== 4) TCP to MQTT broker from inside fog1 ===" -ForegroundColor Cyan
docker exec healthcare-fog1 python -c @"
import socket
s = socket.create_connection(('edgex-mqtt-broker', 1883), timeout=5)
print('OK: connected to edgex-mqtt-broker:1883')
s.close()
"@

Write-Host "`n=== 5) Core Data from inside edge (EdgeX up?) ===" -ForegroundColor Cyan
docker exec healthcare-edge python -c @"
import urllib.request
r = urllib.request.urlopen('http://edgex-core-data:59880/api/v3/ping', timeout=5)
print(r.read().decode()[:200])
"@

Write-Host "`n=== 6) Docker logs (last 25 lines each) ===" -ForegroundColor Cyan
foreach ($n in @("healthcare-edge","healthcare-fog1","healthcare-fog2","healthcare-cloud","healthcare-cloud-ml")) {
  Write-Host "--- $n ---" -ForegroundColor Yellow
  docker logs $n --tail 25 2>&1
}

Write-Host "`n=== 7) Host metrics file ===" -ForegroundColor Cyan
if (Test-Path $xlsx) {
  $fi = Get-Item $xlsx
  Write-Host "  Found: $($fi.FullName)  Size=$($fi.Length) bytes  Modified=$($fi.LastWriteTime)"
} else {
  Write-Host "  Not found yet: $xlsx (cloud creates it after first flush)" -ForegroundColor DarkYellow
}

Write-Host "`n=== 8) Optional: peek last metrics row (needs running cloud + valid xlsx) ===" -ForegroundColor Cyan
docker exec healthcare-cloud python -c "from openpyxl import load_workbook; wb=load_workbook('/data/healthcare_metrics.xlsx'); ws=wb['metrics_v2']; r=list(ws.iter_rows(values_only=True)); print('rows=', len(r)); print(r[-1] if r else 'empty')" 2>&1

Write-Host "`nDone." -ForegroundColor Green
