#!/usr/bin/env python3
"""Separate guitar and bass locally with HTDemucs and the Mega-53 guitar heads."""

import argparse
import hashlib
import importlib.util
import json
import math
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import wave
from urllib.parse import parse_qs, urlsplit

RATE = 44_100
CHANNELS = 2
MAX_SECONDS = 480
MODEL_NAME = "5c90dfd2-34c22ccb.th"
MODEL_SHA256 = "34c22ccb381c6f9fdbf324f04e1e2fe21aaaf293f5ded163a162697ff9a02ddd"
SPECIALISTS = (
    ("acoustic-guitar", "fa386b2e7b1ea4f12b9b5c557444c0dc78648ef4ee299de2759d86457e182b3e"),
    ("electric-guitar", "cd506bfce9474f91a31001967f2c4935ce4e67f643da3df20d04058da927c553"),
    ("digital-piano", "481c741ff36208c9b11860297ff5c9a502873662724d35a437bf64aaade890bd"),
    ("synth", "04749df7e2fab770a0d26bf9aa4850c1a6cd89547fc8bfe9c9d223602c0afb82"),
    ("brass", "e7d7bf86a031f3253019ff9dc424485d8085946fc428ab66522c568ee17b8027"),
)
ROFORMER_FILES = (
    ("bs_roformer.py", "e6b3643ae040e63d77730313341109ca123c14f05f5a98b27a48e497b9ae3d70"),
    ("attend.py", "0459d799ade55541df2994b0becf7aec12214491360c5a06e346f6d615eaed15"),
)
DEFAULT_RUNTIME = Path.home() / "Library" / "Application Support" / "FretFlow" / "Separation"


class SeparationError(Exception):
    pass


def youtube_video(url):
    parsed = urlsplit(url)
    host = parsed.netloc.lower()
    path = parsed.path.strip("/").split("/")
    video = None
    if parsed.scheme == "https":
        if host == "youtu.be" and len(path) == 1:
            video = path[0]
        elif host in ("youtube.com", "www.youtube.com", "m.youtube.com"):
            if path == ["watch"]:
                video = parse_qs(parsed.query).get("v", [None])[0]
            elif len(path) == 2 and path[0] in ("shorts", "live", "embed"):
                video = path[1]
    if not video or not re.fullmatch(r"[a-zA-Z0-9_-]{11}", video):
        raise SeparationError("YouTube 동영상 링크를 입력하세요.")
    return "https://www.youtube.com/watch?v=" + video


def import_youtube(url, output, ffmpeg, ffprobe):
    import numpy as np

    url = youtube_video(url)
    downloader = shutil.which("yt-dlp")
    if not downloader or not shutil.which("deno"):
        raise SeparationError("YouTube를 쓰려면 터미널에서 brew install yt-dlp deno를 실행하세요.")
    options = [downloader, "--ignore-config", "--no-playlist", "--no-warnings", "--no-progress",
               "--socket-timeout", "15", "--retries", "2", "--format", "bestaudio", "--js-runtimes", "deno"]
    progress(0.08, "YouTube 길이를 확인하는 중")
    metadata = subprocess.run(options + ["--dump-single-json", "--skip-download", "--", url],
                              capture_output=True, timeout=90)
    if metadata.returncode:
        raise SeparationError("YouTube 음원 정보를 읽을 수 없어요. 공개 링크인지 확인하세요.")
    info = json.loads(metadata.stdout)
    seconds = info.get("duration")
    if not isinstance(seconds, (int, float)) or not 0 < seconds <= MAX_SECONDS or info.get("is_live"):
        raise SeparationError("길이가 8분 이하인 공개 YouTube 녹화 영상을 선택하세요.")
    output.mkdir(parents=True, exist_ok=True)
    progress(0.35, "YouTube 음원을 받는 중")
    result = subprocess.run(options + ["--max-filesize", "125M", "--output", str(output / "download.%(ext)s"),
                                       "--", url], capture_output=True, timeout=180)
    files = [file for file in output.glob("download.*") if not file.name.endswith((".part", ".ytdl"))]
    if result.returncode or len(files) != 1:
        raise SeparationError("YouTube 음원을 받을 수 없어요. 접근 제한과 yt-dlp 버전을 확인하세요.")
    progress(0.8, "재생 가능한 음원으로 변환하는 중")
    pcm = decode(files[0], ffmpeg, ffprobe)
    with wave.open(str(output / "source.wav"), "wb") as wav:
        wav.setparams((CHANNELS, 2, RATE, 0, "NONE", "not compressed"))
        samples = np.frombuffer(pcm, dtype="<f4")
        for start in range(0, samples.size, RATE * CHANNELS * 10):
            block = samples[start:start + RATE * CHANNELS * 10]
            wav.writeframesraw(np.rint(np.clip(block, -1, 1) * 32767).astype("<i2").tobytes())
    title = info.get("title")
    if isinstance(title, str):
        (output / "title.txt").write_text(" ".join(title.split())[:180], encoding="utf-8")
    files[0].unlink()


