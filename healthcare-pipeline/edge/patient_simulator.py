import json
import os
import random
import time
from datetime import datetime, timezone

import paho.mqtt.client as mqtt


def mqtt_connect_with_retry(client, broker: str, port: int, keepalive: int = 60, tag: str = "sim") -> None:
    delay = 2.0
    attempt = 0
    while True:
        try:
            client.connect(broker, port, keepalive)
            print(f"[{tag}] MQTT connected to {broker}:{port}")
            return
        except Exception as exc:
            attempt += 1
            print(f"[{tag}] MQTT connect failed: {exc}. Retry in {delay:.0f}s (#{attempt})")
            time.sleep(delay)
            delay = min(delay * 1.5, 30.0)


MQTT_BROKER = os.getenv("MQTT_BROKER", "edgex-mqtt-broker")
MQTT_PORT = int(os.getenv("MQTT_PORT", "1883"))
MQTT_TOPIC_EDGE = os.getenv("MQTT_TOPIC_EDGE", "healthcare/edge/processed")
EDGE_NODE_ID = os.getenv("EDGE_NODE_ID", "edge-1")
PATIENT_COUNT = int(os.getenv("PATIENT_COUNT", "50"))
PUBLISH_INTERVAL_SEC = float(os.getenv("PUBLISH_INTERVAL_SEC", "0.2"))


def now_iso() -> str:
    return datetime.now(tz=timezone.utc).isoformat()


def patient_id(i: int) -> str:
    return f"{EDGE_NODE_ID}-patient-{i:03d}"


def simulate_metric(metric: str) -> int:
    if metric == "heart_rate":
        return random.randint(55, 135)
    if metric == "spo2":
        return random.randint(86, 100)
    if metric == "systolic_bp":
        return random.randint(95, 185)
    if metric == "glucose_index":
        return random.randint(70, 240)
    if metric == "fall_detected":
        return 1 if random.random() < 0.02 else 0
    return random.randint(0, 100)


def anomaly_flag(metric: str, value: int) -> bool:
    if metric == "heart_rate":
        return value < 45 or value > 130
    if metric == "spo2":
        return value < 92
    if metric == "systolic_bp":
        return value > 160
    if metric == "glucose_index":
        return value < 80 or value > 180
    if metric == "fall_detected":
        return value == 1
    return False


def build_event(pid: str, metric: str, seq: int) -> dict:
    value = simulate_metric(metric)
    return {
        "pipeline_stage": "edge",
        "edge_node": EDGE_NODE_ID,
        "processed_at": now_iso(),
        "event_id": f"{pid}-{metric}-{seq}",
        "origin_ns": int(time.time() * 1_000_000_000),
        "device_name": pid,
        "metric": metric,
        "value_raw": str(value),
        "value_int": value,
        "anomaly_flag": anomaly_flag(metric, value),
    }


def main() -> None:
    metrics = ["heart_rate", "spo2", "systolic_bp", "glucose_index", "fall_detected"]
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    mqtt_connect_with_retry(client, MQTT_BROKER, MQTT_PORT, 60, tag="sim")
    client.loop_start()
    print(f"[sim] started, edge={EDGE_NODE_ID}, patients={PATIENT_COUNT}, topic={MQTT_TOPIC_EDGE}")

    seq = 0
    while True:
        for i in range(1, PATIENT_COUNT + 1):
            pid = patient_id(i)
            metric = metrics[seq % len(metrics)]
            payload = build_event(pid, metric, seq)
            client.publish(MQTT_TOPIC_EDGE, json.dumps(payload), qos=0, retain=False)
            seq += 1
        print(f"[sim] published batch for {PATIENT_COUNT} patients")
        time.sleep(PUBLISH_INTERVAL_SEC)


if __name__ == "__main__":
    main()
