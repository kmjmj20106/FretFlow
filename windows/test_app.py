"""플랫폼 공용 프로젝트 파일과 Windows 앱의 HTTP 인터페이스 검사."""
from http.client import HTTPConnection
from http.server import ThreadingHTTPServer
import io
import json
from pathlib import Path
import tempfile
import threading
import time
import unittest
import wave
from zipfile import ZipFile

from app import Session, make_handler
from project_archive import read_project


def wav():
    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as audio:
        audio.setparams((2, 2, 44100, 0, "NONE", "not compressed"))
        audio.writeframes(bytes(44100 * 4))
    return buffer.getvalue()


def archive(path, file="bass.wav"):
    value = dict(version=1, title="베이스 연습", duration=1.0, tracks=["bass"], scores={},
                 activeTab=None, selectedTracks=["bass"], playhead=.5, playOriginal=False,
                 speed=.75, mode="detailed")
    with ZipFile(path,"w") as zip_file:
        zip_file.writestr("manifest.json",json.dumps(value))
        zip_file.writestr("source.wav",wav())
        zip_file.writestr(file,wav())


class PortableProjects(unittest.TestCase):
    def test_open_file_and_http_range(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            project = root / "example.fretflow"
            archive(project)
            session = Session(root)
            with ThreadingHTTPServer(("127.0.0.1",0),make_handler(session,"test-token")) as server:
                thread = threading.Thread(target=server.serve_forever,daemon=True)
                thread.start()
                try:
                    conn = HTTPConnection("127.0.0.1",server.server_port,timeout=5)
                    conn.request("POST","/project",project.read_bytes(),{"X-FretFlow-Token":"test-token"})
                    response = conn.getresponse()
                    self.assertEqual(response.status,202)
                    response.read()
                    for _ in range(50):
                        conn.request("GET","/state")
                        result = json.loads(conn.getresponse().read())
                        if not result["busy"]: break
                        time.sleep(.05)
                    self.assertIsNotNone(result["project"], result["error"])
                    self.assertEqual(result["project"]["selectedTracks"],["bass"])
                    self.assertEqual(result["project"]["playhead"],.5)
                    conn.request("GET","/audio/bass",headers={"Range":"bytes=0-15"})
                    response = conn.getresponse()
                    self.assertEqual(response.status,206)
                    self.assertEqual(response.read(),wav()[:16])
                    conn.request("GET","/")
                    html = conn.getresponse().read().decode("utf-8")
                    self.assertIn("프로젝트 열기",html)
                    conn.request("POST","/save",b"{}",{})
                    response = conn.getresponse()
                    self.assertEqual(response.status,403)
                    response.read()
                    conn.close()
                finally:
                    server.shutdown()
                    thread.join(timeout=4)

    def test_refuse_nonproject_file(self):
        with tempfile.TemporaryDirectory() as folder:
            root=Path(folder)
            project=root/"invalid.fretflow"
            archive(project,"../not-a-track.wav")
            with self.assertRaises(ValueError):
                read_project(project, root)
            self.assertFalse((root/"source.wav").exists())


if __name__ == "__main__":
    unittest.main()