def emit(kind, **payload):
    # Windows의 콘솔 코드 페이지와 무관하게 읽을 수 있는 JSON을 출력한다.
    print(json.dumps({"type": kind, **payload}), flush=True)


def progress(value, message):
    emit("progress", progress=value, message=message)


def decoder_paths():
    # Finder-launched apps do not normally inherit the user's Homebrew PATH.
    search = os.pathsep.join([os.environ.get("PATH", ""), "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"])
    ffmpeg = shutil.which("ffmpeg", path=search)
    ffprobe = shutil.which("ffprobe", path=search)
    if not ffmpeg or not ffprobe:
        raise SeparationError("음원 분리에 FFmpeg가 필요합니다. 설치 안내를 확인하세요.")
    return ffmpeg, ffprobe


def verify_file(path, expected_digest):
    if not path.is_file():
        raise SeparationError("음원 분리 모델이 설치되지 않았어요. 분리 엔진을 다시 설치하세요.")
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1 << 20), b""):
            digest.update(block)
    if digest.hexdigest() != expected_digest:
        raise SeparationError("음원 분리 모델이 손상됐어요. 분리 엔진을 다시 설치하세요.")
    return path


def validate_duration(source, ffprobe):
    probe = subprocess.run(
        [ffprobe, "-v", "error", "-protocol_whitelist", "file,pipe", "-select_streams", "a:0",
         "-show_entries", "stream=duration:format=duration", "-of", "json", str(source)],
        check=False, capture_output=True, timeout=30,
    )
    if probe.returncode:
        raise SeparationError("오디오 파일을 읽을 수 없습니다.")
    info = json.loads(probe.stdout)
    streams = info.get("streams", [])
    if not streams:
        raise SeparationError("파일에 오디오 트랙이 없습니다.")
    for metadata in [streams[0], info.get("format", {})]:
        try:
            duration = float(metadata.get("duration"))
        except (TypeError, ValueError):
            continue
        if math.isfinite(duration):
            if duration > MAX_SECONDS:
                raise SeparationError("8분 이하의 오디오 파일을 선택하세요.")
            return


def decode(source, ffmpeg, ffprobe):
    if not source.is_file():
        raise SeparationError("선택한 오디오 파일을 찾을 수 없습니다.")
    validate_duration(source, ffprobe)
    # Decode just beyond the limit to catch inaccurate container durations.
    result = subprocess.run(
        [ffmpeg, "-nostdin", "-hide_banner", "-loglevel", "error",
         "-protocol_whitelist", "file,pipe", "-i", str(source), "-map", "0:a:0",
         "-t", str(MAX_SECONDS + 0.1), "-ac", str(CHANNELS), "-ar", str(RATE),
         "-c:a", "pcm_f32le", "-f", "f32le", "pipe:1"],
        check=False, capture_output=True, timeout=90,
    )
    if result.returncode:
        raise SeparationError("지원하지 않거나 손상된 오디오 파일입니다.")
    frames = len(result.stdout) // (CHANNELS * 4)
    if frames > MAX_SECONDS * RATE:
        raise SeparationError("8분 이하의 오디오 파일을 선택하세요.")
    if frames == 0:
        raise SeparationError("재생 가능한 오디오가 없습니다.")
    return result.stdout


def mix_tensor(pcm):
    import numpy as np
    import torch

    # Avoid blocking the live chord analyzer with a fully saturated CPU.
    torch.set_num_threads(min(6, max(1, os.cpu_count() or 1)))
    torch.set_num_interop_threads(1)
    mix = torch.from_numpy(np.frombuffer(pcm, dtype="<f4").copy()).reshape(-1, CHANNELS).T.contiguous()
    if not torch.isfinite(mix).all():
        raise SeparationError("오디오에 유효하지 않은 샘플이 들어 있습니다.")
    return mix


