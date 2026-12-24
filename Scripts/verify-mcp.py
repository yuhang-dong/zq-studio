#!/usr/bin/env python3
"""Exercise the packaged stdio transport as a client. Uses no user data or network by default."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import plistlib
import select
import shutil
import subprocess
import tempfile
import time
import uuid
import wave


class Client:
    def __init__(self, binary, data_root):
        self.process = subprocess.Popen(
            [str(binary)], cwd=data_root, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            env={**os.environ, "ZQSTUDIO_HOME": str(data_root)}, bufsize=0)
        self.serial = 0
        self.pending = b""

    def __enter__(self):
        hello = self.request("initialize", dict(
            protocolVersion="2025-11-25", capabilities={}, clientInfo=dict(name="zq-check", version="1")))
        assert hello["protocolVersion"] == "2025-11-25" and "tools" in hello["capabilities"], hello
        info = Path(__file__).resolve().parents[1] / "Resources/Info.plist"
        version = plistlib.loads(info.read_bytes())["CFBundleShortVersionString"]
        assert hello["serverInfo"]["version"] == version, "MCP and the macOS app advertise different versions"
        self.send({"method": "notifications/initialized"})
        return self

    def __exit__(self, *_):
        self.process.stdin.close()
        try:
            self.process.wait(timeout=6)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait()
            raise
        assert self.process.returncode == 0, "Server failed during shutdown"

    def send(self, message):
        data = json.dumps({"jsonrpc": "2.0", **message}, ensure_ascii=False).encode("utf-8") + b"\n"
        self.process.stdin.write(data)

    def request(self, method, params=None, timeout=35):
        self.serial += 1
        self.send({"id": self.serial, "method": method, "params": params or {}})
        deadline = time.monotonic() + timeout
        while True:
            while b"\n" not in self.pending:
                wait = deadline - time.monotonic()
                if wait <= 0 or not select.select([self.process.stdout], [], [], wait)[0]:
                    raise TimeoutError(method)
                chunk = os.read(self.process.stdout.fileno(), 65536)
                if not chunk:
                    raise RuntimeError("Unexpected EOF waiting for " + method)
                self.pending += chunk
            line, self.pending = self.pending.split(b"\n", 1)
            reply = json.loads(line)
            if "id" not in reply:
                continue
            assert reply["id"] == self.serial and "error" not in reply, reply
            return reply["result"]

    def call(self, name, error=None, **arguments):
        result = self.request("tools/call", dict(name=name, arguments=arguments))
        structured = result["structuredContent"]
        assert json.loads(result["content"][0]["text"]) == structured, name
        if error:
            assert result.get("isError") and structured["error"]["code"] == error, structured
        else:
            assert not result.get("isError"), (name, structured)
        return structured

    def wait(self, job_id, expected="completed", timeout=240):
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            job = self.call("get_job", jobId=job_id, waitSeconds=10)
            if not job["active"]:
                assert job["state"] == expected, job
                return job
        raise TimeoutError(job_id)


def isolated_checks(binary, root):
    modern = Client(binary, root)
    try:
        meta = {"io.modelcontextprotocol/protocolVersion": "2026-07-28",
                "io.modelcontextprotocol/clientCapabilities": {}}
        info = modern.request("server/discover", dict(_meta=meta))
        assert "2026-07-28" in info["supportedVersions"] and "tools" in info["capabilities"]
        modern_names = {tool["name"] for tool in modern.request("tools/list", dict(_meta=meta))["tools"]}
    finally:
        modern.__exit__()
    with Client(binary, root) as client:
        tools = client.request("tools/list")["tools"]
        names = {tool["name"] for tool in tools}
        assert names == modern_names, "Discovery and initialize clients see different tools"
        for tool in tools:
            spoken = tool["inputSchema"]["properties"].get("language")
            if spoken is not None:
                assert set(spoken["enum"]) == {"chinese", "english"}, (tool["name"], spoken)
        required = {"list_voices", "list_models", "design_voices", "synthesize", "get_job",
                    "control_job", "get_review", "wait_for_review", "render_review", "open_review"}
        assert names >= required, required - names
        models = client.call("list_models")["models"]
        assert {"voice-design", "base", "base-light"} == {m["id"] for m in models}
        assert not any(m["installed"] for m in models)
        assert client.call("list_voices")["voices"] == []
        failure = client.call("design_voices", error="model_missing",
                              ideas=[dict(name="暖阳", description="温暖女声")], sample="今天阳光很好。")["error"]
        assert set(failure) == {"code", "message", "suggestion", "retryable"}
        assert "VoiceDesign" in failure["message"] and "voice-design" in failure["suggestion"], failure
        client.call("get_review", error="invalid_argument", reviewId="../../Secrets")
        client.call("get_review", error="not_found", reviewId=str(uuid.uuid4()))
        client.call("remove_model", error="confirmation_required", model="base", confirm=False)
        client.call("download_model", error="invalid_argument", model="some/untrusted-repo")
        client.call("design_voices", error="invalid_argument", language="russian",
                    ideas=[dict(name="June", description="A warm female voice")], sample="Hello.")
        client.call("synthesize", error="invalid_pause", voiceId=str(uuid.uuid4()), script="你好[pause=99]")
        assert not client.call("list_jobs")["jobs"], "Invalid input created background work"
        assert not client.call("list_reviews")["reviews"], "Invalid input created a review"
        print(f"stdio discovery ({len(names)} tools), clean startup and rejection without side effects passed")


def verify_audio(output):
    with wave.open(output["path"], "rb") as stream:
        assert stream.getframerate() == 24000 and stream.getnchannels() == 1 and stream.getsampwidth() == 2
        assert stream.getnframes() == round(output["seconds"] * 24000)
        assert any(stream.readframes(stream.getnframes())), "Silent audio"


def live_checks(binary, root, source):
    """Operate only on local APFS clones. No download or writes to the caller's database."""
    copies = root / "Models"
    copies.mkdir(exist_ok=True)
    for model in ("voice-design", "base"):
        directory = source / model
        if not (directory / ".verified-version").is_file():
            raise RuntimeError(f"Install {model} first or pass the correct --models directory")
        subprocess.run(["/bin/cp", "-cR", str(directory), str(copies)], check=True)
    with Client(binary, root) as client:
        config = copies / "voice-design/config.json"
        original = config.read_bytes()
        # Corrupt only the test clone, preserving its byte count. An old install
        # receipt must not authorize a file that was modified after validation.
        config.write_bytes(b"!" + original[1:])
        changed = next(m for m in client.call("list_models")["models"] if m["id"] == "voice-design")
        assert not changed["installed"], "Modified model is still offered to the inference engine"
        assert changed["remainingBytes"] == len(original), "Repair should reuse unaffected weights"
        shutil.copy2(source / "voice-design/config.json", config)
        assert next(m for m in client.call("list_models")["models"] if m["id"] == "voice-design")["installed"]
    params = dict(ideas=[
        dict(name="清岚", description="年轻女声，清澈自然，像朋友一样用普通话讲述。"),
        dict(name="松间", description="沉稳有磁性的中年男声，语速从容。")],
        sample="让城市的声音，慢慢退到远处。", script="现在，[pause=400]戴上耳机。\n听你喜欢的声音。",
        requestId=str(uuid.uuid4()))
    with Client(binary, root) as client:
        job = client.call("design_voices", **params)
        assert client.call("design_voices", **params)["jobId"] == job["jobId"]
        client.call("design_voices", error="request_conflict", **{**params, "sample": "不同的一句话。"})
    # Disconnect immediately after enqueue. No GUI or long-lived MCP server is required.
    with Client(binary, root) as client, Client(binary, root) as peer:
        client.wait(job["jobId"])
        rid = job["reviewId"]
        review = client.call("get_review", reviewId=rid)
        assert len(review["voices"]) == 2 and review["selectedVoiceId"] is None
        for candidate in review["voices"]:
            verify_audio(candidate["sample"])
        vid = review["voices"][0]["voiceId"]
        client.call("update_voice", voiceId=vid, saved=True, favorite=True)
        assert peer.call("list_voices", favoritesOnly=True)["voices"][0]["voiceId"] == vid
        selected = client.call("select_voice", reviewId=rid, voiceId=vid, change=review["change"])
        job = client.call("render_review", reviewId=rid, change=selected["change"])
        peer.call("remove_model", error="model_busy", model="base", confirm=True)
        result = peer.wait(job["jobId"])
        verify_audio(result["audio"])
        before = client.call("get_review", reviewId=rid)
        assert before["version"] == 1 and not before["stale"] and not before["confirmed"]
        with ThreadPoolExecutor(max_workers=1) as pool:
            pending = pool.submit(peer.call, "wait_for_review", reviewId=rid, sinceChange=before["change"], waitSeconds=8)
            client.call("add_comment", reviewId=rid, change=before["change"], lineId=before["script"][1]["lineId"],
                        quote="喜欢", body="这两个字轻一点。")
            feedback = pending.result()
        assert feedback["changed"] and feedback["review"]["comments"][0]["version"] == 1
        client.call("confirm_review", error="stale_review", reviewId=rid, change=before["change"], approved=True)
        lines = [dict(lineId=row["lineId"], markup=row["markup"].replace("pause=400", "pause=800"))
                 for row in before["script"]]
        edited = peer.call("update_script", reviewId=rid, change=feedback["review"]["change"], lines=lines)
        client.call("confirm_review", error="not_rendered", reviewId=rid, change=edited["change"], approved=True)
        updated = client.call("render_review", reviewId=rid, change=edited["change"])
        client.wait(updated["jobId"])
        after = peer.call("get_review", reviewId=rid)
        assert after["version"] == 2 and after["readings"][1] == before["readings"][1]
        seconds = after["readings"][0]["audio"]["seconds"] - before["readings"][0]["audio"]["seconds"]
        assert round(seconds * 24000) == 9600
        assert peer.call("confirm_review", reviewId=rid, change=after["change"], approved=True)["confirmed"]
        verify_audio(after["versions"][0]["audio"])
        verify_audio(after["versions"][1]["audio"])
        separate = peer.call("synthesize", voiceId=vid, script="全新的一天，开始了。")
        verify_audio(client.wait(separate["jobId"])["audio"])
        english = peer.call("synthesize", voiceId=vid, language="english",
                            script="You have a moment.[pause=500]Make it yours.")
        verify_audio(client.wait(english["jobId"])["audio"])
        assert client.call("get_review", reviewId=english["reviewId"])["language"] == "english"
        assert client.call("get_review", reviewId=rid)["language"] == "chinese"
        cancelled = client.call("design_voices", **{**params, "requestId": str(uuid.uuid4())})
        end = time.monotonic() + 30
        while time.monotonic() < end:
            status = peer.call("get_job", jobId=cancelled["jobId"])
            if status["state"] != "queued":
                break
            time.sleep(0.1)
        assert status["state"] == "running"
        peer.call("control_job", jobId=cancelled["jobId"], action="cancel")
        client.wait(cancelled["jobId"], expected="cancelled")
        assert not peer.call("get_review", reviewId=cancelled["reviewId"])["voices"]
        assert not (root / "Audio" / cancelled["jobId"]).exists()
        print("Live design, disconnect, saved voice, Chinese and English synthesis, feedback, edit, approval and cancellation passed")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("binary", type=Path, nargs="?", default="dist/ZQStudio.app/Contents/MacOS/zqstudio-mcp")
    cli.add_argument("--live", action="store_true", help="Also exercise local VoiceDesign and Base via MLX and Metal")
    cli.add_argument("--models", type=Path, default=Path.home() / "Library/Application Support/ZQStudio/Models")
    args = cli.parse_args()
    with tempfile.TemporaryDirectory(prefix="zqstudio-mcp-") as temp:
        isolated_checks(args.binary.resolve(strict=True), Path(temp))
        if args.live:
            live_checks(args.binary.resolve(strict=True), Path(temp), args.models.resolve(strict=True))
