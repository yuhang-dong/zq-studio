#!/usr/bin/env python3
"""Submit a local ZQStudio build with Xcode's automatic Developer ID signing.

Signing happens on the maintainer's Mac. No certificate or Apple password is
exported to a repository or a CI job. Keep the archive for the export step.
"""
import argparse
import datetime
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile

from swift_runtime import PROGRAMS, validate_runtime

ROOT = Path(__file__).resolve().parents[1]
ARCHIVES = ROOT / "dist/archives"


def run(*args):
    subprocess.run(args, check=True)


def development_identity(requested):
    identities = subprocess.check_output(["security", "find-identity", "-v", "-p", "codesigning"], text=True)
    available = re.findall(r'([A-F0-9]{40}) "Apple Development:', identities)
    if requested and requested.upper() in available:
        return requested.upper()
    if not requested and len(available) == 1:
        return available[0]
    raise SystemExit("Specify --identity with a valid Apple Development identity hash for this team.")


def archive_for_submission(source, team, identity):
    original = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())
    if source.name != "ZQStudio.app" or plistlib.loads((source / "Contents/Info.plist").read_bytes()) != original:
        raise SystemExit("The app does not match this source version.")
    run("codesign", "--verify", "--strict", "--deep", source)
    ARCHIVES.mkdir(parents=True, exist_ok=True)
    folder = Path(tempfile.mkdtemp(prefix="ZQStudio-", dir=ARCHIVES))
    archive = folder / "ZQStudio.xcarchive"
    app = archive / "Products/Applications/ZQStudio.app"
    app.parent.mkdir(parents=True)
    run("ditto", source, app)
    main_id = original["CFBundleIdentifier"]
    executables = app / "Contents/MacOS"
    if any(path.is_symlink() for path in app.rglob("*")) or {f.name for f in executables.iterdir()} != set(PROGRAMS):
        raise SystemExit("Unexpected links or executables in the application bundle.")
    nested = validate_runtime(app) + [executables / name for name in PROGRAMS if name != "ZQStudio"]
    for target in [*nested, app]:
        identifier = main_id if target == app else "studio.zq." + target.name
        run("codesign", "--force", "--sign", identity, "--options", "runtime", "--timestamp=none",
            "--identifier", identifier, target)
        details = subprocess.run(["codesign", "--display", "-vvv", target], check=True,
                                 stderr=subprocess.PIPE, text=True).stderr.splitlines()
        if f"TeamIdentifier={team}" not in details:
            raise SystemExit("Selected development certificate belongs to another team.")
    run("codesign", "--verify", "--strict", "--deep", app)
    metadata = {
        "ArchiveVersion": 2, "Name": "ZQStudio", "SchemeName": "ZQStudio",
        "CreationDate": datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None),
        "ApplicationProperties": {
            "ApplicationPath": "Applications/ZQStudio.app",
            "Architectures": ["arm64"],
            "CFBundleIdentifier": main_id,
            "CFBundleShortVersionString": original["CFBundleShortVersionString"],
            "CFBundleVersion": original["CFBundleVersion"],
            "SigningIdentity": next(line[10:] for line in details if line.startswith("Authority=")),
            "Team": team,
            "IconPaths": ["Applications/ZQStudio.app/Contents/Resources/ZQStudio.icns"],
        }
    }
    (archive / "Info.plist").write_bytes(plistlib.dumps(metadata))
    return archive


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)
    submit = subparsers.add_parser("submit", help="Sign with Developer ID and submit to Apple")
    submit.add_argument("--team", default=os.getenv("APPLE_TEAM_ID"))
    submit.add_argument("--identity", help="Apple Development identity hash when several are installed")
    submit.add_argument("--app", type=Path, default=ROOT / "dist/ZQStudio.app")
    export = subparsers.add_parser("export", help="Collect a previously submitted notarized archive")
    export.add_argument("archive", type=Path)
    export.add_argument("--live", action="store_true", help="Also test both local Qwen models on the signed ZIP")
    args = parser.parse_args()
    if args.command == "submit":
        if not args.team or not re.fullmatch(r"[A-Z0-9]{10}", args.team):
            parser.error("Supply the team identifier via --team or APPLE_TEAM_ID.")
        archive = archive_for_submission(args.app.resolve(strict=True), args.team, development_identity(args.identity))
        options = archive.parent / "ExportOptions.plist"
        options.write_bytes(plistlib.dumps(dict(method="developer-id", destination="upload",
                                                teamID=args.team, signingStyle="automatic", stripSwiftSymbols=False)))
        print(f"Archive: {archive}", flush=True)
        run("xcodebuild", "-exportArchive", "-archivePath", archive, "-exportPath", archive.parent / "submission",
            "-exportOptionsPlist", options, "-allowProvisioningUpdates")
        print("Submitted for notarization. Run the export step with this archive after Apple accepts it.")
    else:
        archive = args.archive.resolve(strict=True)
        if archive.suffix != ".xcarchive":
            parser.error("Expected the .xcarchive from the submit step.")
        team = plistlib.loads((archive / "Info.plist").read_bytes())["ApplicationProperties"]["Team"]
        with tempfile.TemporaryDirectory(dir=archive.parent, prefix="export-") as temp:
            output = Path(temp) / "signed"
            run("xcodebuild", "-exportNotarizedApp", "-archivePath", archive, "-exportPath", output)
            run(sys.executable, ROOT / "Scripts/package-release.py", "--app", output / "ZQStudio.app",
                "--distribution-team", team, *(["--live"] if args.live else []))


if __name__ == "__main__":
    main()