def overlap_add(mix, segment, predict, stem_count, start_progress, end_progress, message, overlap_ratio=0.5):
    import torch

    frames = mix.shape[-1]
    hop = int(segment * (1 - overlap_ratio))
    overlap = segment - hop
    offsets = range(0, max(frames - overlap, 1), hop)
    fade_in = torch.linspace(0, math.pi / 2, overlap).sin().square()
    fade_out = 1 - fade_in
    outputs = torch.zeros(stem_count, CHANNELS, frames)
    with torch.inference_mode():
        for index, start in enumerate(offsets):
            end = min(start + segment, frames)
            stems = predict(start, end).cpu()
            if start > 0:
                stems[..., :overlap] *= fade_in
            if end < frames:
                stems[..., -overlap:] *= fade_out
            outputs[..., start:end] += stems
            value = start_progress + (end_progress - start_progress) * (index + 1) / len(offsets)
            progress(value, message)
    return outputs


def extract_demucs_stems(mix, model_file, device, fast):
    import torch
    from demucs.apply import TensorChunk, apply_model
    from demucs.states import load_model

    names = ("guitar", "bass", "vocals", "drums", "piano") if fast else ("bass", "vocals", "drums", "piano")
    message = "기타·리듬·보컬을 분리하는 중" if fast else "베이스·드럼·보컬을 분리하는 중"
    progress(0.09, message)
    # The original checkpoint contains Python class metadata. Load only after
    # verify_file has verified the exact official file.
    package = torch.load(model_file, map_location="cpu", weights_only=False)
    model = load_model(package).to(device).eval()
    del package
    if model.samplerate != RATE or model.audio_channels != CHANNELS:
        raise SeparationError("현재 앱과 호환되지 않는 분리 모델입니다.")
    stem_ids = [model.sources.index(name) for name in names]
    center = mix.mean()
    # Use both channels for the scale even when a stereo recording is out of phase.
    normalized = mix - center
    scale = normalized.square().mean().sqrt()
    if scale.item() < 1e-8:
        return dict(zip(names, torch.zeros(len(names), CHANNELS, mix.shape[-1])))
    normalized.div_(scale)

    def predict(start, end):
        chunk = TensorChunk(normalized.unsqueeze(0), offset=start, length=end - start)
        result = apply_model(model, chunk, shifts=0, split=False, device=device)
        return result[0, stem_ids]

    outputs = overlap_add(
        mix, int(RATE * float(model.segment)), predict, len(names),
        0.12, 0.93 if fast else 0.40, message,
    )
    return dict(zip(names, outputs.mul_(scale)))


def import_roformer(runtime):
    root = runtime / "roformer"
    for filename, digest in ROFORMER_FILES:
        verify_file(root / "models" / "bs_roformer" / filename, digest)
    sys.path.insert(0, str(root))
    from models.bs_roformer.bs_roformer import BSRoformer
    return BSRoformer


def extract_specialists(mix, architecture, checkpoints, device):
    import torch
    from torch.nn.functional import pad

    message = "기타와 건반을 구분하는 중"
    progress(0.43, message)
    # 단일 악기 체크포인트의 공통 본체에 악기별 마스크를 연결한다.
    model = architecture(
        dim=256, depth=12, stereo=True, num_stems=len(checkpoints), time_transformer_depth=1,
        freq_transformer_depth=1, mlp_expansion_factor=2,
        freqs_per_bands=(2,) * 24 + (4,) * 12 + (12,) * 8 + (24,) * 8 + (48,) * 8 + (128, 129),
        # MPS cannot apply the upstream complex-valued DC filter.
        zero_dc=device != "mps",
    ).eval()
    weights = torch.load(checkpoints[0], map_location="cpu", weights_only=True)
    prefix = "mask_estimators.0."
    for index, checkpoint in enumerate(checkpoints[1:], start=1):
        state = torch.load(checkpoint, map_location="cpu", weights_only=True)
        if any(not torch.equal(weights[key], value) for key, value in state.items() if not key.startswith(prefix)):
            raise SeparationError("악기 모델의 공통 가중치가 일치하지 않습니다.")
        weights.update({key.replace(prefix, f"mask_estimators.{index}.", 1): value
                        for key, value in state.items() if key.startswith(prefix)})
        del state
    model.load_state_dict(weights, strict=True)
    del weights
    model.to(device)

    def predict(start, end):
        chunk = mix[:, start:end].unsqueeze(0)
        length = end - start
        if length < 2048:
            chunk = pad(chunk, (0, 2048 - length))
        return model(chunk.to(device))[0, :, :, :length]

    # Short overlapping windows bound the attention memory on notebook Macs.
    result = overlap_add(mix, RATE * 4, predict, len(SPECIALISTS), 0.45, 0.88, message)
    return dict(zip((name for name, _ in SPECIALISTS), result))


