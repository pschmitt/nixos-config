"""Publish Antigravity quota buckets from `agy usage --json` to Home Assistant via MQTT.

Uses only the official agy CLI, so no Antigravity credentials leave it.
Configuration comes from the environment: MQTT_URL, MQTT_USERNAME,
MQTT_PASSWORD, AGY_POLL_SECONDS, AGY_BIN, MQTT_BASE_TOPIC, HA_DISCOVERY_PREFIX,
DEVICE_ID and DEVICE_NAME.
"""

from __future__ import annotations

import json
import logging
import os
import re
import signal
import subprocess
import sys
import threading
from datetime import UTC, datetime
from urllib.parse import urlparse

import paho.mqtt.client as mqtt

LOG = logging.getLogger("agy-ha-bridge")

WINDOW_SECONDS = {"5h": 5 * 3600, "weekly": 7 * 24 * 3600}

MQTT_URL = os.environ.get("MQTT_URL", "mqtt://homeassistant.local:1883")
MQTT_USERNAME = os.environ.get("MQTT_USERNAME") or None
MQTT_PASSWORD = os.environ.get("MQTT_PASSWORD") or None
POLL_SECONDS = max(60, int(os.environ.get("AGY_POLL_SECONDS", "300")))
AGY_BIN = os.environ.get("AGY_BIN", "agy")
BASE_TOPIC = os.environ.get("MQTT_BASE_TOPIC", "agy/usage")
DISCOVERY_PREFIX = os.environ.get("HA_DISCOVERY_PREFIX", "homeassistant")
DEVICE_ID = os.environ.get("DEVICE_ID", "agy_usage")
DEVICE_NAME = os.environ.get("DEVICE_NAME", "Antigravity Usage")

STATE_TOPIC = f"{BASE_TOPIC}/state"
AVAILABILITY_TOPIC = f"{BASE_TOPIC}/availability"


def slug(value: str) -> str:
    return re.sub(r"[^a-z0-9]+", "_", value.lower()).strip("_")


def bucket_label(bucket_id: str, group: str, window: str) -> tuple[str, str]:
    """Return (slug prefix, display prefix) for a bucket, e.g. gemini_session."""
    if "argon" in bucket_id:
        prefix = "Gemini Argon"
    elif bucket_id.startswith("gemini"):
        prefix = "Gemini"
    elif bucket_id.startswith("3p"):
        prefix = "Claude and GPT"
    else:
        prefix = group or bucket_id
    period = {"5h": "Session", "weekly": "Weekly"}.get(window, window.title())
    name = f"{prefix} {period}"
    return slug(name), name


def fetch_usage() -> dict:
    proc = subprocess.run(
        # agy names its log by the second and truncates it: without this, a poll
        # could wipe the log of an agy window that started in the same second
        [AGY_BIN, "--log-file", os.devnull, "usage", "--json"],
        capture_output=True,
        text=True,
        timeout=120,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"agy usage failed ({proc.returncode}): {proc.stderr.strip()[:500]}")
    data = json.loads(proc.stdout)
    if data.get("status") != "SUCCESS":
        raise RuntimeError(f"agy usage returned status {data.get('status')!r}")
    return data["command"]["data"]


def build_state(usage: dict) -> dict:
    now = datetime.now(UTC)
    buckets = {}
    for group in usage.get("groups", []):
        for bucket in group.get("buckets", []):
            bucket_id = bucket.get("id")
            if not bucket_id or bucket.get("remaining_fraction") is None:
                continue
            window = bucket.get("window", "")
            key, name = bucket_label(bucket_id, group.get("name", ""), window)
            remaining = float(bucket["remaining_fraction"])
            used = round(max(0.0, 1.0 - remaining) * 100, 1)
            reset_time = bucket.get("reset_time")
            pace = None
            window_seconds = WINDOW_SECONDS.get(window)
            if window_seconds and reset_time:
                reset = datetime.fromisoformat(reset_time.replace("Z", "+00:00"))
                elapsed = window_seconds - (reset - now).total_seconds()
                pace = round(used - elapsed / window_seconds * 100, 1)
            buckets[key] = {
                "name": name,
                "bucket_id": bucket_id,
                "group": group.get("name"),
                "window": window,
                "used": used,
                "remaining": round(remaining * 100, 1),
                "reset_time": reset_time,
                "pace": pace,
                "description": bucket.get("description"),
            }
    return {"updated_at": now.isoformat(), "buckets": buckets}


