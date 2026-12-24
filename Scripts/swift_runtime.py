"""Keep bundle runtime dependencies independent of the build machine's Xcode."""
from pathlib import Path
import argparse
import re
import subprocess

FRAMEWORKS = "@executable_path/../Frameworks"
PROGRAMS = ("ZQStudio", "zqstudio-mcp", "zqstudio-worker")


def runpaths(binary):
    commands = subprocess.check_output(["otool", "-arch", "arm64", "-l", binary], text=True)
    return re.findall(r"^\s*path (.+?) \(offset \d+\)$", commands, re.MULTILINE)


def required_libraries(binary):
    listing = subprocess.check_output(["otool", "-arch", "arm64", "-L", binary], text=True)
    for line in listing.splitlines()[1:]:
        name = line.strip().partition(" (compatibility version")[0]
        if not name or name.startswith(("/System/Library/", "/usr/lib/")):
            continue
        if not re.fullmatch(r"@rpath/libswift[\w.]+\.dylib", name):
            raise ValueError(f"{binary.name} links to an unexpected non-system library: {name}")
        yield Path(name).name


def validate_runtime(app):
    """Require local resolution of even weak Swift references on the minimum OS."""
    directory = app / "Contents/Frameworks"
    binaries = [app / "Contents/MacOS" / name for name in PROGRAMS]
    libraries = sorted(directory.iterdir()) if directory.exists() else []
    for library in libraries:
        if (not library.is_file() or library.is_symlink()
                or not re.fullmatch(r"libswift[\w.]+\.dylib", library.name)):
            raise ValueError(f"Unexpected code in Frameworks: {library.name}")
        subprocess.run(["lipo", library, "-verify_arch", "arm64"], check=True)
    required = set()
    for binary in binaries + libraries:
        names = set(required_libraries(binary))
        required.update(names)
        paths = runpaths(binary)
        if names and FRAMEWORKS not in paths:
            raise ValueError(f"{binary.name} cannot load {sorted(names)} from the app's Frameworks")
        for path in paths:
            if path not in ("/usr/lib/swift", "@loader_path", FRAMEWORKS):
                raise ValueError(f"{binary.name} contains a non-portable runpath: {path}")
    actual = {library.name for library in libraries}
    if actual != required:
        raise ValueError(f"Missing runtime libraries: {sorted(required-actual)}. Unexpected: {sorted(actual-required)}")
    return libraries


def embed_runtime(app):
    """Run on a staging bundle, before signing helpers and their enclosing app."""
    mac = app / "Contents/MacOS"
    directory = app / "Contents/Frameworks"
    directory.mkdir()
    subprocess.run(["xcrun", "swift-stdlib-tool", "--copy", "--platform", "macosx",
                    "--scan-folder", mac, "--destination", directory], check=True)
    for name in PROGRAMS:
        binary = mac / name
        paths = runpaths(binary)
        edits = []
        for path in paths:
            if path.startswith("/") and path != "/usr/lib/swift":
                edits.extend(["-delete_rpath", path])
        if FRAMEWORKS not in paths and any(required_libraries(binary)):
            edits.extend(["-add_rpath", FRAMEWORKS])
        if edits:
            subprocess.run(["install_name_tool", *edits, binary], check=True)
    for library in validate_runtime(app):
        subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none", library], check=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("--embed", action="store_true", help="Stage Swift runtime libraries before signing")
    args = parser.parse_args()
    if args.embed:
        embed_runtime(args.app)
    else:
        validate_runtime(args.app)