def level_by_window(signal):
    import torch

    width = RATE // 4
    count = signal.shape[-1] // width
    if not count:
        return signal.square().mean().sqrt().reshape(1)
    return signal[:, :count * width].reshape(CHANNELS, count, width).square().mean((0, 2)).sqrt()


def present_stems(stems, mix):
    import torch

    reference = level_by_window(mix)
    threshold = torch.maximum(reference * 0.035, reference.amax() * 0.010).clamp_min(0.00035)
    retained = {}
    for name, stem in stems.items():
        level = level_by_window(stem)
        minimum_active = min(2, level.numel())
        if int((level > threshold).sum()) >= minimum_active:
            retained[name] = stem

    # 강한 악기의 복제에 가까운 약한 신호만 숨긴다. 파형 자체는 자르지 않는다.
    leakage_pairs = [(name, "keys", 0.45, 0.84) for name in ("guitar", "acoustic-guitar", "electric-guitar")]
    leakage_pairs += [("acoustic-guitar", "electric-guitar", 0.13, 0.58),
                      ("electric-guitar", "acoustic-guitar", 0.13, 0.58)]
    for quiet, loud, ratio, similarity_floor in leakage_pairs:
        if quiet not in retained or loud not in retained:
            continue
        secondary = retained[quiet][:, ::8].flatten()
        primary = retained[loud][:, ::8].flatten()
        a = torch.linalg.vector_norm(secondary)
        b = torch.linalg.vector_norm(primary)
        if a < b * ratio and abs(torch.dot(secondary, primary)) >= a * b * similarity_floor:
            isolated = level_by_window(retained[quiet]) > level_by_window(retained[loud]) * 0.55
            if not bool((isolated & (level_by_window(retained[quiet]) > threshold)).any()):
                del retained[quiet]
    return retained


def split_electric(stereo):
    import torch

    fft_size = 2048
    hop = 512
    segment = RATE * 10
    if stereo.shape[-1] < RATE:
        return {}
    window = torch.hann_window(fft_size)

    def spatial_bins(audio):
        spectrum = torch.stft(audio, fft_size, hop, window=window, return_complex=True)
        left, right = spectrum.abs()
        strength = (left.square() + right.square()).sqrt()
        balance = (right - left) / (right + left).clamp_min(1e-8)
        phase = (spectrum[0] * spectrum[1].conj()).real / (left * right).clamp_min(1e-8)
        return spectrum, strength, balance, phase

    histogram = torch.zeros(41)
    count = min(6, math.ceil(stereo.shape[-1] / segment))
    for start in torch.linspace(0, max(0, stereo.shape[-1] - segment), count).round().int().tolist():
        _, strength, balance, phase = spatial_bins(stereo[:, start:start + segment])
        # 좌우가 같은 위상으로 집중된 성분을 센다. 확산된 잔향은 덜 반영한다.
        valid = ((phase > 0.75) | (balance.abs() > 0.84)) & (strength > strength.amax() * 0.018)
        bins = ((balance[valid] + 1) * 20).round().long().clamp(0, 40)
        histogram.scatter_add_(0, bins, strength[valid].square())
    total = float(histogram.sum())
    if total <= 0:
        return {}
    candidates = []
    for index in range(41):
        lower = max(0, index - 2)
        upper = min(41, index + 3)
        core = float(histogram[lower:upper].sum())
        side = float(histogram[max(0, index - 5):min(41, index + 6)].sum()) - core
        if core >= total * 0.11 and core >= side * 1.8:
            candidates.append((core, index))
    peaks = []
    for _, index in sorted(candidates, reverse=True):
        if all(abs(index - other) >= 10 for other in peaks):
            peaks.append(index)
        if len(peaks) == 3:
            break
    if len(peaks) < 2:
        # 강한 좌·우 기타에 잔향이 섞일 때 위치가 넓게 퍼질 수 있다.
        left, middle, right = histogram[:12], histogram[12:29], histogram[29:]
        if min(float(left.sum()), float(right.sum())) < total * 0.18 or float(middle.sum()) > total * 0.46:
            return {}
        peaks = [int(left.argmax()), 29 + int(right.argmax())]
    centers = torch.tensor([index / 20 - 1 for index in sorted(peaks)])[:, None, None]

    def predict(start, end):
        length = end - start
        audio = stereo[:, start:end]
        if length < fft_size:
            audio = torch.nn.functional.pad(audio, (0, fft_size - length))
        spectrum, _, balance, _ = spatial_bins(audio)
        masks = torch.softmax(-((balance - centers) / 0.20).square(), dim=0)
        separated = spectrum.unsqueeze(0) * masks[:, None]
        return torch.istft(separated.flatten(0, 1), fft_size, hop, window=window,
                           length=audio.shape[-1]).reshape(len(peaks), CHANNELS, -1)[..., :length]

    result = overlap_add(stereo, segment, predict, len(peaks), 0.90, 0.94, "일렉기타의 스테레오 위치를 확인하는 중")
    return {f"electric-guitar-{index + 1}": stem for index, stem in enumerate(result)}


