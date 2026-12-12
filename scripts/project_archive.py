#!/usr/bin/env python3
"""FretFlow 프로젝트를 macOS 앱과 웹에서 같은 형식으로 읽고 쓴다."""
import argparse
import json
import math
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile
from zipfile import ZIP_STORED, ZipFile
from separate_audio import MAX_SECONDS, decoder_paths, emit, progress, validate_duration

TRACKS = frozenset(("guitar", "guitar-1", "guitar-2", "acoustic-guitar", "electric-guitar",
                    "electric-guitar-1", "electric-guitar-2", "electric-guitar-3",
                    "bass", "vocals", "drums", "keys"))
MAX_AUDIO = 128 * 1024 * 1024
MAX_MANIFEST = 25 * 1024 * 1024


def manifest_data(data):
    if len(data) > MAX_MANIFEST:
        raise ValueError("프로젝트 메타데이터가 너무 큽니다.")
    value = json.loads(data)
    if not isinstance(value, dict) or value.get("version") != 1:
        raise ValueError("지원하지 않는 프로젝트 형식입니다.")
    tracks = value.get("tracks")
    if not isinstance(tracks, list) or len(tracks) > len(TRACKS):
        raise ValueError("프로젝트의 트랙 정보가 손상됐습니다.")
    if any(not isinstance(name, str) or name not in TRACKS for name in tracks) or len(set(tracks)) != len(tracks):
        raise ValueError("프로젝트의 트랙 이름이 올바르지 않습니다.")
    duration = value.get("duration")
    if type(duration) not in (int, float) or not math.isfinite(duration) or not 0 < duration <= MAX_SECONDS:
        raise ValueError("프로젝트 음원 길이가 올바르지 않습니다.")
    return value


def save_project(manifest, source, stems, destination):
    manifest = Path(manifest)
    source = Path(source)
    stems = Path(stems)
    destination = Path(destination)
    with manifest.open("rb") as file:
        value = manifest_data(file.read(MAX_MANIFEST + 1))
    ffmpeg, probe = decoder_paths()
    validate_duration(source, probe)
    with tempfile.TemporaryDirectory(prefix="FretFlow-project-") as temp:
        wav = Path(temp) / "source.wav"
        progress(0.10, "프로젝트 원본 음원을 준비하는 중")
        subprocess.run([ffmpeg, "-nostdin", "-v", "error", "-protocol_whitelist", "file,pipe",
                        "-i", str(source), "-map", "0:a:0", "-t", str(MAX_SECONDS), "-ar", "44100",
                        "-ac", "2", "-c:a", "pcm_s16le", str(wav)], check=True, timeout=120)
        entries = [(wav, "source.wav")] + [(stems / (name + ".wav"), name + ".wav") for name in value["tracks"]]
        if any(not file.is_file() or not 0 < file.stat().st_size <= MAX_AUDIO for file, _ in entries):
            raise ValueError("프로젝트에 포함할 오디오 파일을 확인하세요.")
        disk_file = tempfile.NamedTemporaryFile(dir=destination.parent, prefix=".fretflow-", delete=False)
        staging = Path(disk_file.name)
        disk_file.close()
        try:
            with ZipFile(staging, "w", compression=ZIP_STORED) as archive:
                archive.write(manifest, "manifest.json")
                for index, (file, name) in enumerate(entries):
                    archive.write(file, name)
                    progress(0.25 + 0.73 * (index + 1) / len(entries), "분리 트랙과 악보를 저장하는 중")
            os.replace(staging, destination)
        finally:
            staging.unlink(missing_ok=True)


def read_project(source, destination):
    destination = Path(destination)
    with ZipFile(source, "r") as archive:
        files = archive.infolist()
        entries = {entry.filename: entry for entry in files}
        if len(files) != len(entries) or len(entries) > len(TRACKS) + 2:
            raise ValueError("프로젝트의 파일 목록이 손상됐습니다.")
        manifest = entries.get("manifest.json")
        if not manifest or manifest.file_size > MAX_MANIFEST:
            raise ValueError("프로젝트 정보가 없습니다.")
        data = archive.read(manifest)
        value = manifest_data(data)
        if value.get("scoreOnly"):
            raise ValueError("악보 전용 파일은 ‘로컬 악보 작업판’의 ‘프로젝트 열기’에서 선택하세요.")
        names = ["source.wav"] + [name + ".wav" for name in value["tracks"]]
        if set(entries) != set(names + ["manifest.json"]):
            raise ValueError("프로젝트의 음원 구성이 올바르지 않습니다.")
        if any(not 0 < entries[name].file_size <= MAX_AUDIO for name in names):
            raise ValueError("프로젝트 오디오의 크기가 올바르지 않습니다.")
        for index, name in enumerate(names):
            with archive.open(entries[name]) as reader, (destination / name).open("xb") as writer:
                shutil.copyfileobj(reader, writer, length=1024 * 1024)
            progress((index + 1) / (len(names) + 1), "프로젝트 음원을 여는 중")
        (destination / "manifest.json").write_bytes(data)
    return value


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)
    pack = sub.add_parser("save")
    for option in ("manifest", "source", "stems", "destination"):
        pack.add_argument("--" + option, required=True, type=Path)
    unpack = sub.add_parser("open")
    for option in ("source", "destination"):
        unpack.add_argument("--" + option, required=True, type=Path)
    options = parser.parse_args()

    def cancel(*_):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, cancel)
    try:
        if options.command == "save":
            save_project(options.manifest, options.source, options.stems, options.destination)
        else:
            read_project(options.source, options.destination)
        emit("complete", progress=1)
        return 0
    except KeyboardInterrupt:
        return 130
    except Exception as error:
        emit("error", message="프로젝트를 처리할 수 없어요. " + str(error)[:180])
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
