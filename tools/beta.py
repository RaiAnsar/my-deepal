#!/usr/bin/env python3
"""Check or publish My Deepal betas from a scanned snapshot. Defaults to check."""
import argparse
from dataclasses import dataclass
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import sys
import tempfile
import xml.etree.ElementTree as ET

sys.dont_write_bytecode = True
from beta_guard import Blocked, ROOTS, blob, digest, git, public_files, require, run, snapshot, source_files

REPO = "RaiAnsar/my-deepal"
URL = f"https://github.com/{REPO}"
ANDROID = "com.acefina.mydeepal.community"
SIGNER = "817591cae8a3c8b7f5718987b00d659817ccae77fa095ae1e22a915b502e3141"
AUTHOR = {"NAME": "Rai Ansar", "EMAIL": "35567562+RaiAnsar@users.noreply.github.com"}


@dataclass(frozen=True)
class Versions:
    android: int
    ios: int

    def tags(self, platform):
        tags = []
        if platform != "ios":
            tags.append(f"v1.0.0-beta.{self.android}")
        if platform != "android":
            tags.append(f"ios-v1.0-build.{self.ios}")
        return tags


def versions(read):
    doc = ET.fromstring(read("android/AndroidManifest.xml"))
    ns = "{http://schemas.android.com/apk/res/android}"
    number = doc.get(ns + "versionCode", "")
    require(doc.get("package") == ANDROID and re.fullmatch("[1-9][0-9]{0,8}", number)
            and doc.get(ns + "versionName") == f"1.0-beta{number}", "Android package or version mismatch")
    spec = read("ios/project.yml")
    pbx = read("ios/MyDeepal.xcodeproj/project.pbxproj")
    builds = re.findall(r'(?m)^\s*CURRENT_PROJECT_VERSION:\s*"?([1-9]\d*)"?\s*$', spec)
    require(len(builds) == 1 and set(re.findall(r"CURRENT_PROJECT_VERSION = (.*?);", pbx)) == set(builds)
            and re.findall(r'(?m)^\s*MARKETING_VERSION:\s*"([^"]+)"', spec) == ["1.0"]
            and set(re.findall(r"MARKETING_VERSION = (.*?);", pbx)) == {"1.0"},
            "iOS build or marketing version mismatch. Regenerate the Xcode project.")
    return Versions(int(number), int(builds[0]))


def refs(root):
    result = {}
    for line in git(root, "ls-remote", "--refs", "origin", "refs/heads/main", "refs/tags/*").splitlines():
        sha, ref = line.split()
        result[ref] = sha
    return result


def fetch_base(root):
    for args in [(), ("--push",)]:
        require(git(root, "remote", "get-url", *args, "--all", "origin") in
                (URL, URL + ".git", f"git@github.com:{REPO}.git"), "Unexpected GitHub origin")
    git(root, "fetch", "--no-tags", "--no-recurse-submodules", "origin",
        "refs/heads/main:refs/remotes/origin/main")
    return git(root, "rev-parse", "refs/remotes/origin/main")


def anchor(root):
    # A local publication from an uncommitted working copy is meaningful only
    # for this worktree and source baseline. Unrelated notes can change HEAD.
    baseline = git(root, "ls-tree", "HEAD", "--", *ROOTS)
    return "refs/worktree/my-deepal/" + digest(baseline.encode())


