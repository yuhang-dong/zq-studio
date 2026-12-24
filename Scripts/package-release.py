#!/usr/bin/env python3
"""Package a native arm64 app and test the exact contents of the resulting ZIP."""
import argparse
import hashlib
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import sys
import tempfile
import zipfile

from swift_runtime import PROGRAMS, validate_runtime

ROOT = Path(__file__).resolve().parents[1]
DIST = ROOT / "dist"
APP = DIST / "ZQStudio.app"
INFO = Path("Contents/Info.plist")


def check_distribution(app, team, libraries):
    """Reject a development signature, missing timestamp or unstapled download."""
    helpers = [app / "Contents/MacOS" / name for name in PROGRAMS if name != "ZQStudio"]
    for item in [app, *helpers, *libraries]:
        details = subprocess.run(["codesign", "-dvvv", item], stderr=subprocess.PIPE, text=True, check=True)
        lines = details.stderr.splitlines()
        if (f"TeamIdentifier={team}" not in lines or (item not in libraries and not any("(runtime)" in s for s in lines))
                or not any(s.startswith("Authority=Developer ID Application:") for s in lines)
                or not any(s.startswith("Timestamp=") for s in lines)):
            raise ValueError(f"Invalid Developer ID, team, hardened runtime or timestamp on {item.name}")
    subprocess.run(["xcrun", "stapler", "validate", app], check=True)
    subprocess.run(["syspolicy_check", "distribution", app], check=True)
    subprocess.run(["spctl", "--assess", "--type", "execute", "--verbose=2", app], check=True)


def verify(archive, metadata, live, distribution_team):
    with zipfile.ZipFile(archive) as z:
        for entry in z.infolist():
            path = Path(entry.filename)
            if entry.filename == "ZQStudio.app/":
                continue
            if stat.S_ISLNK(entry.external_attr >> 16):
                raise ValueError(f"Unexpected symbolic link {entry.filename!r}")
            if path.parts[:2] != ("ZQStudio.app", "Contents") or ".." in path.parts:
                raise ValueError(f"Unexpected ZIP entry {entry.filename!r}")
            if path.suffix.lower() in {".safetensors", ".gguf", ".wav", ".sqlite3", ".env"}:
                raise ValueError(f"Unexpected private data or model in {path}")
    with tempfile.TemporaryDirectory(prefix="ZQStudio release ") as temp:
        subprocess.run(["ditto", "-x", "-k", archive, temp], check=True)
        app = Path(temp) / "ZQStudio.app"
        subprocess.run(["codesign", "--verify", "--deep", "--strict", "--verbose=2", app], check=True)
        if metadata != plistlib.loads((app / INFO).read_bytes()):
            raise ValueError("Info.plist does not match the tagged source")
        libraries = validate_runtime(app)
        if distribution_team:
            check_distribution(app, distribution_team, libraries)
        resources = app / "Contents/Resources"
        for name in ("ZQStudio.icns", "ZQMark.png", "mlx.metallib"):
            if not (resources / name).stat().st_size:
                raise ValueError(f"Missing packaged resource {name}")
        for code in metadata["CFBundleLocalizations"]:
            table = Path(f"{code}.lproj/Localizable.strings")
            source = ROOT / "Sources/ZQCore/Resources" / table
            if source.read_bytes() != (resources / table).read_bytes():
                raise ValueError(f"Packaged translations differ from the {code} source")
        binaries = app / "Contents/MacOS"
        for program in PROGRAMS:
            subprocess.run(["lipo", binaries / program, "-verify_arch", "arm64"], check=True)
        # The worker must reach its own usage check on a machine without models.
        # A dyld failure can otherwise escape the offline tests of the MCP server.
        worker = subprocess.run([binaries / "zqstudio-worker"], cwd=temp, timeout=15)
        if worker.returncode != 64:
            raise RuntimeError(f"Expected worker usage error 64 without a job ID, got {worker.returncode}")
        command = [sys.executable, "-u", ROOT / "Scripts/verify-mcp.py", binaries / "zqstudio-mcp"]
        if live:
            command.append("--live")
        subprocess.run(command, cwd=temp, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tag", help="Reject a mismatched release tag, e.g. v0.1.0")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--verify", type=Path, help="Check a previously built ZIP and its SHA-256 sidecar")
    mode.add_argument("--app", type=Path, help="Package the exported, notarized ZQStudio.app")
    parser.add_argument("--distribution-team", help="Require this Developer ID team, a ticket and Gatekeeper acceptance")
    parser.add_argument("--live", action="store_true", help="Run real inference using locally installed models")
    args = parser.parse_args()
    if not __debug__:
        parser.error("Run the release checks with Python assertions enabled")
    if args.app and not args.distribution_team:
        parser.error("Use --distribution-team when packaging an exported app.")
    if args.distribution_team and not re.fullmatch(r"[A-Z0-9]{10}", args.distribution_team):
        parser.error("Invalid Developer ID team.")
    metadata = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())
    version = metadata["CFBundleShortVersionString"]
    if not re.fullmatch(r"\d+\.\d+\.\d+", version) or (args.tag and args.tag != f"v{version}"):
        parser.error(f"Expected tag v{version}, received {args.tag!r}")
    name = f"ZQStudio-{version}-macos-arm64.zip"
    if args.verify:
        archive = args.verify.resolve(strict=True)
        expected = archive.with_name(archive.name + ".sha256").read_text()
        if archive.name != name or f"{hashlib.sha256(archive.read_bytes()).hexdigest()}  {name}\n" != expected:
            raise ValueError("Wrong archive name or SHA-256 digest")
        verify(archive, metadata, args.live, args.distribution_team)
    else:
        output = DIST / ("notarized" if args.distribution_team else "development")
        output.mkdir(exist_ok=True, parents=True)
        with tempfile.TemporaryDirectory(dir=output, prefix="package-") as temp:
            archive = Path(temp) / name
            source = args.app or APP
            subprocess.run(["ditto", "-c", "-k", "--norsrc", "--keepParent", source, archive], check=True)
            verify(archive, metadata, args.live, args.distribution_team)
            digest = hashlib.sha256(archive.read_bytes()).hexdigest()
            sidecar = Path(temp) / (name + ".sha256")
            sidecar.write_text(f"{digest}  {name}\n")
            archive = archive.replace(output / name)
            sidecar.replace(output / sidecar.name)
    print(f"Verified {archive.name} ({archive.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
