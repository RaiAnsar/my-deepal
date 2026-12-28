"""Build a public beta tree without using the developer's branch or index for writes."""
import collections
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile


class Blocked(Exception):
    pass


def require(condition, message):
    if not condition:
        raise Blocked(message)


def run(cwd, *args, data=None, env=None):
    # Never forward arbitrary build, scanner or Git diagnostics to a public log.
    result = subprocess.run(args, cwd=cwd, input=data, capture_output=True, env=env)
    require(result.returncode == 0, f"{Path(args[0]).name} failed (exit {result.returncode})")
    return result.stdout


def git(root, *args, **kwargs):
    return run(root, "git", *args, **kwargs).decode().rstrip("\n")


def digest(data):
    return hashlib.sha256(data).hexdigest()


ROOTS = ("android", "ios", "service")
IMAGE = (".png", ".jpg", ".webp")
# Existing app files are already public. New source locations must match a known layout.
NEW = re.compile(
    r"android/(?:(?:src|test)/\w+\.java|res/(?:drawable|layout|xml)/\w+\.xml|res/drawable-nodpi/[\w-]+\.(?:jpg|png|webp))"
    r"|ios/(?:MyDeepal(?:/(?:App|Views|Intents))?|MyDeepalWidgets|Shared|Packages/DeepalKit/(?:Sources/DeepalKit|Tests/DeepalKitTests))/\w+\.swift"
    r"|ios/MyDeepal/Assets\.xcassets/[\w-]+\.(?:imageset|colorset|appiconset)/(?:Contents\.json|[\w-]+\.(?:png|jpg))"
    r"|service/(?:src/(?:deepal/)?|test/)[\w-]+\.(?:js|mjs)"
    r"|service/public/(?:s05/)?[\w-]+\.(?:js|css|html|png|webp|jpg)"
)
PRIVATE = re.compile(
    r"(?i)(?:^|[/._-])(?:secrets?|credentials?|sessions?|tokens?|dumps?|captures?|backup|private|"
    r"prod|debug[-_]log|xcuserdata|node_modules|build|\.env)(?:[/._-]|$)"
)
# Scan additions for user data even where a generic secret scanner has no matching rule.
PERSONAL = re.compile(
    r"(?i)\b[\w.+%-]+@[\w.-]+\.[a-z]{2,}\b"
    r"|(?<!\w)(?:\+\d{1,3}[ .()-]*|00\d{1,3}[ .()-]*|0(?=3\d{2}))\d(?:[ .()-]*\d){8,12}(?!\d)"
    r"|(?<!\d)(?:92|0)?3\d{9}(?!\d)"
    r"|\b(?=[A-HJ-NPR-Z0-9]{0,16}[A-HJ-NPR-Z])[A-HJ-NPR-Z0-9]{11}\d{6}\b"
    r"|\b(?:00008[0-9A-F]{3}-[0-9A-F]{16}|(?:[0-9A-F]{2}[:-]){5}[0-9A-F]{2}|MD-(?:[A-Z0-9]{4}-){2}[A-Z0-9]{4})\b"
    r"|/(?:Users|home|private/var|var/folders)/|[a-z]:\\Users\\"
    r"|(?:latitude|longitude|lat|lng|lon)['\"]?\s*[:=]\s*['\"]?-?\d{1,3}\.\d{3,}"
    r"|(?:vin|tuid|udid|imei|iccid|token|account_id|api[_-]?key|password|secret|pin|otp)"
    r"['\"]?\s*[:=]\s*(?:['\"\x60][^'\"\x60\r\n]{4,}['\"\x60]|(?=[a-z0-9_./+-]*\d)[a-z0-9_./+-]{4,})"
    r"|-----BEGIN [A-Z ]*PRIVATE KEY-----|https?://[^\s/@]+:[^\s/@]+@"
)
CONFIG_VALUE = re.compile(
    r"(?i)(?:password|token|secret|api[_-]?key|pin|otp)['\"]?\s*[:=]\s*[a-z0-9_./+-]{4,}"
)
IMAGE_FIELDS = set("""
    SourceFile ExifTool:ExifToolVersion System:Directory System:FileAccessDate System:FileInodeChangeDate
    System:FileModifyDate System:FileName System:FilePermissions System:FileSize
    File:FileType File:FileTypeExtension File:MIMEType File:ImageHeight File:ImageWidth File:BitsPerSample
    File:ColorComponents File:EncodingProcess File:ExifByteOrder File:YCbCrSubSampling
    Composite:ImageSize Composite:Megapixels ExifIFD:ColorSpace ExifIFD:ExifImageHeight ExifIFD:ExifImageWidth
    JFIF:JFIFVersion JFIF:ResolutionUnit JFIF:XResolution JFIF:YResolution
    PNG-pHYs:PixelUnits PNG-pHYs:PixelsPerUnitX PNG-pHYs:PixelsPerUnitY PNG:BackgroundColor PNG:BitDepth
    PNG:BlueX PNG:BlueY PNG:ColorType PNG:Compression PNG:Filter PNG:GreenX PNG:GreenY PNG:ImageHeight
    PNG:ImageWidth PNG:Interlace PNG:Palette PNG:RedX PNG:RedY PNG:SRGBRendering PNG:Transparency
    PNG:WhitePointX PNG:WhitePointY RIFF:AlphaCompression RIFF:AlphaFiltering RIFF:AlphaPreprocessing
    RIFF:HorizontalScale RIFF:ImageHeight RIFF:ImageWidth RIFF:VP8Version RIFF:VerticalScale RIFF:WebP_Flags
""".split())


