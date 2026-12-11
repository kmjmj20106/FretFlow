"""Windows 분리 엔진 설치 및 실행."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import urllib.request
import venv

ROOT = Path(__file__).resolve().parent.parent
SCRIPTS = ROOT / "scripts"
sys.path.insert(0, str(SCRIPTS))
from separate_audio import MODEL_NAME, MODEL_SHA256, ROFORMER_FILES, SPECIALISTS

RUNTIME = Path(os.environ.get("LOCALAPPDATA", Path.home())) / "FretFlow" / "Separation"
MODEL_HUB = "https://huggingface.co/noblebarkrr/BS-Roformer-MVSep-Mega-53-stems/resolve/0677941f9cdfd891a6bc3336229244e197035327/v1"
UPSTREAM = "https://raw.githubusercontent.com/ZFTurbo/Music-Source-Separation-Training/ea7eb9c20ea0e3f94368a30fc1654b51cdd55789"
READY = "htdemucs_6s+mega53-ensemble-v1"


def sha256(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def download(url, destination, checksum):
    if destination.is_file() and sha256(destination) == checksum:
        return
    destination.parent.mkdir(parents=True, exist_ok=True)
    print(f"다운로드: {destination.name}", flush=True)
    with tempfile.NamedTemporaryFile(dir=destination.parent, delete=False) as file:
        part = Path(file.name)
    try:
        with urllib.request.urlopen(url, timeout=90) as incoming, part.open("wb") as output:
            shutil.copyfileobj(incoming, output, length=1024 * 1024)
        if sha256(part) != checksum:
            raise ValueError(f"{destination.name} SHA-256 불일치")
        os.replace(part, destination)
    finally:
        part.unlink(missing_ok=True)


def main():
    if sys.platform != "win32":
        raise SystemExit("Windows 10/11용 실행 파일입니다.")
    if not (3, 11) <= sys.version_info[:2] <= (3, 13):
        raise SystemExit("Python 3.11, 3.12 또는 3.13 x64가 필요합니다.")
    if not shutil.which("ffmpeg") or not shutil.which("ffprobe"):
        raise SystemExit("FFmpeg를 설치한 후 다시 시작하세요: winget install -e --id Gyan.FFmpeg")
    os.environ["FRETFLOW_SEPARATION_RUNTIME"] = str(RUNTIME)
    os.environ["PYTHONUTF8"] = "1"
    python = RUNTIME / "venv" / "Scripts" / "python.exe"
    marker = RUNTIME / ".ready"
    if not python.is_file():
        venv.EnvBuilder(with_pip=True).create(RUNTIME / "venv")
    checking = [str(python), str(SCRIPTS / "separate_audio.py"), "--check"]
    repair = "--repair" in sys.argv
    if repair or not marker.is_file() or marker.read_text(encoding="utf-8").strip() != READY or subprocess.run(checking).returncode:
        pip = [str(python), "-m", "pip", "--disable-pip-version-check", "install"]
        subprocess.run(pip + ["torch==2.8.0", "torchaudio==2.8.0", "--index-url",
                              "https://download.pytorch.org/whl/cpu"], check=True)
        subprocess.run(pip + ["demucs==4.0.1", "beartype==0.23.1", "einops==0.8.1",
                              "rotary-embedding-torch==0.9.2", "packaging==26.4"], check=True)
        models = RUNTIME / "models"
        download("https://dl.fbaipublicfiles.com/demucs/hybrid_transformer/" + MODEL_NAME,
                 models / MODEL_NAME, MODEL_SHA256)
        for name, digest in SPECIALISTS:
            download(f"{MODEL_HUB}/bs_mega_53stem_{name}_mvsep.ckpt", models / (name + ".ckpt"), digest)
        placement = RUNTIME / "roformer"
        for name, digest in ROFORMER_FILES:
            download(f"{UPSTREAM}/models/bs_roformer/{name}", placement / "models" / "bs_roformer" / name, digest)
        download(UPSTREAM + "/LICENSE", placement / "LICENSE",
                 "3282dc057695ef5b9a64909a7092ca40b2c292c232580fc6ace6e5d665cc0207")
        subprocess.run(checking, check=True)
        marker.write_text(READY + "\n", encoding="utf-8")
    subprocess.run([str(python), str(ROOT / "windows" / "app.py")], check=True)


if __name__ == "__main__":
    main()
