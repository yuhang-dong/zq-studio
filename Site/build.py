#!/usr/bin/env python3
"""Render the five GitHub Pages routes with no client-side API or CDN dependency."""
import argparse
from array import array
from html import escape
from html.parser import HTMLParser
import json
from pathlib import Path
import plistlib
import re
import shutil
from string import Template
import sys
import tempfile
from urllib.parse import urlsplit
import wave

SITE = Path(__file__).resolve().parent
ROOT = SITE.parent
REPO = "https://github.com/yuhang-dong/zq-studio"
WEB = "https://yuhang-dong.github.io/zq-studio/"
SAMPLES = {
    "en": ("Put on your headphones and let the sounds of the city fade away.",
           [("June", "June"), ("Iris", "Iris"), ("Forest", "Forest")]),
    "zh": ("戴上耳机，让城市的声音慢慢退到远处。",
           [("Sun", "暖阳"), ("Mist", "清岚"), ("Pine", "松间")]),
}


def route(code):
    return "" if code == "en" else f"{code}/"


def download(release):
    if not release:
        return None
    tag = release["tag_name"]
    if release["draft"] or release["prerelease"] or not re.fullmatch(r"v\d+\.\d+\.\d+", tag):
        raise ValueError("Expected a published stable release")
    name = f"ZQStudio-{tag[1:]}-macos-arm64.zip"
    assets = {a["name"]: a for a in release["assets"]}
    base = f"{REPO}/releases/download/{tag}/{name}"
    for suffix in ("", ".sha256"):
        asset = assets[name + suffix]
        if asset["browser_download_url"] != base + suffix or asset["size"] < 1 or asset["state"] != "uploaded":
            raise ValueError(f"Unexpected or incomplete GitHub asset {name + suffix}")
    return base