def check_image(path):
    expected = {".png": {"PNG"}, ".jpg": {"JPEG"}, ".webp": {"WEBP", "Extended WEBP"}}
    tags = json.loads(run(path.parent, "exiftool", "-j", "-a", "-G1", "-all", "-u", str(path)))
    require(len(tags) == 1 and tags[0].get("File:FileType") in expected[path.suffix.lower()]
            and tags[0].keys() <= IMAGE_FIELDS, f"Unexpected image format or metadata in {path.name}")


# Only the exact public RSA encryption key declaration and localStorage name.
PUBLIC_LINES = {
    ("android/src/ControlProof.java", "fc6d020a7fdb16683bfa72fbc89f4faae7567d717a9aac78d350b7a87e14d835"),
    ("service/public/dashboard.js", "26af43bf555c0804612457f357d7658806b2f6112bd04081ad748dd55592288e"),
}


def local_values(root):
    values = set()
    token = root / "service/.prod-token"
    if token.exists():
        values.add(token.read_bytes().strip())
    for path in ("ios/Config/Secrets.xcconfig", "service/.dev.vars", "service/wrangler.jsonc"):
        file = root / path
        if file.exists():
            values.update(re.findall(
                rb'''(?im)^\s*["']?(?:account_id|\w*(?:token|secret|password|_key))["']?\s*[:=]\s*["']?([^\s"',]{8,})''',
                file.read_bytes()))
    return {v for v in values if len(v) >= 8}


def leaks(folder):
    # Isolate both config and suppressions from the candidate and user environment.
    with tempfile.TemporaryDirectory() as tmp:
        empty = Path(tmp) / ".gitleaksignore"
        empty.touch()
        config = Path(tmp) / "config.toml"
        config.write_text("[extend]\nuseDefault = true\n")
        proc = subprocess.run([
            "gitleaks", "dir", str(folder), "--ignore-gitleaks-allow", "--gitleaks-ignore-path", str(empty),
            "--config", str(config), "--redact=100", "--no-banner", "--no-color", "--report-format=json", "--report-path=-",
            "--exit-code=23", "--log-level=warn",
        ], cwd=tmp, env={"PATH": os.environ["PATH"], "HOME": tmp}, capture_output=True)
        require(proc.returncode in (0, 23) and not re.search(rb"\b(?:ERR|FTL)\b", proc.stderr),
                "Gitleaks could not complete")
        findings = json.loads(proc.stdout)
        require(isinstance(findings, list) and bool(findings) == (proc.returncode == 23), "Incomplete scan")
        for item in findings:
            path = Path(item["File"])
            if path.is_absolute():
                path = path.relative_to(folder)
            line = (folder / path).read_bytes().splitlines()[item["StartLine"] - 1]
            require(item["RuleID"] == "generic-api-key" and (str(path), digest(line)) in PUBLIC_LINES,
                    f"Gitleaks blocked {item['RuleID']} in {path}:{item['StartLine']}")


def check_text(name, data, previous=b""):
    require(b"\0" not in data, f"Unexpected binary in {name}")
    patterns = [PERSONAL]
    if not name.lower().endswith((".swift", ".java", ".js", ".mjs")):
        patterns.append(CONFIG_VALUE)

    def matches(line):
        for pattern in patterns:
            yield from pattern.findall(line)

    # Subtract only occurrences already present in this public file, including test fixtures.
    old = collections.Counter(hit for line in previous.decode().splitlines() for hit in matches(line))
    for line_no, line in enumerate(data.decode().splitlines(), 1):
        for hit in matches(line):
            old[hit] -= 1
            require(old[hit] >= 0, f"Possible private data in {name}:{line_no}")