def ready(root, base, current, platform):
    # Never roll back public app changes from an old working copy. This Mac can
    # have a private branch with different ancestry from the publication branch.
    def app(rev):
        return git(root, "ls-tree", rev, "--", *ROOTS)
    known = ["HEAD", git(root, "merge-base", base, "HEAD")]
    previous_release = anchor(root)
    if git(root, "for-each-ref", "--format=%(refname)", previous_release) == previous_release:
        known.append(previous_release)
    require(app(base) in [app(rev) for rev in known],
            "Public source advanced. Reconcile the checkout first.")
    previous = versions(lambda f: git(root, "show", f"{base}:{f}"))
    remote = refs(root)
    for name, prefix, before, after in [
        ("android", "v1.0.0-beta.", previous.android, current.android),
        ("ios", "ios-v1.0-build.", previous.ios, current.ios),
    ]:
        if platform not in (name, "both"):
            require(after == before, f"Unexpected {name} version change")
            continue
        prefix = "refs/tags/" + prefix
        existing = [int(k[len(prefix):]) for k in remote if k.startswith(prefix) and k[len(prefix):].isdigit()]
        require(after > max([before] + existing), f"{name} version already published or not incremented")
    require(remote.get("refs/heads/main") == base, "Public main changed during preflight")


def verify_remote(root, sha, tags):
    remote = refs(root)
    main = remote.get("refs/heads/main")
    require(main and sha and all(remote.get("refs/tags/" + t) == sha for t in tags),
            "Remote release tags do not match the scanned commit")
    if main != sha:
        # A separate docs commit may land while the upload is being retried.
        require(fetch_base(root) == main and git(root, "merge-base", sha, main) == sha,
                "Tagged release is missing from public main")


def push(root, base, tree, tags):
    env = dict(os.environ)
    for role in ("AUTHOR", "COMMITTER"):
        for field, value in AUTHOR.items():
            env[f"GIT_{role}_{field}"] = value
    sha = git(root, "commit-tree", tree, "-p", base, "-m", "Publish My Deepal " + " and ".join(tags), env=env)
    require(git(root, "rev-parse", sha + "^") == base and git(root, "rev-parse", sha + "^{tree}") == tree,
            "Unexpected release commit")
    remote = refs(root)
    require(remote.get("refs/heads/main") == base and all("refs/tags/" + t not in remote for t in tags),
            "Main advanced or a tag already exists")
    git(root, "-c", "remote.origin.mirror=false", "push", "--no-follow-tags", "--atomic",
        "--recurse-submodules=no", "origin", f"{sha}:refs/heads/main",
        *(f"{sha}:refs/tags/{t}" for t in tags))
    verify_remote(root, sha, tags)
    git(root, "update-ref", anchor(root), sha)
    print(f"Verified {URL}/commit/{sha} and {', '.join(tags)}")
    return sha


def android_files(out, number):
    apk = out / "MyDeepal.apk"
    data = apk.read_bytes()
    require(0 < len(data) <= 100 * 1024 * 1024, "Unexpected APK size")
    require((out / "SHA256SUMS").read_bytes() == f"{digest(data)}  MyDeepal.apk\n".encode(), "APK checksum mismatch")
    sdk = Path(os.getenv("ANDROID_HOME") or os.getenv("ANDROID_SDK_ROOT") or Path.home() / "Library/Android/sdk")
    if not sdk.exists():
        sdk = sdk.parent
    tools = sdk / "build-tools" / os.getenv("BUILD_TOOLS", "36.1.0")
    info = run(out, tools / "aapt2", "dump", "badging", apk).decode()
    require(info.startswith(f"package: name='{ANDROID}' versionCode='{number}' versionName='1.0-beta{number}'"),
            "Unexpected APK identity")
    cert = run(out, tools / "apksigner", "verify", "--print-certs", apk).decode()
    require(re.findall(r"Signer #\d+ certificate SHA-256 digest: (\w+)", cert) == [SIGNER],
            "APK signing certificate mismatch")
    return {f: "sha256:" + digest((out / f).read_bytes()) for f in ("MyDeepal.apk", "SHA256SUMS")}


