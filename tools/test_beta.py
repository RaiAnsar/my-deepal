"""Offline release regressions. Uses a disposable Git remote and a fake GitHub API."""
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import beta
import beta_guard as guard
from beta_guard import Blocked, git, snapshot


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        url = patch.object(beta, "URL", "local-test")
        url.start()
        self.addCleanup(url.stop)
        self.tmp = Path(tmp.name).resolve()
        self.root = self.tmp / "working"
        self.root.mkdir()
        git(self.tmp, "init", "-q", "--bare", "-b", "main", "remote")
        self.g("init", "-q", "-b", "main")
        self.g("config", "user.name", "Test")
        self.g("config", "user.email", "test@example.invalid")
        self.g("remote", "add", "origin", str(self.tmp / "remote"))
        self.put("README.md", "Published docs")
        self.put("service/.gitignore", ".prod-token\nwrangler.jsonc\n")
        self.put("service/src/index.mjs", "export default {}")
        self.bump(13, 25)
        self.g("add", ".")
        self.g("commit", "-qm", "public")
        self.g("push", "-q", "origin", "main")
        self.base = self.g("rev-parse", "HEAD")
        self.bump(14, 26)
        self.current = beta.Versions(14, 26)
        self.tags = ["v1.0.0-beta.14", "ios-v1.0-build.26"]

    def g(self, *args):
        return git(self.root, *args)

    def put(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def bump(self, a, i):
        self.put("android/AndroidManifest.xml",
                 f'<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="{beta.ANDROID}" '
                 f'android:versionCode="{a}" android:versionName="1.0-beta{a}"/>')
        self.put("ios/project.yml", f'CURRENT_PROJECT_VERSION: "{i}"\nMARKETING_VERSION: "1.0"\n')
        self.put("ios/MyDeepal.xcodeproj/project.pbxproj",
                 f"CURRENT_PROJECT_VERSION = {i};\nMARKETING_VERSION = 1.0;")

    def stage(self, **kw):
        return snapshot(self.root, self.base, Path(tempfile.mkdtemp(dir=self.tmp)), **kw)[0]

    def test_atomic_publish_excludes_private_history_and_preserves_index(self):
        self.put("private-notes.txt", "local only")
        self.g("add", "private-notes.txt")
        self.g("commit", "-qm", "private")
        self.put("README.md", "private notes")
        self.g("add", "README.md")
        self.put("android/src/Native.java", "class Native {}")
        self.put("service/src/index.mjs", "export default { updated: true }")
        self.put("service/.prod-token", "private-local-canary")
        self.put("service/wrangler.jsonc", "private")
        before = self.g("write-tree")
        tree = self.stage(notes="Sample public notes")
        beta.ready(self.root, self.base, self.current, "both")
        beta.verify_inputs(self.root, tree)
        sha = beta.push(self.root, self.base, tree, self.tags)
        beta.verify_remote(self.root, sha, self.tags)
        self.assertEqual(self.base, self.g("rev-parse", sha + "^"))
        self.assertEqual(before, self.g("write-tree"))
        self.assertEqual("Published docs", self.g("show", sha + ":README.md"))
        self.assertIn("updated", self.g("show", sha + ":service/src/index.mjs"))
        self.assertIn("class Native", self.g("show", sha + ":android/src/Native.java"))
        self.assertNotRegex(self.g("ls-tree", "-r", sha), r"private-notes|prod-token|wrangler.jsonc")
        self.assertTrue(self.g("show", "-s", "--format=%ae", sha).endswith("@users.noreply.github.com"))
        with self.assertRaises(Blocked):
            beta.push(self.root, self.base, tree, self.tags)

    def test_stashed_source_cannot_reverse_previous_beta(self):
        self.put("service/src/index.mjs", "export default { fixed: true }")
        self.base = beta.push(self.root, self.base, self.stage(), self.tags)
        self.bump(15, 27)
        beta.ready(self.root, self.base, beta.Versions(15, 27), "both")
        self.put("service/src/index.mjs", "export default {}")
        with self.assertRaisesRegex(Blocked, "Old public version"):
            self.stage()

    def test_stash_with_different_edit_does_not_hide_lost_fix(self):
        file = "service/src/index.mjs"
        self.put(file, "export default {}\n\n// end\n")
        self.g("commit", "-qm", "base", "--", file)
        self.g("push", "-q", "origin", "main")
        self.base = self.g("rev-parse", "HEAD")
        self.put(file, "export default { fixed: true }\n\n// end\n")
        self.base = beta.push(self.root, self.base, self.stage(), self.tags)
        self.put("README.md", "Private docs")
        self.g("commit", "-qm", "docs", "--", "README.md")
        self.bump(15, 27)
        beta.ready(self.root, self.base, beta.Versions(15, 27), "both")
        self.put(file, "export default {}\n\n// another edit\n")
        with self.assertRaisesRegex(Blocked, "Missing published changes"):
            self.stage()

    def test_preview_excludes_late_changes_and_unreviewed_notes(self):
        notes = self.tmp / "notes"
        notes.write_text("Public notes")
        tree = self.stage(notes=notes.read_text())
        reviewed = beta.preview(tree, self.tags, notes.read_text())
        args = ["beta.py", "publish", "--reviewed", reviewed, "--out", str(self.tmp / "out"), "--notes", str(notes)]
        with patch.object(beta, "ROOT", self.root), patch("beta.fetch_base", return_value=self.base), \
                patch("sys.argv", args), patch("beta.build") as build:
            notes.write_text("Changed notes")
            with self.assertRaisesRegex(Blocked, "preview ID"):
                beta.main()
            notes.write_text("Public notes")
            self.put("service/src/scratch.js", "temporary notes")
            with self.assertRaisesRegex(Blocked, "preview ID"):
                beta.main()
            build.assert_not_called()
        self.assertEqual(beta.refs(self.root), {"refs/heads/main": self.base})

    def test_local_committed_source_and_remote_docs_can_both_ship(self):
        previous = self.base
        self.put("README.md", "Remote docs")
        self.g("commit", "-qm", "docs", "--", "README.md")
        self.g("push", "-q", "origin", "main")
        self.base = self.g("rev-parse", "HEAD")
        self.g("switch", "-q", "--detach", previous)
        self.put("service/src/index.mjs", "export default { newFeature: true }")
        self.g("commit", "-qm", "feature", "--", "service/src/index.mjs")
        tree = self.stage()
        beta.ready(self.root, self.base, self.current, "both")
        self.assertEqual(self.g("show", tree + ":README.md"), "Remote docs")
        self.assertIn("newFeature", self.g("show", tree + ":service/src/index.mjs"))

    def test_remote_docs_commit_still_contains_release(self):
        sha = beta.push(self.root, self.base, self.stage(), self.tags)
        self.bump(13, 25)
        self.g("switch", "-q", "--detach", sha)
        self.put("README.md", "Docs after release")
        self.g("commit", "-qm", "docs", "--", "README.md")
        self.g("push", "-q", "origin", "HEAD:main")
        with patch("beta.fetch_base", return_value=self.g("rev-parse", "HEAD")):
            beta.verify_remote(self.root, sha, self.tags)
            with self.assertRaises(Blocked):
                beta.verify_remote(self.root, self.base, self.tags)

    def test_artwork_only_accepts_structural_metadata(self):
        fields = {"File:FileType": "JPEG", "File:ImageWidth": 200}
        path = self.tmp / "vehicle.jpg"
        with patch("beta_guard.run", return_value=json.dumps([fields])):
            guard.check_image(path)
        for tag in ["IFD0:Artist", "ExifIFD:UserComment", "ExifIFD:OwnerName", "PNG:Comment", "GPS:Latitude"]:
            with patch("beta_guard.run", return_value=json.dumps([{**fields, tag: "sensitive"}])):
                with self.assertRaises(Blocked):
                    guard.check_image(path)

    def test_source_identifiers_and_literal_secrets(self):
        guard.check_text("File.swift", b"func unlock(pin: String)\nconst vin = vehicle.vin\n"
                         b"self.password = password\nsessionToken = response.token")
        for key, value in [("pin", '"1234"'), ("otp", "123456"), ("db_password", '"dummy"'),
                           ('"user_pin"', '"1234"'), ("password", "example9"), ("accountPassword", '"dummy"')]:
            with self.assertRaises(Blocked):
                guard.check_text("File.swift", f"{key}: {value}".encode())
        for path in ("settings.env", "android/build.sh", "notes.md", ".env.local", "release-notes.txt"):
            for key in ("APP_TOKEN", "export PASSWORD"):
                with self.assertRaises(Blocked):
                    guard.check_text(path, (key + "=privateValue").encode())

    @unittest.skipUnless(shutil.which("exiftool"), "needs ExifTool")
    def test_actual_webp(self):
        guard.check_image(Path(__file__).resolve().parents[1] / "service/public/studio-seat.webp")

    def test_conflicting_tag_and_remote_rejection_never_move_main(self):
        tree = self.stage()
        self.g("push", "origin", "HEAD:refs/tags/" + self.tags[1])
        with self.assertRaises(Blocked):
            beta.push(self.root, self.base, tree, self.tags)
        hook = self.tmp / "remote/hooks/update"
        hook.write_text('#!/bin/sh\ntest "$1" = refs/heads/main\n')
        hook.chmod(0o700)
        with self.assertRaises(Blocked):
            beta.push(self.root, self.base, tree, self.tags[:1])
        self.assertEqual(beta.refs(self.root), {"refs/heads/main": self.base, "refs/tags/" + self.tags[1]: self.base})

    def test_stale_versions_and_mismatched_ios_project(self):
        for pair in [(13, 26), (14, 24)]:
            with self.assertRaises(Blocked):
                beta.ready(self.root, self.base, beta.Versions(*pair), "both")
        self.assertEqual(self.current.tags("both"), self.tags)
        self.assertEqual(self.current.tags("ios"), self.tags[1:])
        self.assertEqual(self.current.tags("android"), self.tags[:1])
        self.put("ios/project.yml", 'CURRENT_PROJECT_VERSION: "28"')
        with self.assertRaises(Blocked):
            beta.versions(lambda f: (self.root / f).read_text())

    def test_no_fallback_if_scanner_missing_or_fails(self):
        for result in (2, 23):
            with patch("beta_guard.subprocess.run", return_value=subprocess.CompletedProcess([], result, b"[]", b"")):
                with self.assertRaises(Blocked):
                    guard.leaks(self.root)

    def test_secrets_and_identifiers_blocked_without_echo(self):
        value = "private-local-canary"
        self.put("service/.prod-token", value)
        for data in [value, "user" + "@personal.example", "+" + "92" + "3" + "0" * 9, "MD-" + "AB23-" * 2 + "CDEF",
                     "TESTVIN".replace("I", "1") + "ABCD123456", "lat" + "itude=33.54321",
                     "gh" + "p_" + "aB3k91ZxQ" * 4 + " // gitleaks:allow"]:
            with self.subTest(size=len(data)):
                self.put("service/src/index.mjs", "export default '" + data + "'")
                with self.assertRaises(Blocked) as exc:
                    self.stage()
                self.assertNotIn(data, str(exc.exception))
        self.put("service/src/index.mjs", "export default {}")
        with self.assertRaises(Blocked):
            self.stage(notes="Contact " + "someone" + "@personal.example")
        self.assertEqual(beta.refs(self.root), {"refs/heads/main": self.base})

    def test_public_source_drift_blocks_stale_checkout(self):
        # Another maintainer published a Worker fix while this beta was being prepared.
        old = self.g("rev-parse", "HEAD")
        self.put("service/src/index.mjs", "export default {upstream: true}")
        self.g("commit", "-qm", "new public Worker", "--", "service/src/index.mjs")
        self.g("push", "-q", "origin", "main")
        advanced = self.g("rev-parse", "HEAD")
        self.g("switch", "-q", "--detach", old)
        with self.assertRaisesRegex(Blocked, "Public source advanced"):
            beta.ready(self.root, advanced, self.current, "both")
        self.assertEqual(beta.refs(self.root)["refs/heads/main"], advanced)

    def test_build_receipt_binds_apk_and_notes_to_source(self):
        self.put("MyDeepal.apk", "apk1")
        self.put("SHA256SUMS", "sum")
        def receipt():
            return beta.receipt(self.root, "tree", self.tags[:1], "notes")
        first = receipt()
        self.assertNotEqual(first, beta.receipt(self.root, "tree", self.tags[:1], "different notes"))
        self.put("MyDeepal.apk", "apk2")
        self.assertNotEqual(first, receipt())

    def test_unselected_platform_cannot_silently_change_version(self):
        beta.ready(self.root, self.base, beta.Versions(13, 26), "ios")
        beta.ready(self.root, self.base, beta.Versions(14, 25), "android")
        for platform in ["ios", "android"]:
            with self.assertRaises(Blocked):
                beta.ready(self.root, self.base, self.current, platform)

    def test_unsafe_files_and_source_drift(self):
        tree = self.stage()
        for name in ["service/src/private.mjs", "ios/Fixtures/log.json", "android/upload.jks",
                     "android/res/drawable-nodpi/portrait.png"]:
            self.put(name, "sample")
            with self.assertRaises(Blocked):
                self.stage()
            (self.root / name).unlink()
        path = self.root / "service/src/index.mjs"
        path.unlink()
        with self.assertRaises(Blocked):
            self.stage()
        path.symlink_to(self.root / "README.md")
        with self.assertRaises(Blocked):
            self.stage()
        path.unlink()
        path.write_text("drift")
        with self.assertRaises(Blocked):
            beta.verify_inputs(self.root, tree)

    def test_release_requires_remote_tags_and_verified_assets(self):
        sha = beta.push(self.root, self.base, self.stage(), self.tags)
        files = {"MyDeepal.apk": "sha256:apk", "SHA256SUMS": "sha256:sum"}
        tag = self.tags[0]
        drafts = []

        def github(cwd, *args, data=None):
            if "--paginate" in args:
                return json.dumps([drafts])
            if args[:2] == ("release", "create"):
                self.assertIn("--verify-tag", args)
                self.assertEqual(args[args.index("--target") + 1], sha)
                drafts.append(dict(tag_name=tag, target_commitish=sha, id=1, draft=True,
                                   prerelease=True, body=data.decode(), assets=[]))
            elif args[:2] == ("release", "upload"):
                drafts[0]["assets"] = [dict(name=k, digest="corrupt", state="uploaded") for k in files]
            elif "PATCH" in args:
                drafts[0]["draft"] = False
            return json.dumps(drafts[0])

        def publish():
            beta.github_release(self.root, self.tmp, tag, sha, 14, "Release notes", self.tags)

        with patch("beta.android_files", return_value=files), patch("beta.gh", side_effect=github):
            with self.assertRaises(Blocked):
                publish()
            self.assertTrue(drafts[0]["draft"])
            for asset in drafts[0]["assets"]:
                asset["digest"] = files[asset["name"]]
            publish()
            publish()
            self.assertEqual(len(drafts), 1)
            self.assertFalse(drafts[0]["draft"])


if __name__ == "__main__":
    unittest.main()
