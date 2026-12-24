# Distribution

The macOS workflow checks a locked Swift package, builds the app and exercises the unpacked product with an independent MCP client. These jobs use temporary data and do not download model weights. In parallel, a tag matching `Resources/Info.plist` and release notes containing the archive name and digest reserves a private draft. The draft step never publishes or attaches builds. Use only the verified Developer ID download for publication.

A maintainer with Developer ID access signs on a Mac using the team already configured in Xcode. The [Developer ID certificate guide](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/) covers local and cloud-managed access. Keep Xcode account credentials, private keys, distribution logs and archives out of source control.

## Build from a clean revision

1. Update the app version and build number in `Resources/Info.plist`, the server version in `Sources/ZQTools/Server.swift`, and the matching notes under `Docs/Releases/`. Record the final archive size and SHA-256 in those notes after notarization, before tagging.
2. Test on Apple silicon with macOS 15 or later, a Swift 6.3 toolchain, and the Metal compiler. To avoid embedding a home directory in SwiftPM resource paths, build the committed tree under a disposable directory.

```sh
set -eu
build_root=$(mktemp -d /private/tmp/zqstudio-release.XXXXXXXX)
git archive HEAD | tar -x -C "$build_root"
(
  cd "$build_root"
  swift test -c release --disable-automatic-resolution -j 6
  bash Scripts/build-app.sh
  python3 Scripts/package-release.py --live
)
```

The live check runs against local APFS clones of the two recommended models. It checks speech generation in English and Mandarin, review changes, cancellation and result integrity. Install the models on the test Mac first. The developer ZIP uses an ad hoc signature.

## Sign and notarize

Use the ten-character team identifier from Xcode. If several Apple Development identities exist, pass `--identity` with the appropriate identity hash from `security find-identity -v -p codesigning`.

```sh
python3 Scripts/notarize.py submit --team "$APPLE_TEAM_ID" --app "$build_root/dist/ZQStudio.app"
```

The script signs an archive for development with hardened runtime enabled on the app and both helpers. Xcode then distributes with the Developer ID method and uploads to the [Apple notary service](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution). Keep the printed archive path. Once Apple accepts the submission, export the same archive.

```sh
python3 Scripts/notarize.py export "$ARCHIVE" --live
```

The export uses Xcode's notarized product and verifies the resulting ZIP after extraction. It checks the app, helpers and embedded Swift libraries for correct signatures and timestamps. It also checks hardened runtime on executables, the team ID, the stapled ticket, macOS distribution policy, Gatekeeper, localization resources, architecture, Metal kernels and MCP calls. The package check rejects Xcode runpaths and missing Swift libraries, and starts the inference worker with no job ID to verify that it can load without a model. Only successful output goes to `dist/notarized/`. For a pending submission, retry the export with the original archive.

## Publish and verify

Push the matching version tag to start the release checks. Inspect the draft and upload the ZIP and its SHA-256 sidecar from `dist/notarized/`. Verify both files after downloading from the draft, then publish. Keep the original archive and check the public asset again.

The [release event](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows#release) runs at the tag. Before publishing, verify that the tag matches the reviewed commit and add that exact tag to the [deployment rules](https://docs.github.com/en/actions/reference/workflows-and-actions/deployments-and-environments#deployment-branches-and-tags) for `github-pages`. Leave the existing `main` rule in place. To rebuild from the current site code independently, run the Pages workflow on `main`.

```sh
set -eu
tag="v$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
file="ZQStudio-${tag#v}-macos-arm64.zip"
gh release upload "$tag" "dist/notarized/$file" "dist/notarized/$file.sha256"
check=$(mktemp -d)
gh release download "$tag" --dir "$check" --pattern "$file*"
cmp "dist/notarized/$file" "$check/$file"
cmp "dist/notarized/$file.sha256" "$check/$file.sha256"
python3 Scripts/package-release.py --verify "$check/$file" --tag "$tag" --distribution-team "$APPLE_TEAM_ID" --live
gh release edit "$tag" --draft=false --latest
url="https://github.com/yuhang-dong/zq-studio/releases/download/$tag/$file"
curl -fsSL --retry 3 "$url" -o "$check/public.zip"
curl -fsSL --retry 3 "$url.sha256" -o "$check/public.zip.sha256"
cmp "$check/$file" "$check/public.zip"
cmp "$check/$file.sha256" "$check/public.zip.sha256"
```

The [published download check](../.github/workflows/verify-download.yml) fetches the files anonymously on a clean macOS 15 runner. It compares them with the digest committed in the tagged release notes, verifies Apple's ticket and Gatekeeper acceptance, then starts the packaged MCP server without models. It also accepts a published version through manual dispatch. This check does not exercise Metal inference.

After verifying the public assets, update the version, ZIP size, download link and checksum link in the five localized README headers. Leave the All Releases links in the installation instructions intact.

[GitHub Pages](https://docs.github.com/en/pages/getting-started-with-github-pages/using-custom-workflows-with-github-pages) uses the Pages workflow on main and published releases. It renders all five localized routes. The download button points at a matching public ZIP only when both assets are present. Before the first release, it links to build instructions. To preview locally with the same release data, run the following commands.

```sh
metadata=$(mktemp)
gh api 'repos/yuhang-dong/zq-studio/releases?per_page=100' --jq 'map(select(.draft == false and .prerelease == false)) | first // {}' > "$metadata"
python3 Site/build.py --release-json "$metadata"
python3 -m http.server 8090 --bind 127.0.0.1 --directory dist/site
```
