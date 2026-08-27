import json
import os
import time
from datetime import datetime, timezone

import paho.mqtt.client as mqtt
import requests


def mqtt_connect_with_retry(client, broker: str, port: int, keepalive: int = 60, tag: str = "edge") -> None:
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


EDGEX_EVENTS_URL = os.getenv("EDGEX_EVENTS_URL", "http://edgex-core-data:59880/api/v3/event/all?limit=30")
MQTT_BROKER = os.getenv("MQTT_BROKER", "edgex-mqtt-broker")
MQTT_PORT = int(os.getenv("MQTT_PORT", "1883"))
MQTT_TOPIC_EDGE = os.getenv("MQTT_TOPIC_EDGE", "healthcare/edge/processed")
POLL_SECONDS = float(os.getenv("POLL_SECONDS", "1.0"))

# Map virtual-device readings to healthcare-like telemetry channels.
HEALTH_MAP = {
    "Int8": "heart_rate",
    "Int16": "spo2",
    "Int32": "systolic_bp",
    "Int64": "glucose_index",
    "Bool": "fall_detected",
    "Float32": "body_temp_c",
    "Float64": "resp_rate",
}


def to_iso_now() -> str:
    return datetime.now(tz=timezone.utc).isoformat()


def safe_int(value: str, default: int = 0) -> int:
    try:
        return int(value)
    except Exception:
        return default


def normalize_event(event: dict) -> dict:
    reading = (event.get("readings") or [{}])[0]
    source = reading.get("resourceName") or event.get("sourceName") or "unknown"
    metric = HEALTH_MAP.get(source, f"unknown_{source}")
    raw_value = reading.get("value", "0")
    value_int = safe_int(raw_value, 0)

    # Edge-side quick anomaly flags.
    anomaly = False
    if metric == "heart_rate" and (value_int < 40 or value_int > 140):
        anomaly = True
    if metric == "spo2" and value_int < 90:
        anomaly = True
    if metric == "systolic_bp" and value_int > 160:
        anomaly = True

    return {
        "pipeline_stage": "edge",
        "processed_at": to_iso_now(),
        "event_id": event.get("id"),
        "origin_ns": event.get("origin"),
        "device_name": event.get("deviceName"),
        "metric": metric,
        "value_raw": raw_value,
        "value_int": value_int,
        "anomaly_flag": anomaly,
    }


def fetch_events() -> list:
    resp = requests.get(EDGEX_EVENTS_URL, timeout=5)
    resp.raise_for_status()
    payload = resp.json()
    return payload.get("events", [])


def main() -> None:
    mqtt_client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)
    mqtt_connect_with_retry(mqtt_client, MQTT_BROKER, MQTT_PORT, 60, tag="edge")
    mqtt_client.loop_start()

    seen_ids = set()
    print(f"[edge] started, polling {EDGEX_EVENTS_URL}, publishing {MQTT_TOPIC_EDGE}")

    while True:
        try:
            events = fetch_events()
            new_count = 0
            for event in events:
                event_id = event.get("id")
                if not event_id or event_id in seen_ids:
                    continue
                seen_ids.add(event_id)
                transformed = normalize_event(event)
                mqtt_client.publish(MQTT_TOPIC_EDGE, json.dumps(transformed), qos=0, retain=False)
                new_count += 1
            if len(seen_ids) > 5000:
                # Keep memory bounded for long demos.
                seen_ids = set(list(seen_ids)[-3000:])
            if new_count:
                print(f"[edge] published {new_count} processed events")
        except Exception as exc:
            print(f"[edge] warning: {exc}")
        time.sleep(POLL_SECONDS)


if __name__ == "__main__":
    main()