def source_files(root):
    names = git(root, "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", *ROOTS)
    found = {}
    for name in names.split("\0"):
        if not name:
            continue
        path = root / name
        require(path.resolve() == path, "Symlinks cannot be published")
        if path.exists():
            require(path.is_file() and name not in found, "Invalid or conflicted source entry")
            found[name] = path.read_bytes()
    return found


def public_files(root, rev):
    files = {}
    for row in git(root, "ls-tree", "-rz", rev).split("\0"):
        if row:
            meta, name = row.split("\t", 1)
            mode, kind, oid = meta.split()
            require(kind == "blob" and mode in ("100644", "100755"), "Unsupported public tree entry")
            files[name] = (mode, oid)
    return files


def blob(data):
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


def prevent_rollback(root, base, changed, expected, public):
    if not changed:
        return
    # An unchanged HEAD or a previous successful push cannot vouch for files
    # restored by stash, a branch switch or an older copy of this directory.
    history = git(root, "log", "--format=", "--raw", "--no-renames", "--no-abbrev",
                  "--full-history", base, "--", *changed)
    for row in history.splitlines():
        if row.startswith(":"):
            meta, path = row.split("\t", 1)
            if path in expected:
                require(expected[path][1] != meta.split()[2],
                        f"Old public version of {path}. Reconcile or review this revert separately.")
    # Detect a stashed fix even when the operator edited a different hunk of
    # the old file. Overlapping edits are visible in the required preview.
    ancestor = public_files(root, git(root, "merge-base", "HEAD", base))
    for name in changed:
        if name not in public or name not in ancestor or name.endswith(IMAGE):
            continue
        before, shipped, candidate = ancestor[name][1], public[name][1], expected[name][1]
        if before != shipped:
            combined = git(root, "merge-file", "--object-id", "--ours", candidate, before, shipped)
            require(combined == candidate, f"Missing published changes in {name}. Reconcile before releasing.")


def snapshot(root, base, folder, notes="", approved=()):
    """Return the exact Git tree scanned. Only public main can be its parent."""
    root, folder = root.resolve(), folder.resolve()
    require(not folder.is_relative_to(root), "Use a private output directory outside the checkout")
    src = folder / "source"
    src.mkdir(parents=True)
    index = dict(os.environ, GIT_INDEX_FILE=str(folder / "index"))
    public = public_files(root, base)
    git(root, "read-tree", base, env=index)
    git(root, "checkout-index", "--all", f"--prefix={src}/", env=index)
    current = source_files(root)
    public_app = {n for n in public if n.split("/")[0] in ROOTS}
    removed = public_app - current.keys()
    # Missing files could mean an obsolete checkout, an ignored source file or accidental deletion.
    require(not removed, "Public source missing locally. Review deletions separately before publishing.")
    for name, data in current.items():
        require(name in public or (NEW.fullmatch(name) and not PRIVATE.search(name)),
                "Unexpected source path. Review untracked files in the app directories.")
        path = src / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    values = local_values(root)
    changed = []
    expected = dict(public)
    if notes:
        (folder / "release-notes.txt").write_text(notes)
    for name in sorted(set(public) | set(current) | ({"release-notes.txt"} if notes else set())):
        is_notes = name == "release-notes.txt"
        path = (folder if is_notes else src) / name
        data = path.read_bytes()
        require(not any(value in data for value in values), "Local credential found in candidate")
        mode, old = public.get(name, ("100644", None))
        if blob(data) == old:
            continue
        require(is_notes or name in current, "Public checkout changed unexpectedly")
        if name.lower().endswith(IMAGE):
            require(digest(data) in approved, f"Review changed artwork {name} before approving SHA-256 {digest(data)}")
            check_image(path)
        else:
            previous = run(root, "git", "cat-file", "blob", old) if old else b""
            check_text(name, data, previous)
        if not is_notes:
            changed.append(name)
            expected[name] = mode, blob(data)
    leaks(src)
    if notes:
        leaks(folder / "release-notes.txt")
    for name in changed:
        mode, oid = expected[name]
        require(git(root, "hash-object", "-w", "--stdin", data=current[name]) == oid, "Git blob mismatch")
        git(root, "update-index", "--add", "--cacheinfo", mode, oid, name, env=index)
    prevent_rollback(root, base, changed, expected, public)
    tree = git(root, "write-tree", env=index)
    require(public_files(root, tree) == expected, "Git tree differs from scan")
    for name in changed:
        print("M" if name in public else "A", name)
    print(f"Scanned {len(expected)} public files and {len(changed)} changes. Tree {tree}")
    return tree, src
