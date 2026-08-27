import os
import shutil
import tempfile
import time
from datetime import datetime, timezone
from zipfile import BadZipFile

import numpy as np
from openpyxl import Workbook, load_workbook
from sklearn.linear_model import LinearRegression
from sklearn.metrics import mean_absolute_error, r2_score


METRICS_XLSX = os.getenv("METRICS_XLSX", "/data/healthcare_metrics.xlsx")
TRAIN_INTERVAL_SEC = int(os.getenv("TRAIN_INTERVAL_SEC", "30"))
MIN_ROWS = int(os.getenv("MIN_ROWS", "10"))


def now_iso() -> str:
    return datetime.now(tz=timezone.utc).isoformat()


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
                    print(f"[ml] could not quarantine corrupt workbook: {exc}")
            print(f"[ml] corrupt xlsx; moved to {backup}; waiting for cloud to recreate")
            return None
    else:
        wb = Workbook()
        wb.save(path)
        wb = load_workbook(path)
    return wb


def save_workbook_atomic(wb, path: str) -> None:
    """Same strategy as cloud_processor: avoid os.replace from same mount on Docker Desktop Windows."""
    directory = os.path.dirname(path) or "."
    os.makedirs(directory, exist_ok=True)
    fd, tpath = tempfile.mkstemp(suffix=".xlsx", prefix="hcml_", dir="/tmp")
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


def ensure_training_sheet(wb):
    if "ml_training" not in wb.sheetnames:
        ws = wb.create_sheet("ml_training")
        ws.append([
            "trained_at_utc",
            "sample_count",
            "feature_count",
            "target_name",
            "r2_score",
            "mae",
            "coef_avg_risk_score",
            "coef_avg_heart_rate",
            "coef_avg_spo2",
            "coef_avg_systolic_bp",
            "coef_throughput_events_per_sec",
            "coef_alert_ratio_percent",
        ])
    return wb["ml_training"]


def load_training_data(wb):
    if "metrics_v2" not in wb.sheetnames:
        return None, None
    ws = wb["metrics_v2"]
    rows = list(ws.iter_rows(values_only=True))
    if len(rows) <= 1:
        return None, None

    header = [str(h) for h in rows[0]]
    data = rows[1:]

    # Features from cloud analytics output.
    feature_cols = [
        "avg_risk_score",
        "avg_heart_rate",
        "avg_spo2",
        "avg_systolic_bp",
        "throughput_events_per_sec",
        "alert_ratio_percent",
    ]
    target_col = "high_risk_count"

    idx = {name: header.index(name) for name in feature_cols + [target_col]}

    X = []
    y = []
    for row in data:
        try:
            X.append([
                float(row[idx["avg_risk_score"]]),
                float(row[idx["avg_heart_rate"]]),
                float(row[idx["avg_spo2"]]),
                float(row[idx["avg_systolic_bp"]]),
                float(row[idx["throughput_events_per_sec"]]),
                float(row[idx["alert_ratio_percent"]]),
            ])
            y.append(float(row[idx[target_col]]))
        except Exception:
            continue

    if len(X) < MIN_ROWS:
        return None, None
    return np.array(X), np.array(y)


def train_once():
    wb = ensure_workbook(METRICS_XLSX)
    if wb is None:
        return
    X, y = load_training_data(wb)
    if X is None:
        print("[ml] not enough data yet; skipping")
        return

    model = LinearRegression()
    model.fit(X, y)
    pred = model.predict(X)
    r2 = float(r2_score(y, pred))
    mae = float(mean_absolute_error(y, pred))

    ws = ensure_training_sheet(wb)
    ws.append([
        now_iso(),
        int(X.shape[0]),
        int(X.shape[1]),
        "high_risk_count",
        round(r2, 4),
        round(mae, 4),
        round(float(model.coef_[0]), 6),
        round(float(model.coef_[1]), 6),
        round(float(model.coef_[2]), 6),
        round(float(model.coef_[3]), 6),
        round(float(model.coef_[4]), 6),
        round(float(model.coef_[5]), 6),
    ])
    save_workbook_atomic(wb, METRICS_XLSX)
    print(f"[ml] trained with {X.shape[0]} rows, r2={r2:.4f}, mae={mae:.4f}")


def main():
    print("[ml] trainer started")
    while True:
        try:
            train_once()
        except Exception as exc:
            print(f"[ml] warning: {exc}")
        time.sleep(TRAIN_INTERVAL_SEC)


if __name__ == "__main__":
    main()
