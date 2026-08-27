import json
import os
import shutil
import tempfile
import time
from datetime import datetime, timezone
from statistics import mean
from zipfile import BadZipFile

import paho.mqtt.client as mqtt
from openpyxl import Workbook, load_workbook


def mqtt_connect_with_retry(client, broker: str, port: int, keepalive: int = 60, tag: str = "cloud") -> None:
    delay = 2.0
    attempt = 0
    while True:
        try:
            client.connect(broker, port, keepalive)
            print(f"[{tag}] MQTT connected to {broker}:{port}")
            return
        except Exception as exc:
            attempt += 1
            print(
                f"[{tag}] MQTT connect failed: {exc}. "
                f"Start EdgeX first so edgex-mqtt-broker is running. Retry in {delay:.0f}s (#{attempt})"
            )
            time.sleep(delay)
            delay = min(delay * 1.5, 30.0)


MQTT_BROKER = os.getenv("MQTT_BROKER", "edgex-mqtt-broker")
MQTT_PORT = int(os.getenv("MQTT_PORT", "1883"))
MQTT_TOPIC_IN = os.getenv("MQTT_TOPIC_IN", "healthcare/fog/+/aggregated")
OUTPUT_XLSX = os.getenv("OUTPUT_XLSX", "/data/healthcare_metrics.xlsx")
FLUSH_INTERVAL_SEC = int(os.getenv("FLUSH_INTERVAL_SEC", "10"))


def now_iso() -> str:
    return datetime.now(tz=timezone.utc).isoformat()


class MetricStore:
    def __init__(self):
        self.events = 0
        self.devices = set()
        self.risk_scores = []
        self.high_risk_count = 0
        self.medium_risk_count = 0
        self.low_risk_count = 0
        self.heart_rates = []
        self.spo2_vals = []
        self.bp_vals = []
        self.e2e_latency_ms = []
        self.fog_to_cloud_latency_ms = []
        self.edge_counts = {
            "edge-1": 0,
            "edge-2": 0,
            "edge-3": 0,
            "edge-4": 0,
            "edge-5": 0,
        }
        self.fog_counts = {
            "fog-1": 0,
            "fog-2": 0,
        }
        self.last_flush = time.time()

    def ingest(self, payload: dict):
        self.events += 1
        device = payload.get("device_name", "unknown")
        self.devices.add(device)
        edge_node = payload.get("edge_node", "")
        fog_node = payload.get("fog_node", "")
        if edge_node in self.edge_counts:
            self.edge_counts[edge_node] += 1
        if fog_node in self.fog_counts:
            self.fog_counts[fog_node] += 1

        risk = int(payload.get("risk_score", 0))
        self.risk_scores.append(risk)
        level = payload.get("risk_level", "LOW")
        if level == "HIGH":
            self.high_risk_count += 1
        elif level == "MEDIUM":
            self.medium_risk_count += 1
        else:
            self.low_risk_count += 1

        snap = payload.get("snapshot", {})
        if snap.get("heart_rate") is not None:
            self.heart_rates.append(int(snap["heart_rate"]))
        if snap.get("spo2") is not None:
            self.spo2_vals.append(int(snap["spo2"]))
        if snap.get("systolic_bp") is not None:
            self.bp_vals.append(int(snap["systolic_bp"]))

        # latency metrics
        try:
            origin_ns = payload.get("origin_ns")
            fog_time = payload.get("processed_at")
            cloud_time = now_iso()
            if origin_ns:
                origin_sec = int(origin_ns) / 1_000_000_000
                e2e_ms = (datetime.now(timezone.utc).timestamp() - origin_sec) * 1000.0
                self.e2e_latency_ms.append(round(e2e_ms, 2))
            if fog_time:
                fog_dt = datetime.fromisoformat(fog_time.replace("Z", "+00:00"))
                cloud_dt = datetime.fromisoformat(cloud_time.replace("Z", "+00:00"))
                fog2cloud = (cloud_dt - fog_dt).total_seconds() * 1000.0
                self.fog_to_cloud_latency_ms.append(round(fog2cloud, 2))
        except Exception:
            pass

    def build_metric_row(self):
        # 10+ metrics.
        avg_risk = round(mean(self.risk_scores), 2) if self.risk_scores else 0
        avg_hr = round(mean(self.heart_rates), 2) if self.heart_rates else 0
        avg_spo2 = round(mean(self.spo2_vals), 2) if self.spo2_vals else 0
        avg_bp = round(mean(self.bp_vals), 2) if self.bp_vals else 0
        avg_e2e = round(mean(self.e2e_latency_ms), 2) if self.e2e_latency_ms else 0
        avg_f2c = round(mean(self.fog_to_cloud_latency_ms), 2) if self.fog_to_cloud_latency_ms else 0
        throughput_eps = round(self.events / max((time.time() - self.last_flush), 1), 2)
        alert_ratio = round((self.high_risk_count / self.events) * 100.0, 2) if self.events else 0

        return [
            now_iso(),
            self.events,                    # 1
            len(self.devices),              # 2
            avg_risk,                       # 3
            self.high_risk_count,           # 4
            self.medium_risk_count,         # 5
            self.low_risk_count,            # 6
            avg_hr,                         # 7
            avg_spo2,                       # 8
            avg_bp,                         # 9
            avg_e2e,                        # 10
            avg_f2c,                        # 11
            throughput_eps,                 # 12
            alert_ratio,                    # 13
            self.edge_counts["edge-1"],     # 14
            self.edge_counts["edge-2"],     # 15
            self.edge_counts["edge-3"],     # 16
            self.edge_counts["edge-4"],     # 17
            self.edge_counts["edge-5"],     # 18
            self.fog_counts["fog-1"],       # 19
            self.fog_counts["fog-2"],       # 20
        ]


