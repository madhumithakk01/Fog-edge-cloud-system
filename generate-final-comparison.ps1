param(
    [string]$OutputCsv = ".\\14_Final_Comparison_Table.csv",
    [string]$OutputMd = ".\\14_Final_Comparison_Table.md"
)

$ErrorActionPreference = "Stop"

$repeatPath = ".\\11_Repeatability_Comparison.json"
$resourcePath = ".\\12_Resource_Comparison.json"
$monoMetricsPath = ".\\monolithic-comparison\\monolithic-metrics.json"
$monoRecoveryPath = ".\\monolithic-comparison\\monolithic-recovery.json"
$edgexStartupPath = ".\\edgex-oobe\\evidence\\startup-metrics.json"
$edgexApiPath = ".\\edgex-oobe\\evidence\\api-benchmark.json"

foreach ($p in @($repeatPath, $resourcePath, $monoMetricsPath, $monoRecoveryPath, $edgexStartupPath, $edgexApiPath)) {
    if (-not (Test-Path $p)) {
        throw "Missing required evidence file: $p"
    }
}

$repeat = Get-Content $repeatPath -Raw | ConvertFrom-Json
$resource = Get-Content $resourcePath -Raw | ConvertFrom-Json
$monoMetrics = Get-Content $monoMetricsPath -Raw | ConvertFrom-Json
$monoRecovery = Get-Content $monoRecoveryPath -Raw | ConvertFrom-Json
$edgexStartup = Get-Content $edgexStartupPath -Raw | ConvertFrom-Json
$edgexApi = Get-Content $edgexApiPath -Raw | ConvertFrom-Json

$edgexApiSteady = @($edgexApi.endpoints | ForEach-Object { [double]$_.steadyStateAvgMs })
$edgexApiAvg = [math]::Round((($edgexApiSteady | Measure-Object -Average).Average), 2)

$rows = @(
    [pscustomobject]@{
        Metric = "Warm readiness time (s)"
        EdgeX = [string]([math]::Round([double]$edgexStartup.readinessSeconds, 2))
        Monolithic = [string]([math]::Round([double]$monoMetrics.readinessSeconds, 2))
        Notes = "Single-run warm readiness"
    },
    [pscustomobject]@{
        Metric = "Restart repeatability avg (s)"
        EdgeX = [string]([math]::Round([double]$repeat.edgex.stats.avg, 2))
        Monolithic = [string]([math]::Round([double]$repeat.monolithic.stats.avg, 2))
        Notes = "3 restart cycles"
    },
    [pscustomobject]@{
        Metric = "API/UI latency avg (ms)"
        EdgeX = [string]$edgexApiAvg
        Monolithic = [string]([math]::Round([double]$monoMetrics.latency.avgMs, 2))
        Notes = "EdgeX steady-state API avg vs monolithic /login avg"
    },
    [pscustomobject]@{
        Metric = "Recovery after restart (s)"
        EdgeX = [string]([math]::Round([double]$repeat.edgex.stats.avg, 2))
        Monolithic = [string]([math]::Round([double]$monoRecovery.recoverySeconds, 2))
        Notes = "EdgeX service-level avg vs monolithic full-app restart"
    },
    [pscustomobject]@{
        Metric = "Runtime memory footprint (MiB)"
        EdgeX = [string]([math]::Round([double]$resource.edgexAggregate.memMiBSum, 2))
        Monolithic = [string]([math]::Round([double]$resource.monolithic.memMiB, 2))
        Notes = "EdgeX aggregate (7 key services) vs monolithic single container"
    },
    [pscustomobject]@{
        Metric = "Runtime CPU snapshot (%)"
        EdgeX = [string]([math]::Round([double]$resource.edgexAggregate.cpuPercentSum, 2))
        Monolithic = [string]([math]::Round([double]$resource.monolithic.cpuPercent, 2))
        Notes = "Point-in-time docker stats snapshot"
    }
)

# CSV output
$rows | Export-Csv -Path $OutputCsv -NoTypeInformation -Encoding UTF8

# Markdown output
$md = @()
$md += "# Final EdgeX vs Monolithic Comparison Table"
$md += ""
$md += "| Metric | EdgeX | Monolithic | Notes |"
$md += "|---|---:|---:|---|"
foreach ($r in $rows) {
    $md += "| $($r.Metric) | $($r.EdgeX) | $($r.Monolithic) | $($r.Notes) |"
}
$md += ""
$md += "Generated at: $(Get-Date -Format o)"
$md -join "`r`n" | Out-File -FilePath $OutputMd -Encoding utf8

Write-Host "Generated:"
Write-Host "- $OutputCsv"
Write-Host "- $OutputMd"