def build(root, src, out, current, platform):
    # Build outside the audited tree. The index, configs, sessions and signing files stay out.
    work = out / "build"
    shutil.copytree(src, work)
    if platform != "ios":
        run(work, "bash", "android/build.sh")
        for name in ("MyDeepal.apk", "SHA256SUMS"):
            shutil.copyfile(work / "android/build" / name, out / name)
        android_files(out, current.android)
    if platform != "android":
        archive = out / "MyDeepal.xcarchive"
        run(work / "ios", "xcodebuild", "-project", "MyDeepal.xcodeproj", "-scheme", "MyDeepal",
            "-configuration", "Release", "-destination", "generic/platform=iOS",
            "-derivedDataPath", root / "ios/.derived", "-archivePath", archive, "archive")
        bundle = archive / "Products/Applications/MyDeepal.app"
        for part, suffix in [(bundle, ""), (bundle / "PlugIns/MyDeepalWidgets.appex", ".widgets")]:
            meta = plistlib.loads((part / "Info.plist").read_bytes())
            require((meta["CFBundleIdentifier"], meta["CFBundleVersion"], meta["CFBundleShortVersionString"]) ==
                    ("com.acefina.mydeepal" + suffix, str(current.ios), "1.0"), "Archive version mismatch")


def gh(root, *args, data=None):
    return run(root, "gh", *args, data=data, env=dict(os.environ, GH_HOST="github.com", GH_PROMPT_DISABLED="1"))


def github_release(root, out, tag, sha, number, notes, tags):
    files = android_files(out, number)
    body = (f"[Download Android beta {number}]({URL}/releases/download/{tag}/MyDeepal.apk) · "
            f"[Browse source]({URL}/tree/{sha}) · [Source ZIP]({URL}/archive/{sha}.zip)\n\n"
            f"{notes.strip()}\n\nSHA-256 for MyDeepal.apk is \x60{files['MyDeepal.apk'][7:]}\x60.")
    endpoint = f"repos/{REPO}/releases"

    def lookup():
        pages = json.loads(gh(out, "api", "--paginate", "--slurp", endpoint + "?per_page=100"))
        records = [r for page in pages for r in page if r["tag_name"] == tag]
        require(len(records) <= 1, "More than one release for this tag")
        return records[0] if records else None

    def validate(record, complete):
        require(record and record["tag_name"] == tag and record["target_commitish"] == sha
                and record["prerelease"] and record["body"].strip().replace("\r\n", "\n") == body,
                "Unexpected release metadata")
        assets = {a["name"]: a["digest"] for a in record["assets"] if a["state"] == "uploaded"}
        require(len(assets) == len(record["assets"]) and assets.items() <= files.items()
                and (not complete or assets == files), "Release assets differ from signed build")
        return assets

    record = lookup()
    if record is None:
        gh(out, "release", "create", tag, "-R", REPO, "--verify-tag", "--target", sha, "--draft",
           "--prerelease", "--latest=false", "--title", f"My Deepal 1.0 beta {number}",
           "--notes-file", "-", data=body.encode())
        record = lookup()
    require(record is not None, "GitHub did not return the draft")
    present = validate(record, not record["draft"])
    if record["draft"]:
        missing = [f for f in files if f not in present]
        if missing:
            gh(out, "release", "upload", tag, "-R", REPO, *missing)
        path = f"{endpoint}/{record['id']}"
        validate(json.loads(gh(out, "api", path)), True)
        verify_remote(root, sha, tags)
        gh(out, "api", "-X", "PATCH", path, "-F", "draft=false", "-F", "prerelease=true", "-f", "make_latest=false")
    live = json.loads(gh(out, "api", f"{endpoint}/tags/{tag}"))
    validate(live, True)
    require(not live["draft"], "Release is still a draft")
    print(f"Verified {URL}/releases/tag/{tag}")


def verify_inputs(root, tree):
    expected = {name: oid for name, (_, oid) in public_files(root, tree).items() if name.split("/")[0] in ROOTS}
    require({name: blob(data) for name, data in source_files(root).items()} == expected,
            "Source changed during the build")


