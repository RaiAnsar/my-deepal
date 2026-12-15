#!/usr/bin/env python3
"""Read-only dashboard for one already authorized Deepal Android head unit."""
import argparse
import datetime as dt
import ipaddress
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


def endpoint(value):
    host, separator, port = value.partition(":")
    try:
        ipaddress.IPv4Address(host)
    except ValueError:
        raise argparse.ArgumentTypeError("Use the head unit's IPv4 address and optional port.") from None
    if not separator:
        port = "5555"
    if not re.fullmatch(r"[0-9]{1,5}", port) or not 1 <= int(port) <= 65535:
        raise argparse.ArgumentTypeError("Specify a port from 1 through 65535.")
    return f"{host}:{int(port)}"


def run(adb, *args):
    try:
        result = subprocess.run([adb, *args], capture_output=True, timeout=12, check=False)
    except subprocess.TimeoutExpired:
        raise RuntimeError("Timed out waiting for ADB.") from None
    if result.returncode:
        raise RuntimeError(f"ADB returned exit code {result.returncode}.")
    return result.stdout.decode("utf-8", errors="replace").strip()


def select_device(devices, target):
    statuses = {}
    for line in devices.splitlines():
        columns = line.split()
        if len(columns) >= 2 and not line.startswith(("List of devices", "*")):
            statuses[columns[0]] = columns[1]
    if not target:
        if len(statuses) != 1:
            raise RuntimeError("Connect one head unit or select it with ADB_SERIAL. No device was read.")
        target = next(iter(statuses))
    status = statuses.get(target)
    if status != "device":
        reason = {"unauthorized": "not authorized", "offline": "offline"}.get(status, "not available")
        raise RuntimeError(f"The selected head unit is {reason}. Check its connection and authorization.")
    return target


def summarize_memory(text):
    mem = dict(re.findall(r"^(MemTotal|MemAvailable):\s+(\d+) kB", text, re.M))
    if len(mem) != 2:
        raise ValueError
    return f"{int(mem['MemAvailable']) // 1024} of {int(mem['MemTotal']) // 1024} MiB available"


def summarize_storage(text):
    parts = text.splitlines()[-1].split() if text else []
    if len(parts) < 6 or not parts[-3].isdigit() or not parts[-4].isdigit() or not parts[-5].isdigit():
        raise ValueError
    return f"{int(parts[-3]) / 1048576:.1f} of {int(parts[-5]) / 1048576:.1f} GiB free"


def display(text):
    sizes = re.findall(r"(?:Physical|Override) (?:density|size):\s*(\d+(?:x\d+)?)", text)
    if not sizes:
        raise ValueError
    return sizes[-1]


def property_value(text):
    if not text or len(text) > 160 or not text.isprintable():
        raise ValueError
    return text


# Fixed list of reads. Save only the selected fields, never a full property dump, logs,
# settings, installed apps, network addresses, serials or a picture of the dashboard.
READS = {
    "Model": (("getprop", "ro.product.model"), property_value),
    "Android": (("getprop", "ro.build.version.release"), property_value),
    "Build": (("getprop", "ro.build.display.id"), property_value),
    "Screen (px)": (("wm", "size"), display),
    "Density (dpi)": (("wm", "density"), display),
    "Memory": (("cat", "/proc/meminfo"), summarize_memory),
    "Data storage": (("df", "-k", "/data"), summarize_storage),
}


def collect(adb, serial):
    readings = {}
    failures = {}
    for key, (command, parse) in READS.items():
        try:
            readings[key] = parse(run(adb, "-s", serial, "shell", *command))
        except RuntimeError as error:
            failures[key] = str(error)
        except ValueError:
            failures[key] = "Reading unavailable."
    return readings, failures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("address", nargs="?", type=endpoint, help="known head unit IP[:port], default port 5555")
    parser.add_argument("--compare", type=Path, help="previous snapshot.json")
    parser.add_argument("--output", type=Path, default=Path("dumps"), help="parent folder for new snapshots")
    args = parser.parse_args()
    target = os.environ.get("ADB_SERIAL")
    if target and args.address and target != args.address:
        parser.error("ADB_SERIAL differs from the requested head unit.")
    baseline = {}
    if args.compare:
        previous = json.loads(args.compare.read_text(encoding="utf-8"))
        if not isinstance(previous, dict) or not isinstance(previous.get("readings"), dict):
            parser.error("The comparison file must be an earlier snapshot.json.")
        baseline = previous["readings"]
    adb = os.environ.get("ADB") or shutil.which("adb") or str(Path.home() / "Library/Android/platform-tools/adb")
    if args.address:
        run(adb, "connect", args.address)
        target = args.address
    serial = select_device(run(adb, "devices"), target)
    readings, failures = collect(adb, serial)
    if not readings:
        raise RuntimeError("All readings failed. Check the ADB connection and retry.")
    now = dt.datetime.now().astimezone()
    args.output.mkdir(mode=0o700, parents=True, exist_ok=True)
    folder = Path(tempfile.mkdtemp(prefix=now.strftime("%Y%m%d-%H%M%S-"), dir=args.output))
    report = {"at": now.isoformat(), "readings": readings, "unavailable": failures}
    (folder / "snapshot.json").write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    lines = [f"Head unit  {now.isoformat(timespec='seconds')}"]
    for key, value in readings.items():
        old = baseline.get(key)
        if isinstance(old, str) and old.isprintable() and len(old) <= 160 and old != value:
            value += f"  (was {old})"
        lines.append(f"{key:16} {value}")
    lines.extend(f"{key:16} {reason}" for key, reason in failures.items())
    summary = "\n".join(lines) + "\n"
    (folder / "SUMMARY.txt").write_text(summary, encoding="utf-8")
    print(summary + f"Saved to {folder}")
    return 2 if failures else 0


if __name__ == "__main__":
    os.umask(0o077)
    try:
        sys.exit(main())
    except (RuntimeError, OSError, ValueError) as exc:
        sys.exit(f"Snapshot failed. {exc}")
