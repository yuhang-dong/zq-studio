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

ROOT = Path(__file__).resolve().parents[1]
DIST = ROOT / "dist"
APP = DIST / "ZQStudio.app"
INFO = Path("Contents/Info.plist")


def verify(archive, metadata, live):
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
        for program in ("ZQStudio", "zqstudio-mcp", "zqstudio-worker"):
            subprocess.run(["lipo", binaries / program, "-verify_arch", "arm64"], check=True)
        command = [sys.executable, "-u", ROOT / "Scripts/verify-mcp.py", binaries / "zqstudio-mcp"]
        if live:
            command.append("--live")
        subprocess.run(command, cwd=temp, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tag", help="Reject a mismatched release tag, e.g. v0.1.0")
    parser.add_argument("--verify", type=Path, help="Check a previously built ZIP and its SHA-256 sidecar")
    parser.add_argument("--live", action="store_true", help="Run real inference using locally installed models")
    args = parser.parse_args()
    if not __debug__:
        parser.error("Run the release checks with Python assertions enabled")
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
        verify(archive, metadata, args.live)
    else:
        with tempfile.TemporaryDirectory(dir=DIST, prefix="package-") as temp:
            archive = Path(temp) / name
            subprocess.run(["ditto", "-c", "-k", "--norsrc", "--keepParent", APP, archive], check=True)
            verify(archive, metadata, args.live)
            digest = hashlib.sha256(archive.read_bytes()).hexdigest()
            sidecar = Path(temp) / (name + ".sha256")
            sidecar.write_text(f"{digest}  {name}\n")
            archive = archive.replace(DIST / name)
            sidecar.replace(DIST / sidecar.name)
    print(f"Verified {archive.name} ({archive.stat().st_size:,} bytes)")


if __name__ == "__main__":
    main()