def receipt(out, tree, tags, notes):
    files = {}
    if tags[0].startswith("v"):
        files = {name: digest((out / name).read_bytes()) for name in ("MyDeepal.apk", "SHA256SUMS")}
    if tags[-1].startswith("ios-"):
        app = out / "MyDeepal.xcarchive/Products/Applications/MyDeepal.app"
        require((app / "Info.plist").is_file(), "Missing iOS archive")
        files.update({str(p.relative_to(app)): digest(p.read_bytes()) for p in app.rglob("*") if p.is_file()})
    return {"tree": tree, "tags": tags, "files": files, "notes": digest(notes.encode())}


def preview(tree, tags, notes):
    return digest(json.dumps([tree, tags, notes]).encode())


ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["check", "publish", "resume"], nargs="?", default="check")
    parser.add_argument("--platform", choices=["android", "ios", "both"], default="both")
    parser.add_argument("--out", type=Path, help="Fresh private directory outside the checkout for a release")
    parser.add_argument("--notes", type=Path, help="Plain text to publish with the Android APK")
    parser.add_argument("--reviewed", help="Exact preview ID printed by check")
    parser.add_argument("--asset-sha256", action="append", default=[], help="Changed artwork you have inspected")
    args = parser.parse_args()
    base = fetch_base(ROOT)
    notes = args.notes.read_text() if args.notes else ""
    if args.action != "check":
        require(args.out and not args.out.resolve().is_relative_to(ROOT), "Specify --out outside the checkout")
        out = args.out.resolve()
        require(args.platform == "ios" or notes.strip(), "Supply --notes for Android")
        if args.action == "resume":
            requested = versions(lambda f: (ROOT / f).read_text()).tags(args.platform)
            base = refs(ROOT).get("refs/tags/" + requested[0])
            verify_remote(ROOT, base, requested)
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        tree, src = snapshot(ROOT, base, work, notes, args.asset_sha256)
        current = versions(lambda f: (src / f).read_text())
        tags = current.tags(args.platform)
        reviewed = preview(tree, tags, notes)
        if args.action == "check":
            if tree != git(ROOT, "rev-parse", base + "^{tree}"):
                ready(ROOT, base, current, args.platform)
            print(f"Checked source only. Versions {', '.join(tags)}. No release requested.\nPreview ID {reviewed}")
            return
        if args.action == "publish":
            require(args.reviewed == reviewed, "Run check and supply its current preview ID in --reviewed")
            ready(ROOT, base, current, args.platform)
            out.mkdir(mode=0o700)
            build(ROOT, src, out, current, args.platform)
            verify_inputs(ROOT, tree)
            (out / "receipt.json").write_text(json.dumps(receipt(out, tree, tags, notes)))
            ready(ROOT, base, current, args.platform)
            sha = push(ROOT, base, tree, tags)
        else:
            sha = base
            require(json.loads((out / "receipt.json").read_text()) == receipt(out, tree, tags, notes),
                    "Build, source or notes differ from the original publication")
            require(git(ROOT, "rev-parse", sha + "^{tree}") == tree, "Source changed since push")
            verify_remote(ROOT, sha, tags)
            if git(ROOT, "ls-tree", sha, "--", *ROOTS) == git(ROOT, "ls-tree", "origin/main", "--", *ROOTS):
                git(ROOT, "update-ref", anchor(ROOT), sha)
        if args.platform != "ios":
            require(json.loads((out / "receipt.json").read_text()) == receipt(out, tree, tags, notes),
                    "Release build changed")
            github_release(ROOT, out, tags[0], sha, current.android, notes, tags)
        verify_remote(ROOT, sha, tags)
        if args.platform != "android":
            print("Use the verified MyDeepal.xcarchive for the existing TestFlight upload and group checks.")


if __name__ == "__main__":
    os.umask(0o077)
    try:
        main()
    except (Blocked, OSError, ValueError, KeyError, ET.ParseError) as e:
        sys.exit(str(e) if isinstance(e, Blocked) else f"Stopped safely ({type(e).__name__}). Check tools and inputs.")