def ensure_workbook(path: str):
    if os.path.exists(path):
        try:
            wb = load_workbook(path)
        except BadZipFile:
            backup = f"{path}.corrupt.{int(time.time())}"
            try:
                os.replace(path, backup)
            except OSError:
                try:
                    shutil.copyfile(path, backup)
                    os.remove(path)
                except OSError as exc:
                    print(f"[cloud] could not quarantine corrupt workbook: {exc}")
            print(f"[cloud] corrupt xlsx (e.g. interrupted save); moved to {backup}; creating new workbook")
            wb = Workbook()
            wb.remove(wb.active)
    else:
        wb = Workbook()
        wb.remove(wb.active)

    if "metrics_v2" not in wb.sheetnames:
        ws = wb.create_sheet("metrics_v2")
        ws.append([
            "timestamp_utc",
            "total_events",
            "active_devices",
            "avg_risk_score",
            "high_risk_count",
            "medium_risk_count",
            "low_risk_count",
            "avg_heart_rate",
            "avg_spo2",
            "avg_systolic_bp",
            "avg_end_to_end_latency_ms",
            "avg_fog_to_cloud_latency_ms",
            "throughput_events_per_sec",
            "alert_ratio_percent",
            "edge1_events",
            "edge2_events",
            "edge3_events",
            "edge4_events",
            "edge5_events",
            "fog1_events",
            "fog2_events",
        ])
        save_workbook_atomic(wb, path)
    return wb


def save_workbook_atomic(wb, path: str) -> None:
    """Write xlsx reliably on Docker Desktop Windows bind mounts (os.replace onto host path often EPERM)."""
    directory = os.path.dirname(path) or "."
    os.makedirs(directory, exist_ok=True)
    fd, tpath = tempfile.mkstemp(suffix=".xlsx", prefix="hcwb_", dir="/tmp")
    os.close(fd)
    try:
        wb.save(tpath)
        try:
            os.replace(tpath, path)
        except OSError:
            shutil.copyfile(tpath, path)
    finally:
        try:
            if os.path.exists(tpath):
                os.remove(tpath)
        except OSError:
            pass


store = MetricStore()


def on_connect(client, userdata, flags, reason_code, properties):
    client.subscribe(MQTT_TOPIC_IN)
    print(f"[cloud] subscribed: {MQTT_TOPIC_IN}", flush=True)


def on_message(client, userdata, msg):
    try:
        payload = json.loads(msg.payload.decode("utf-8"))
        store.ingest(payload)
    except Exception as exc:
        print(f"[cloud] warning: {exc}")


def maybe_flush():
    if time.time() - store.last_flush < FLUSH_INTERVAL_SEC:
        return
    os.makedirs(os.path.dirname(OUTPUT_XLSX), exist_ok=True)
    wb = ensure_workbook(OUTPUT_XLSX)
    ws = wb["metrics_v2"]
    ws.append(store.build_metric_row())
    save_workbook_atomic(wb, OUTPUT_XLSX)
    print(f"[cloud] metrics flushed: {OUTPUT_XLSX}")
    store.last_flush = time.time()


def main():
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    client.on_connect = on_connect
    client.on_message = on_message
    mqtt_connect_with_retry(client, MQTT_BROKER, MQTT_PORT, 60, tag="cloud")
    client.loop_start()
    print("[cloud] started", flush=True)
    while True:
        maybe_flush()
        time.sleep(1)


if __name__ == "__main__":
    main()
