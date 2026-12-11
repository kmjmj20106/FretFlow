#!/usr/bin/env python3
"""Benchmark the installed FretServer on labeled GADA WAVs over loopback TCP."""

import argparse
import csv
from collections import Counter
import io
import math
from pathlib import Path, PurePosixPath
import select
import socket
import struct
import subprocess
import wave
from zipfile import ZipFile

import numpy as np

from test_tcp import response


RATE = 22_050
WINDOW = 8_192
HOP = 2_048
ONSET_BLOCK = 128
DEADLINE_SECONDS = 1.25
ACOUSTIC = {"TBJ0BS", "VintageV300VSB"}
BASS = {"EpiBass", "EpiSGBass", "QuintusBass"}
ENHARMONIC = {"Db": "C#", "D#": "Eb", "Gb": "F#", "G#": "Ab", "A#": "Bb"}
FIELDNAMES = (
    "source", "filename", "instrument", "kind", "expected", "first_chord", "outcome",
    "confirmation_ms", "windows",
)


def canonical(name):
    suffix = "m" if name.endswith("m") else ""
    root = name[:-1] if suffix else name
    return ENHARMONIC.get(root, root) + suffix


def decode_wav(file, name):
    with wave.open(file, "rb") as source:
        width = source.getsampwidth()
        rate = source.getframerate()
        if width != 4 or source.getnchannels() != 1:
            raise ValueError(f"Expected 32-bit mono PCM in {name}")
        samples = np.frombuffer(source.readframes(source.getnframes()), dtype="<i4").astype(np.float32)
    return samples / np.float32(2**31), rate


def onset_sample(samples):
    """First 128-sample RMS block above 15% of the highest block RMS."""
    blocks = samples[:len(samples) // ONSET_BLOCK * ONSET_BLOCK].reshape(-1, ONSET_BLOCK)
    if not len(blocks):
        return 0
    power = np.mean(blocks * blocks, axis=1)
    hits = np.flatnonzero(power > np.max(power) * 0.15**2)
    return int(hits[0]) * ONSET_BLOCK if len(hits) else 0


def live_windows(samples, rate, onset):
    # Match LiveAudioWindows.swift in native input-sample coordinates.
    ratio = rate / RATE
    positions = np.arange(WINDOW, dtype=np.float64) * ratio
    lower = positions.astype(np.int64)
    upper = lower + 1
    mix = (positions - lower).astype(np.float32)
    count = math.ceil(positions[-1]) + 1
    upper = np.minimum(upper, count - 1)
    hop = math.floor(HOP * ratio + 0.5)
    last_end = min(len(samples), onset + int(DEADLINE_SECONDS * rate))
    for end in range(count, last_end + 1, hop):
        window = samples[end - count:end]
        pcm = window[lower] + (window[upper] - window[lower]) * mix
        yield end, pcm.astype("<f4", copy=False)


def detect(name, file, conn, sequence):
    samples, rate = decode_wav(file, name)
    onset = onset_sample(samples)
    previous = None
    frame = 0
    for frame, (end, pcm) in enumerate(live_windows(samples, rate, onset), 1):
        sequence += 1
        body = struct.pack(">BII", 1, sequence, RATE) + pcm.tobytes()
        conn.sendall(struct.pack(">I", len(body)) + body)
        reply = response(conn)
        if reply["sequence"] != sequence or reply["receivedBytes"] != len(body) + 4:
            raise RuntimeError(f"Unexpected TCP response for {name}")
        chord = reply["analysis"].get("chord")
        if chord is not None and chord == previous:
            return chord, max(0, (end - onset) * 1000 / rate), frame, sequence
        previous = chord
    return None, None, frame, sequence


def evaluate_recording(source, name, handle, conn, sequence):
    instrument, label, *_ = PurePosixPath(name).stem.split("_")
    kind = "bass" if instrument in BASS else "acoustic" if instrument in ACOUSTIC else "electric"
    expected = canonical(label)
    detected, milliseconds, windows, sequence = detect(name, handle, conn, sequence)
    if kind == "bass":
        outcome = "rejected" if detected is None else "false_chord"
    else:
        outcome = "correct" if detected == expected else "missed" if detected is None else "wrong"
    return {
        "source": source, "filename": name, "instrument": instrument, "kind": kind,
        "expected": expected, "first_chord": detected, "outcome": outcome,
        "confirmation_ms": f"{milliseconds:.2f}" if milliseconds is not None else "",
        "windows": windows,
    }, sequence


def evaluate(args, conn, writer):
    counts = Counter()
    sequence = 0
    with ZipFile(args.archive) as archive:
        names = sorted(
            name for name in archive.namelist()
            if name.lower().endswith(".wav") and "__MACOSX" not in name.split("/")
        )
        for index, name in enumerate(names, 1):
            row, sequence = evaluate_recording("archive", name, io.BytesIO(archive.read(name)), conn, sequence)
            writer.writerow(row)
            counts[row["kind"], row["outcome"]] += 1
            if index % 500 == 0:
                print(f"Processed {index}/{len(names)} archive recordings", flush=True)
    if args.demo_dir:
        demos = sorted(
            path for path in args.demo_dir.glob("*.wav") if path.name.split("_")[0] in ACOUSTIC
        )
        for path in demos:
            with path.open("rb") as file:
                row, sequence = evaluate_recording("demo", path.name, file, conn, sequence)
            writer.writerow(row)
            counts[row["kind"], row["outcome"]] += 1
    for (kind, outcome), count in sorted(counts.items()):
        print(f"{kind:8s} {outcome:11s} {count:5d}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, help="The GADA data_repaired.zip archive")
    parser.add_argument("--server", type=Path, required=True, help="Path to the FretServer executable")
    parser.add_argument("--demo-dir", type=Path, help="Supplemental acoustic WAVs from the GADA demo")
    parser.add_argument("--output", type=Path, required=True, help="Write one result per recording to this CSV")
    args = parser.parse_args()
    server = subprocess.Popen([str(args.server.resolve()), "--port", "0"], stdout=subprocess.PIPE, text=True)
    try:
        if not select.select([server.stdout], [], [], 8)[0]:
            raise RuntimeError("FretServer startup timed out")
        fields = server.stdout.readline().split()
        if len(fields) != 2 or fields[0] != "READY":
            raise RuntimeError("FretServer did not announce a port")
        with socket.create_connection(("127.0.0.1", int(fields[1])), timeout=5) as conn:
            with args.output.open("w", encoding="utf-8", newline="") as output:
                writer = csv.DictWriter(output, fieldnames=FIELDNAMES)
                writer.writeheader()
                evaluate(args, conn, writer)
    finally:
        server.terminate()
        try:
            server.wait(timeout=3)
        except subprocess.TimeoutExpired:
            server.kill()
            server.wait()


if __name__ == "__main__":
    main()