def write_outputs(stems, output):
    import numpy as np

    progress(0.95, "감지된 트랙을 저장하는 중")
    output.mkdir(parents=True, exist_ok=True)
    peaks = [float(stem.abs().max()) for stem in stems.values()]
    if any(not math.isfinite(peak) for peak in peaks):
        raise SeparationError("분리 결과에 유효하지 않은 샘플이 있습니다.")
    gain = min(1.0, 0.999 / max([1e-8] + peaks))
    for name, stem in stems.items():
        target = output / f"{name}.wav"
        working = target.with_suffix(".wav.part")
        with wave.open(str(working), "wb") as wav:
            wav.setnchannels(CHANNELS)
            wav.setsampwidth(2)
            wav.setframerate(RATE)
            # Bound memory during long exports.
            for start in range(0, stem.shape[-1], RATE * 10):
                block = stem[:, start:start + RATE * 10].T.contiguous().numpy()
                pcm = np.rint(block * (gain * 32767)).astype("<i2")
                wav.writeframesraw(pcm.tobytes())
        working.replace(target)


def cancel(_signal, _frame):
    raise KeyboardInterrupt


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--youtube")
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--mode", choices=("detailed", "fast"), default="detailed",
                        help="detailed: acoustic guitar, electric guitar and bass; fast: guitar and bass")
    parser.add_argument("--device", choices=("cpu", "mps"), default="cpu")
    args = parser.parse_args()
    if not args.check and (args.output is None or bool(args.input) == bool(args.youtube)):
        parser.error("--output and exactly one of --input / --youtube are required")
    signal.signal(signal.SIGTERM, cancel)

    runtime = Path(os.environ.get("FRETFLOW_SEPARATION_RUNTIME", str(DEFAULT_RUNTIME))).expanduser()
    try:
        ffmpeg, ffprobe = decoder_paths()
        if args.youtube:
            import_youtube(args.youtube, args.output.resolve(), ffmpeg, ffprobe)
            emit("complete", progress=1.0)
            return 0
        if not args.check:
            progress(0.02, "오디오 형식과 길이를 확인하는 중")
            pcm = decode(args.input.resolve(), ffmpeg, ffprobe)
        if any(importlib.util.find_spec(module) is None for module in ("demucs", "torch", "torchaudio", "numpy")):
            raise SeparationError("음원 분리 엔진이 설치되지 않았습니다. 설치 안내를 확인하세요.")
        if args.device == "mps":
            import torch
            if not torch.backends.mps.is_available():
                raise SeparationError("이 Mac에서는 Metal 가속을 사용할 수 없어요.")
        model_file = verify_file(runtime / "models" / MODEL_NAME, MODEL_SHA256)
        fast = args.mode == "fast"
        if not fast:
            architecture = import_roformer(runtime)
            checkpoints = [
                verify_file(runtime / "models" / (name + ".ckpt"), digest)
                for name, digest in SPECIALISTS
            ]
        if not args.check:
            mix = mix_tensor(pcm)
            del pcm
            stems = extract_demucs_stems(mix, model_file, args.device, fast)
            if not fast:
                stems.update(extract_specialists(mix, architecture, checkpoints, args.device))
                piano, electric_piano = stems.pop("piano"), stems.pop("digital-piano")
                # 비슷한 피아노 추정치를 중복 합산하지 않는다.
                piano = piano if level_by_window(piano).mean() >= level_by_window(electric_piano).mean() else electric_piano
                stems["keys"] = piano + stems.pop("synth") + stems.pop("brass")
                del piano, electric_piano
            else:
                stems["keys"] = stems.pop("piano")
            stems = present_stems(stems, mix)
            if "electric-guitar" in stems:
                split = split_electric(stems["electric-guitar"])
                if split:
                    del stems["electric-guitar"]
                    stems.update(split)
            write_outputs(stems, args.output.resolve())
        emit("complete", progress=1.0)
        return 0
    except KeyboardInterrupt:
        return 130
    except SeparationError as error:
        emit("error", message=str(error))
        return 1
    except Exception as error:
        print(f"{type(error).__name__}: {error}", file=sys.stderr)
        emit("error", message="음원 분리 중 오류가 발생했습니다. 파일이나 설치 상태를 확인하세요.")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
