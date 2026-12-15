import contextlib
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import snapshot


class SnapshotTests(unittest.TestCase):
    def test_no_guessing_or_fallback_to_phone(self):
        devices = "List of devices attached\nphone\tdevice\ncar\tunauthorized\n"
        for target in [None, "car", "missing"]:
            with self.assertRaises(RuntimeError):
                snapshot.select_device(devices, target)
        self.assertEqual(snapshot.select_device("car\tdevice\n", None), "car")
        with self.assertRaises(RuntimeError):
            snapshot.select_device("car\toffline\n", "car")

    def test_timeout_is_bounded(self):
        with patch("snapshot.subprocess.run", side_effect=subprocess.TimeoutExpired("adb", 12)) as run:
            with self.assertRaisesRegex(RuntimeError, "Timed out"):
                snapshot.run("adb", "devices")
            self.assertEqual(run.call_args.kwargs["timeout"], 12)

    def test_bad_target_never_connects(self):
        with patch.object(snapshot, "run") as run, contextlib.redirect_stderr(io.StringIO()):
            for bad in ["-x", "999.0.0.1", "10.0.0.1:65536", "10.0.0.1:0"]:
                with self.assertRaises(SystemExit), patch("sys.argv", ["snapshot", "--", bad]):
                    snapshot.main()
            run.assert_not_called()
        self.assertEqual(snapshot.endpoint("10.0.0.1:5578"), "10.0.0.1:5578")

    def test_reports_contain_only_selected_fields_and_can_compare(self):
        returned = {
            ("devices",): "List of devices attached\nphone\tdevice\nprivate-id\tdevice",
            ("getprop", "ro.product.model"): "Dashboard",
            ("getprop", "ro.build.version.release"): "13",
            ("getprop", "ro.build.display.id"): "BuildA",
            ("wm", "size"): "Physical size: 1920x1080\nOverride size: 1280x720",
            ("wm", "density"): "Physical density: 240",
            ("cat", "/proc/meminfo"): "MemTotal: 4096000 kB\nMemAvailable: 1024000 kB\nprivate-info",
            ("df", "-k", "/data"): "/dev/block 4194304 1048576 3145728 25% /data",
        }

        def mock_run(adb, *args):
            if args == ("devices",):
                return returned[args]
            self.assertEqual(args[:3], ("-s", "private-id", "shell"))
            return returned[args[3:]]

        with tempfile.TemporaryDirectory() as root, patch.dict(os.environ, ADB_SERIAL="private-id"), \
                patch.object(snapshot, "run", mock_run), contextlib.redirect_stdout(io.StringIO()):
            args = ["snapshot", "--output", root]
            with patch("sys.argv", args):
                self.assertEqual(snapshot.main(), 0)
            report = next(Path(root).glob("*/snapshot.json"))
            self.assertEqual(report.parent.stat().st_mode & 0o777, 0o700)
            data = report.read_text()
            self.assertNotIn("private", data)
            fields = json.loads(data)["readings"]
            self.assertEqual(fields["Memory"], "1000 of 4000 MiB available")
            self.assertEqual(fields["Screen (px)"], "1280x720")
            self.assertEqual(fields["Data storage"], "3.0 of 4.0 GiB free")
            returned[("getprop", "ro.build.display.id")] = "BuildB"
            returned[("wm", "density")] = "unavailable"
            with patch("sys.argv", args + ["--compare", str(report)]):
                self.assertEqual(snapshot.main(), 2)
            summaries = [file.read_text() for file in Path(root).glob("*/SUMMARY.txt")]
            self.assertEqual(len(summaries), 2)
            self.assertTrue(any("BuildB  (was BuildA)" in summary for summary in summaries))
            self.assertTrue(any("Reading unavailable" in summary for summary in summaries))


if __name__ == "__main__":
    unittest.main()