def discovery_configs(state: dict) -> dict[str, dict]:
    device = {
        "identifiers": [DEVICE_ID],
        "name": DEVICE_NAME,
        "manufacturer": "Google",
        "model": "agy usage bridge",
    }
    configs = {}
    for key, bucket in state["buckets"].items():
        metrics = [
            ("usage", "Usage", "used", {"unit_of_measurement": "%", "state_class": "measurement"}),
            ("remaining", "Remaining", "remaining", {"unit_of_measurement": "%", "state_class": "measurement"}),
            ("reset_time", "Reset Time", "reset_time", {"device_class": "timestamp"}),
        ]
        if bucket["window"] == "weekly":
            metrics.append(
                ("usage_pace", "Usage Pace", "pace", {"unit_of_measurement": "%", "state_class": "measurement"})
            )
        for metric, label, field, extra in metrics:
            object_id = f"{key}_{metric}"
            configs[object_id] = {
                "name": f"{bucket['name']} {label}",
                "unique_id": f"{DEVICE_ID}_{object_id}",
                "default_entity_id": f"sensor.{DEVICE_ID}_{object_id}",
                "state_topic": STATE_TOPIC,
                "value_template": (
                    f"{{{{ value_json.buckets.{key}.{field} if value_json.buckets.{key} is defined"
                    f" and value_json.buckets.{key}.{field} is not none else None }}}}"
                ),
                "json_attributes_topic": STATE_TOPIC,
                "json_attributes_template": f"{{{{ value_json.buckets.{key} | tojson }}}}",
                "availability_topic": AVAILABILITY_TOPIC,
                "expire_after": POLL_SECONDS * 3,
                "device": device,
                "icon": "mdi:timer-sand" if bucket["window"] == "5h" else "mdi:calendar-week",
                **extra,
            }
    return configs


def connect() -> mqtt.Client:
    url = urlparse(MQTT_URL)
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id=f"{DEVICE_ID}_bridge")
    if MQTT_USERNAME:
        client.username_pw_set(MQTT_USERNAME, MQTT_PASSWORD)
    if url.scheme in ("mqtts", "ssl"):
        client.tls_set()
    client.will_set(AVAILABILITY_TOPIC, "offline", retain=True)
    client.connect(url.hostname, url.port or (8883 if url.scheme in ("mqtts", "ssl") else 1883))
    client.loop_start()
    return client


def main() -> int:
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    stop = threading.Event()
    signal.signal(signal.SIGTERM, lambda *_: stop.set())
    signal.signal(signal.SIGINT, lambda *_: stop.set())

    client = connect()
    announced: set[str] = set()
    try:
        while not stop.is_set():
            try:
                state = build_state(fetch_usage())
                for object_id, config in discovery_configs(state).items():
                    if object_id not in announced:
                        topic = f"{DISCOVERY_PREFIX}/sensor/{DEVICE_ID}/{object_id}/config"
                        client.publish(topic, json.dumps(config), retain=True).wait_for_publish(10)
                        announced.add(object_id)
                client.publish(STATE_TOPIC, json.dumps(state), retain=True).wait_for_publish(10)
                client.publish(AVAILABILITY_TOPIC, "online", retain=True)
                LOG.info("published %d buckets", len(state["buckets"]))
            except Exception:  # noqa: BLE001 - keep polling after any failure
                LOG.exception("poll failed")
                client.publish(AVAILABILITY_TOPIC, "offline", retain=True)
            stop.wait(POLL_SECONDS)
    finally:
        client.publish(AVAILABILITY_TOPIC, "offline", retain=True).wait_for_publish(5)
        client.loop_stop()
        client.disconnect()
    return 0


if __name__ == "__main__":
    sys.exit(main())