def waveform(path, count=66):
    with wave.open(str(path), "rb") as wav:
        if (wav.getnchannels(), wav.getsampwidth(), wav.getframerate()) != (1, 2, 24000):
            raise ValueError(f"Expected mono 24 kHz PCM16 audio in {path.name}")
        samples = array("h", wav.readframes(wav.getnframes()))
        if sys.byteorder != "little":
            samples.byteswap()
        if len(samples) != wav.getnframes() or not any(samples):
            raise ValueError(f"Missing, silent or incomplete audio in {path.name}")
        duration = len(samples) / wav.getframerate()
    # Measure peaks over the actual clip, preserving the silences between words.
    n = len(samples)
    peaks = [max(map(abs, samples[i*n//count:(i+1)*n//count])) for i in range(count)]
    maximum = max(peaks)
    bars = []
    for i, peak in enumerate(peaks):
        h = max(1, round(14 * (peak / maximum) ** 0.6))
        bars.append(f"M{2+4*i} {16-h}v{2*h}")
    return duration, f'<svg viewBox="0 0 {count*4} 32" preserveAspectRatio="none" aria-hidden="true"><path d="{"".join(bars)}"/></svg>'


def players(copy, language, assets):
    transcript, voices = SAMPLES[language]
    rows = []
    for name, label in voices:
        path = f"samples/{name}.wav"
        length, bars = waveform(SITE / "assets" / path)
        url = assets + path
        rows.append(f"""
          <article class="player" data-name="{label}">
            <button type="button" class="play" aria-label="{copy['play']} {label}" hidden>
              <svg class="start" width="22" height="22" viewBox="0 0 20 20" aria-hidden="true"><path d="M5 3a1 1 0 0 1 1.5-.8l11 7a1 1 0 0 1 0 1.6l-11 7A1 1 0 0 1 5 17Z"/></svg>
              <svg class="stop" width="22" height="22" viewBox="0 0 20 20" aria-hidden="true"><path d="M4 3h4v14H4zM12 3h4v14h-4z"/></svg>
            </button>
            <div class="track">
              <h3 lang="{language}">{label}</h3>
              <audio controls preload="none" src="{url}" aria-label="{label}"><a href="{url}">{copy['openWav']}</a></audio>
              <div class="timeline" hidden>
                <div class="wave">
                  {bars}
                  <input type="range" min="0" max="{length:.4f}" step="0.01" value="0" aria-label="{copy['seek']} · {label}">
                </div>
                <time>{int(length)//60}:{round(length)%60:02d}</time>
              </div>
              <p role="alert" hidden>{copy['audioError']} <a href="{url}">{copy['openWav']}</a></p>
            </div>
          </article>""")
    return f"""
      <div id="clips-{language}" class="audition">
        <div class="tracks">{''.join(rows)}</div>
        <p class="transcript" lang="{language}">{escape(transcript)}</p>
      </div>"""


def render(code, data, template, archive):
    copy = data[code]
    context = {key: escape(value) for key, value in copy.items() if isinstance(value, str)}
    relative = "../" if route(code) else "./"
    assets = relative + "assets/"
    guide_file = "README.md" if code == "en" else f"README.{code}.md"
    guide = f"{REPO}/blob/main/{guide_file}"
    accent = copy["emphasis"]
    heading = copy["heading"]
    if not heading[-1].endswith(accent):
        raise ValueError(f"Missing headline emphasis in {code}")
    lines = [escape(line) for line in heading[:-1]]
    lines.append(escape(heading[-1][:-len(accent)]) + f"<em>{escape(accent)}</em>")
    alternatives = [f'<link rel="alternate" hreflang="{c}" href="{WEB}{route(c)}">' for c in data]
    alternatives.append(f'<link rel="alternate" hreflang="x-default" href="{WEB}">')
    languages = []
    for c, entry in data.items():
        current = ' aria-current="page"' if c == code else ""
        languages.append(f'<a href="{relative}{route(c)}" lang="{c}" hreflang="{c}"{current}>{escape(entry["name"])}</a>')
    context.update(
        assets=assets, website=WEB, canonical=WEB+route(code), code=code, repo=REPO,
        alternates="\n  ".join(alternatives), languages="".join(languages), guide=guide,
        headline=" ".join(f"<span>{line}</span>" for line in lines),
        buttonURL=archive or guide, buttonLabel=context["download" if archive else "source"],
        checksumLink=f'<a href="{archive}.sha256">{context["checksum"]} ↓</a>' if archive else "",
        sampleDefault="zh" if code.startswith("zh") else "en",
        samples="".join(players(context, lang, assets) for lang in SAMPLES),
        steps="".join(f"<li><h3>{escape(a)}</h3><p>{escape(b)}</p></li>" for a, b in copy["steps"]),
        notes="".join(f"<details><summary>{escape(q)}</summary><p>{escape(a)}</p></details>"
                      for q, a in copy["notes"]))
    return template.substitute(context)


class Links(HTMLParser):
    def __init__(self):
        super().__init__()
        self.links = []
        self.ids = set()

    def handle_starttag(self, tag, attrs):
        d = dict(attrs)
        if "id" in d:
            if d["id"] in self.ids:
                raise ValueError(f"Duplicate id {d['id']}")
            self.ids.add(d["id"])
        for name in ("src", "href", "aria-controls", "aria-labelledby"):
            if name in d:
                self.links.append(("#" if name.startswith("aria-") else "") + d[name])

    def check(self, page, output):
        self.feed(page.read_text(encoding="utf-8"))
        for link in self.links:
            parts = urlsplit(link)
            if parts.scheme == "https":
                if link.startswith(REPO + "/blob/main/") and not (ROOT / link.split("/blob/main/")[1]).is_file():
                    raise ValueError(f"Missing guide {link}")
                continue
            if not parts.path and parts.fragment in self.ids:
                continue
            dest = (page.parent / parts.path).resolve()
            if dest.is_dir():
                dest = dest / "index.html"
            if not dest.is_relative_to(output) or not dest.is_file() or dest.stat().st_size == 0:
                raise ValueError(f"Broken local link in {page} → {link}")


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--release-json", type=Path, help="Published GitHub release object, or {} before launch")
    args = cli.parse_args()
    archive = download(json.loads(args.release_json.read_text())) if args.release_json else None
    languages = plistlib.loads((ROOT / "Resources/Info.plist").read_bytes())["CFBundleLocalizations"]
    data = {code: json.loads((SITE / "copy" / (code + ".json")).read_text(encoding="utf-8")) for code in languages}
    template = Template((SITE / "index.html").read_text(encoding="utf-8"))
    dist = ROOT / "dist"
    dist.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dist, prefix="pages-") as temp:
        output = Path(temp) / "site"
        shutil.copytree(SITE / "assets", output / "assets", ignore=shutil.ignore_patterns(".*"))
        shutil.copy2(ROOT / "Resources/ZQStudio.svg", output / "assets/ZQStudio.svg")
        for code in languages:
            if data[code].keys() != data["en"].keys():
                raise ValueError(f"Missing or extra fields in {code}")
            page = output / route(code) / "index.html"
            page.parent.mkdir(exist_ok=True)
            page.write_text(render(code, data, template, archive), encoding="utf-8")
        for page in output.rglob("index.html"):
            Links().check(page, output)
        target = dist / "site"
        if target.exists():
            target.rename(Path(temp) / "previous")
        output.rename(target)
    print(f"Validated {len(data)} localized pages, six WAVs, navigation and {'release links' if archive else 'source links'}")


if __name__ == "__main__":
    main()
