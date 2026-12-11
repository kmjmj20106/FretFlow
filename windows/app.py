"""Windows 브라우저에서 사용하는 로컬 FretFlow 워크스페이스."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import math
from pathlib import Path
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
import threading
import wave
import webbrowser
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parent
SCRIPTS = ROOT.parent / "scripts"
sys.path.insert(0, str(SCRIPTS))
from project_archive import MAX_MANIFEST, TRACKS, read_project, save_project
from separate_audio import MAX_SECONDS, decoder_paths, validate_duration
from transcribe import LENGTHS, transcribe


def metadata(file):
    with wave.open(str(file), "rb") as wave_file:
        if (wave_file.getframerate(), wave_file.getnchannels(), wave_file.getsampwidth()) != (44100, 2, 2):
            raise ValueError("프로젝트의 WAV 형식이 올바르지 않아요.")
        seconds = wave_file.getnframes() / 44100
    if not 0 < seconds <= MAX_SECONDS:
        raise ValueError("8분 이하의 음원을 선택하세요.")
    return seconds


def instrument(id):
    return "bass" if id == "bass" else "guitar" if "guitar" in id else None


def validate_scores(scores, tracks, seconds):
    if not isinstance(scores, dict) or not scores.keys() <= set(tracks):
        raise ValueError("악보의 트랙 정보가 올바르지 않아요.")
    for id, score in scores.items():
        kind = instrument(id)
        if (kind is None or score["instrument"] != kind or not 35 <= score["bpm"] <= 300
                or not abs(score["offset"]) <= 3 or not abs(score["duration"] - seconds) < 1
                or type(score["beatsPerBar"]) is not int or not 2 <= score["beatsPerBar"] <= 7
                or len(score["notes"]) > 48000):
            raise ValueError("프로젝트 악보를 읽을 수 없어요.")
        ids = set()
        for note in score["notes"]:
            if (type(note["tick"]) is not int or not 0 <= note["tick"] <= 16000 or note["length"] not in LENGTHS
                    or len(note["frets"]) != (4 if kind == "bass" else 6)
                    or not any(f is not None for f in note["frets"])
                    or any(f is not None and (type(f) is not int or not 0 <= f <= 24) for f in note["frets"])
                    or not isinstance(note["id"], str) or note["id"] in ids):
                raise ValueError("음표 정보가 올바르지 않아요.")
            ids.add(note["id"])


class Session:
    def __init__(self, folder):
        self.root = Path(folder)
        self.files = None
        self.project = None
        self.lock = threading.Lock()
        self.busy = False
        self.progress = 0.0
        self.message = ""
        self.error = ""
        self.serial = 0
        self.download = None

    def status(self):
        return dict(project=self.project, busy=self.busy, progress=self.progress, message=self.message,
                    error=self.error, serial=self.serial, download=self.download is not None)

    def process(self, *args):
        script = SCRIPTS / "separate_audio.py"
        with subprocess.Popen([sys.executable, str(script), *map(str, args)], stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True, encoding="utf-8", errors="replace") as child:
            error = ""
            for line in child.stdout:
                try:
                    event = json.loads(line)
                except ValueError:
                    continue
                self.message = event.get("message", self.message)
                self.progress = event.get("progress", self.progress)
                if event["type"] == "error":
                    error = event["message"]
            if child.wait():
                raise RuntimeError(error or "분리 엔진이 실패했어요.")

    def new_project(self, folder, title):
        self.replace(folder, dict(version=1, title=title[:180], duration=metadata(folder / "source.wav"),
                                  tracks=[], scores={}, selectedTracks=[], activeTab=None, playhead=0,
                                  playOriginal=True, speed=1, mode="detailed"))

    def replace(self, folder, project):
        old = self.files
        self.files = folder
        self.project = project
        if old != folder and old:
            shutil.rmtree(old, ignore_errors=True)

    def import_file(self, folder, incoming, name):
        ffmpeg, probe = decoder_paths()
        validate_duration(incoming, probe)
        subprocess.run([ffmpeg, "-v", "error", "-nostdin", "-protocol_whitelist", "file,pipe",
                        "-i", str(incoming), "-map", "0:a:0", "-t", str(MAX_SECONDS + 0.1),
                        "-ac", "2", "-ar", "44100", "-c:a", "pcm_s16le", str(folder / "source.wav")],
                       check=True, timeout=120)
        self.new_project(folder, name)
        incoming.unlink()

    def restore(self, folder, incoming):
        value = read_project(incoming, folder)
        length = metadata(folder / "source.wav")
        if abs(value["duration"] - length) >= 1 or any(
                abs(metadata(folder / (id + ".wav")) - length) >= 1 for id in value["tracks"]):
            raise ValueError("프로젝트에 저장된 트랙의 길이가 맞지 않아요.")
        validate_scores(value["scores"], value["tracks"], length)
        self.validate_view(value, value["tracks"], length)
        self.replace(folder, value)
        incoming.unlink()

    @staticmethod
    def validate_view(value, tracks, length):
        if not set(value["selectedTracks"]) <= set(tracks) or value.get("activeTab") not in [None, *value["scores"]]:
            raise ValueError("프로젝트에서 선택한 트랙을 찾을 수 없어요.")
        if not math.isfinite(value["playhead"]) or value["speed"] not in (0.5, 0.75, 1):
            raise ValueError("재생 위치 또는 속도를 읽을 수 없어요.")
        value["playhead"] = min(length, max(0, value["playhead"]))
        value["playOriginal"] = bool(value["playOriginal"])

    def run(self, operation, payload, folder=None, incoming=None):
        try:
            if operation == "audio":
                self.import_file(folder, incoming, payload)
            elif operation == "project":
                self.restore(folder, incoming)
            elif operation == "youtube":
                self.process("--youtube", payload["url"], "--output", folder)
                self.new_project(folder, (folder / "title.txt").read_text(encoding="utf-8"))
            else:
                self.edit_operation(operation, payload)
            self.serial += 1
        except Exception as error:
            self.error = str(error)[:230] or "작업을 완료하지 못했어요."
        finally:
            if folder and folder != self.files:
                shutil.rmtree(folder, ignore_errors=True)
            with self.lock:
                self.busy = False

    def edit_operation(self, operation, payload):
        if not self.project:
            raise ValueError("음원 또는 프로젝트를 먼저 여세요.")
        source = self.files / "source.wav"
        if operation == "separate":
            mode = "fast" if payload.get("mode") == "fast" else "detailed"
            with tempfile.TemporaryDirectory(dir=self.root) as temp:
                output = Path(temp)
                self.process("--input", source, "--output", output, "--mode", mode)
                tracks = sorted(file.stem for file in output.glob("*.wav") if file.stem in TRACKS)
                if not tracks:
                    raise ValueError("확실하게 감지된 트랙이 없어요.")
                for id in tracks:
                    shutil.move(output / (id + ".wav"), self.files / (id + ".wav"))
            self.project = dict(self.project, tracks=tracks, selectedTracks=tracks, scores={}, mode=mode,
                                activeTab=None, playhead=0, playOriginal=False)
        elif operation == "transcribe":
            id = payload.get("id")
            if id not in self.project["tracks"] or not instrument(id):
                raise ValueError("기타 또는 베이스 트랙을 선택하세요.")
            score = transcribe(self.files / (id + ".wav"), source, instrument(id))
            self.project["scores"][id] = score
            self.project["activeTab"] = id
        elif operation == "save":
            unchanged = self.project
            scores = payload["scores"]
            validate_scores(scores, unchanged["tracks"], unchanged["duration"])
            value = dict(unchanged, **{key: payload[key] for key in (
                "scores", "selectedTracks", "activeTab", "playhead", "playOriginal", "speed")})
            self.validate_view(value, unchanged["tracks"], unchanged["duration"])
            manifest = self.files / "saved-manifest.json"
            manifest.write_text(json.dumps(value, ensure_ascii=False, allow_nan=False), encoding="utf-8")
            destination = self.root / "project.fretflow"
            save_project(manifest, source, self.files, destination)
            self.download = destination
            self.project = value


def make_handler(session, token):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def valid_host(self):
            return self.headers.get("Host") == f"127.0.0.1:{self.server.server_port}"

        def output(self, data, kind, status=200):
            self.send_response(status)
            self.send_header("Content-Type", kind)
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Content-Type-Options", "nosniff")
            self.end_headers()
            self.wfile.write(data)

        def do_GET(self):
            if not self.valid_host():
                return self.send_error(403)
            path = urlsplit(self.path).path
            if path == "/":
                html = (ROOT / "static" / "index.html").read_text(encoding="utf-8")
                return self.output(html.replace("__TOKEN__", token).encode(), "text/html; charset=utf-8")
            if path in ("/style.css", "/app.js"):
                media = "text/css" if path.endswith(".css") else "text/javascript"
                return self.output((ROOT / "static" / path[1:]).read_bytes(), media)
            if path == "/state":
                data = json.dumps(session.status(), ensure_ascii=False, allow_nan=False).encode()
                return self.output(data, "application/json; charset=utf-8")
            if path == "/download" and session.download:
                return self.stream(session.download, "application/zip")
            if path.startswith("/audio/") and session.files and session.project:
                id = path.split("/")[-1]
                if id == "source" or id in session.project["tracks"]:
                    return self.stream(session.files / (id + ".wav"), "audio/wav")
            self.send_error(404)

        def stream(self, file, content):
            try:
                handle = file.open("rb")
            except FileNotFoundError:
                return self.send_error(404)
            with handle:
                size = file.stat().st_size
                start, end = 0, size - 1
                header = self.headers.get("Range")
                if header:
                    match = re.fullmatch(r"bytes=(\d*)-(\d*)", header)
                    if not match or not (match[1] or match[2]):
                        return self.send_error(416)
                    if match[1]:
                        start = int(match[1])
                        end = min(end, int(match[2])) if match[2] else end
                    else:
                        start = max(0, size - int(match[2]))
                    if not 0 <= start <= end:
                        return self.send_error(416)
                self.send_response(206 if header else 200)
                self.send_header("Content-Type", content)
                self.send_header("Accept-Ranges", "bytes")
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", str(end - start + 1))
                if header:
                    self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
                self.end_headers()
                handle.seek(start)
                remaining = end - start + 1
                try:
                    while remaining:
                        data = handle.read(min(1 << 20, remaining))
                        if not data:
                            break
                        self.wfile.write(data)
                        remaining -= len(data)
                except (BrokenPipeError, ConnectionResetError):
                    pass

        def do_POST(self):
            if not self.valid_host() or self.headers.get("X-FretFlow-Token") != token:
                return self.send_error(403)
            operation = self.path.strip("/")
            if operation not in ("audio", "project", "youtube", "separate", "transcribe", "save"):
                return self.send_error(404)
            upload = operation in ("audio", "project")
            limit = 1450 * 1024 * 1024 if operation == "project" else 128 * 1024 * 1024 if upload else MAX_MANIFEST
            try:
                remaining = int(self.headers.get("Content-Length", "0"))
            except ValueError:
                return self.send_error(400)
            if not 0 < remaining <= limit:
                return self.send_error(413)
            with session.lock:
                if session.busy:
                    return self.send_error(409)
                session.busy = True
                session.error = ""
                session.progress = 0
                session.message = "파일 받는 중" if upload else "작업 중"
            folder = None
            incoming = None
            try:
                if upload or operation == "youtube":
                    folder = Path(tempfile.mkdtemp(dir=session.root))
                if upload:
                    incoming = folder / "incoming"
                    from urllib.parse import unquote
                    payload = unquote(self.headers.get("X-FretFlow-Name", "FretFlow"))[:180]
                    with incoming.open("wb") as file:
                        while remaining:
                            block = self.rfile.read(min(remaining, 1 << 20))
                            if not block:
                                raise ValueError("파일이 중간에서 끊겼어요.")
                            file.write(block)
                            remaining -= len(block)
                else:
                    payload = json.loads(self.rfile.read(remaining))
            except (ValueError, OSError):
                if folder:
                    shutil.rmtree(folder, ignore_errors=True)
                with session.lock:
                    session.busy = False
                return self.send_error(400)
            threading.Thread(target=session.run, args=(operation, payload, folder, incoming), daemon=True).start()
            self.output(b"{}", "application/json", 202)

    return Handler


def main():
    with tempfile.TemporaryDirectory(prefix="FretFlow-") as folder:
        session = Session(folder)
        handler = make_handler(session, secrets.token_hex(24))
        with ThreadingHTTPServer(("127.0.0.1", 0), handler) as server:
            url = f"http://127.0.0.1:{server.server_port}/"
            print(f"FretFlow: {url}\n종료하려면 Ctrl+C를 누르세요.", flush=True)
            if "--no-browser" not in sys.argv:
                webbrowser.open(url)
            try:
                server.serve_forever()
            except KeyboardInterrupt:
                pass


if __name__ == "__main__":
    main()
