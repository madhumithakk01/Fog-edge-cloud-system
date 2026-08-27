from pathlib import Path
from datetime import datetime, timezone
import json

from openpyxl import load_workbook, Workbook


IN_CONTAINER = Path("/data").exists()

if IN_CONTAINER:
    ROOT = Path("/data")
    HEALTH_XLSX = ROOT / "healthcare_metrics.xlsx"
    FINAL_XLSX = ROOT / "healthcare_final_pack.xlsx"
    # Comparison files are optional in container mode unless copied to /data.
    COMPARISON_MD = ROOT / "14_Final_Comparison_Table.md"
    COMPARISON_JSON_REPEAT = ROOT / "11_Repeatability_Comparison.json"
    COMPARISON_JSON_RESOURCE = ROOT / "12_Resource_Comparison.json"
    MONOLITHIC_METRICS = ROOT / "monolithic-metrics.json"
    MONOLITHIC_RECOVERY = ROOT / "monolithic-recovery.json"
else:
    ROOT = Path(r"d:\Madhu\SEM6\FOG AND EDGE COMPUTING\Project")
    HEALTH_XLSX = ROOT / "healthcare-pipeline" / "metrics" / "healthcare_metrics.xlsx"
    FINAL_XLSX = ROOT / "healthcare-pipeline" / "metrics" / "healthcare_final_pack.xlsx"
    COMPARISON_MD = ROOT / "14_Final_Comparison_Table.md"
    COMPARISON_JSON_REPEAT = ROOT / "11_Repeatability_Comparison.json"
    COMPARISON_JSON_RESOURCE = ROOT / "12_Resource_Comparison.json"
    MONOLITHIC_METRICS = ROOT / "monolithic-comparison" / "monolithic-metrics.json"
    MONOLITHIC_RECOVERY = ROOT / "monolithic-comparison" / "monolithic-recovery.json"


def utc_now() -> str:
    return datetime.now(tz=timezone.utc).isoformat()


def clone_sheet(src_ws, dst_wb, title: str):
    if title in dst_wb.sheetnames:
        del dst_wb[title]
    dst_ws = dst_wb.create_sheet(title)
    for row in src_ws.iter_rows(values_only=True):
        dst_ws.append(list(row))


def load_json(path: Path):
    if not path.exists():
        return {}
    return json.loads(path.read_text(encoding="utf-8"))


def build_comparison_sheet(dst_wb):
    if "comparison_summary" in dst_wb.sheetnames:
        del dst_wb["comparison_summary"]
    ws = dst_wb.create_sheet("comparison_summary")
    ws.append(["generated_utc", utc_now()])
    ws.append([])
    ws.append(["Metric", "EdgeX", "Monolithic", "Source"])

    repeat = load_json(COMPARISON_JSON_REPEAT)
    resource = load_json(COMPARISON_JSON_RESOURCE)
    mono_m = load_json(MONOLITHIC_METRICS)
    mono_r = load_json(MONOLITHIC_RECOVERY)

    # Safe extraction
    edgex_restart_avg = (((repeat.get("edgex") or {}).get("stats") or {}).get("avg"))
    mono_restart_avg = (((repeat.get("monolithic") or {}).get("stats") or {}).get("avg"))
    edge_mem = (((resource.get("edgexAggregate") or {}).get("memMiBSum")))
    mono_mem = (((resource.get("monolithic") or {}).get("memMiB")))
    edge_cpu = (((resource.get("edgexAggregate") or {}).get("cpuPercentSum")))
    mono_cpu = (((resource.get("monolithic") or {}).get("cpuPercent")))
    mono_ready = mono_m.get("readinessSeconds")
    mono_latency = ((mono_m.get("latency") or {}).get("avgMs"))
    mono_recovery = mono_r.get("recoverySeconds")

    rows = [
        ("Restart repeatability avg (s)", edgex_restart_avg, mono_restart_avg, "11_Repeatability_Comparison.json"),
        ("Runtime memory footprint (MiB)", edge_mem, mono_mem, "12_Resource_Comparison.json"),
        ("Runtime CPU snapshot (%)", edge_cpu, mono_cpu, "12_Resource_Comparison.json"),
        ("Monolithic warm readiness (s)", None, mono_ready, "monolithic-metrics.json"),
        ("Monolithic endpoint latency avg (ms)", None, mono_latency, "monolithic-metrics.json"),
        ("Monolithic restart recovery (s)", None, mono_recovery, "monolithic-recovery.json"),
    ]
    for r in rows:
        ws.append(list(r))

    ws.append([])
    ws.append(["markdown_source"])
    ws.append([str(COMPARISON_MD)])


def main():
    if not HEALTH_XLSX.exists():
        raise FileNotFoundError(f"Missing healthcare workbook: {HEALTH_XLSX}")

    src = load_workbook(HEALTH_XLSX)
    dst = Workbook()
    # Remove default empty sheet
    if "Sheet" in dst.sheetnames:
        del dst["Sheet"]

    if "metrics_v2" in src.sheetnames:
        clone_sheet(src["metrics_v2"], dst, "metrics_v2")
    if "ml_training" in src.sheetnames:
        clone_sheet(src["ml_training"], dst, "ml_training")

    build_comparison_sheet(dst)
    dst.save(FINAL_XLSX)
    print(f"Final pack written: {FINAL_XLSX}")


if __name__ == "__main__":
    main()
