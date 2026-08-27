import json
import os
import time
from collections import defaultdict, deque
from datetime import datetime, timezone

import paho.mqtt.client as mqtt


def mqtt_connect_with_retry(client, broker: str, port: int, keepalive: int = 60, tag: str = "fog") -> None:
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
                f"Is EdgeX up? (edgex-mqtt-broker on edgex_edgex-network). Retry in {delay:.0f}s (#{attempt})"
            )
            time.sleep(delay)
            delay = min(delay * 1.5, 30.0)


MQTT_BROKER = os.getenv("MQTT_BROKER", "edgex-mqtt-broker")
MQTT_PORT = int(os.getenv("MQTT_PORT", "1883"))
MQTT_TOPIC_IN = os.getenv("MQTT_TOPIC_IN", "healthcare/edge/processed")
MQTT_TOPIC_OUT = os.getenv("MQTT_TOPIC_OUT", "healthcare/fog/aggregated")
FOG_NODE_ID = os.getenv("FOG_NODE_ID", "fog-1")
EDGE_FILTER = set([x.strip() for x in os.getenv("EDGE_FILTER", "").split(",") if x.strip()])

# Keep rolling window for near-real-time fog analytics.
WINDOW_SIZE = int(os.getenv("WINDOW_SIZE", "30"))

buffers = defaultdict(lambda: defaultdict(lambda: deque(maxlen=WINDOW_SIZE)))
mqtt_client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2)


def now_iso() -> str:
    return datetime.now(tz=timezone.utc).isoformat()


def compute_risk(snapshot: dict) -> int:
    score = 0
    hr = snapshot.get("heart_rate")
    spo2 = snapshot.get("spo2")
    sys_bp = snapshot.get("systolic_bp")
    fall = snapshot.get("fall_detected", False)

    if hr is not None and (hr < 45 or hr > 130):
        score += 2
    if spo2 is not None and spo2 < 92:
        score += 3
    if sys_bp is not None and sys_bp > 160:
        score += 2
    if fall:
        score += 4
    return score


def latest_or_none(device: str, metric: str):
    q = buffers[device][metric]
    return q[-1] if q else None


def on_connect(client, userdata, flags, reason_code, properties):
    client.subscribe(MQTT_TOPIC_IN)
    print(f"[fog] subscribed: {MQTT_TOPIC_IN}")


def on_message(client, userdata, msg):
    try:
        payload = json.loads(msg.payload.decode("utf-8"))
        edge_node = payload.get("edge_node", "")
        if EDGE_FILTER and edge_node not in EDGE_FILTER:
            return
        device = payload.get("device_name", "unknown-device")
        metric = payload.get("metric", "unknown-metric")
        value = payload.get("value_int", 0)
        buffers[device][metric].append(value)

        snapshot = {
            "heart_rate": latest_or_none(device, "heart_rate"),
            "spo2": latest_or_none(device, "spo2"),
            "systolic_bp": latest_or_none(device, "systolic_bp"),
            "fall_detected": bool(latest_or_none(device, "fall_detected") or False),
        }
        risk = compute_risk(snapshot)

        out = {
            "pipeline_stage": "fog",
            "fog_node": FOG_NODE_ID,
            "edge_node": edge_node,
            "processed_at": now_iso(),
            "device_name": device,
            "snapshot": snapshot,
            "risk_score": risk,
            "risk_level": "HIGH" if risk >= 6 else ("MEDIUM" if risk >= 3 else "LOW"),
            "source_event_id": payload.get("event_id"),
        }
        client.publish(MQTT_TOPIC_OUT, json.dumps(out), qos=0, retain=False)
    except Exception as exc:
        print(f"[fog] warning: {exc}")


def main():
    mqtt_client.on_connect = on_connect
    mqtt_client.on_message = on_message
    mqtt_connect_with_retry(mqtt_client, MQTT_BROKER, MQTT_PORT, 60, tag="fog")
    mqtt_client.loop_start()
    print(f"[fog] started, id={FOG_NODE_ID}, out topic={MQTT_TOPIC_OUT}, edge_filter={sorted(list(EDGE_FILTER))}")
    while True:
        time.sleep(1)


if __name__ == "__main__":
    main()
