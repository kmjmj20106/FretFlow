#!/usr/bin/env python3
"""Exercise the real Swift backend over TCP. Python's standard library only."""
import argparse
import json
import math
import select
import socket
import struct
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VOICINGS = {
    "C": [48, 52, 55, 60, 64], "D": [50, 57, 62, 66],
    "E": [40, 47, 52, 56, 59, 64], "F": [41, 48, 53, 57, 60, 65],
    "G": [43, 47, 50, 55, 59, 67], "A": [45, 52, 57, 61, 64],
    "Am": [45, 52, 57, 60, 64], "Dm": [50, 57, 62, 65],
    "Em": [40, 47, 52, 55, 59, 64], "Bm": [47, 54, 59, 62, 66],
    "C7": [48, 52, 58, 60, 64], "Cmaj7": [48, 52, 55, 59, 64],
    "D7": [50, 57, 60, 66], "Dmaj7": [50, 57, 61, 66],
    "G7": [43, 47, 50, 55, 59, 65], "Gmaj7": [43, 47, 50, 55, 59, 66],
    "Am7": [45, 52, 55, 60, 64], "Dm7": [50, 57, 60, 65],
    "F#m": [42, 49, 54, 57, 61, 66], "Bb": [46, 53, 58, 62, 65],
    "Dsus4": [50, 57, 62, 67], "Csus2": [48, 50, 55, 62, 67],
    "Cadd9": [48, 52, 55, 62, 67], "Eadd9": [40, 47, 54, 56, 59, 64],
}
ROOT_NAMES = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
# Independent theory-based fixtures, separate from the Swift guitar-shape generator.
INTERVALS = {"": [0, 4, 7], "m": [0, 3, 7], "7": [0, 4, 7, 10],
             "maj7": [0, 4, 7, 11], "m7": [0, 3, 7, 10],
             "sus2": [0, 2, 7], "sus4": [0, 5, 7], "add9": [0, 4, 7, 14]}


def packet(sequence, notes=None, sample_count=16384):
    # Independent sustained-tone fixture with phases and harmonics.
    samples = [0.0] * sample_count
    for string, note in enumerate(notes or []):
        frequency = 440 * 2 ** ((note - 69) / 12)
        for index in range(len(samples)):
            time = index / 22050
            samples[index] += 0.07 * (
                math.sin(2 * math.pi * frequency * time + string * 0.3)
                + 0.22 * math.sin(4 * math.pi * frequency * time)
                + 0.09 * math.sin(6 * math.pi * frequency * time)
            )
    body = struct.pack(">BII", 1, sequence, 22050) + struct.pack(f"<{sample_count}f", *samples)
    return struct.pack(">I", len(body)) + body


def exact(sock, count):
    result = b""
    while len(result) < count:
        chunk = sock.recv(count - len(result))
        if not chunk:
            raise AssertionError("Unexpected TCP EOF")
        result += chunk
    return result


def response(sock):
    length = struct.unpack(">I", exact(sock, 4))[0]
    assert 0 < length <= 1048576
    return json.loads(exact(sock, length))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--server", type=Path, default=ROOT / ".build/debug/FretServer")
    args = parser.parse_args()
    process = subprocess.Popen([str(args.server), "--port", "0"], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        assert select.select([process.stdout], [], [], 8)[0], "Backend startup timed out"
        line = process.stdout.readline().decode().strip()
        assert line.startswith("READY "), line
        port = int(line.split()[1])

        def connect():
            return socket.create_connection(("127.0.0.1", port), timeout=5)

        with connect() as sock:
            # Deliberately split the length header and payload across writes.
            frame = packet(1, VOICINGS["C"])
            for segment in (frame[:1], frame[1:3], frame[3:7], frame[7:311], frame[311:]):
                sock.sendall(segment)
            result = response(sock)
            assert result["sequence"] == 1 and result["analysis"]["chord"] == "C", result
            assert result["receivedBytes"] == len(frame)
            print("PASS: fragmented TCP frame / binary PCM / C detection")

            # Two complete application messages in a single TCP send.
            sock.sendall(packet(2, VOICINGS["Am"]) + packet(3, VOICINGS["G"]))
            results = [response(sock), response(sock)]
            assert [r["sequence"] for r in results] == [2, 3]
            assert [r["analysis"]["chord"] for r in results] == ["Am", "G"]
            print("PASS: coalesced TCP messages / ordered matching responses")

            for sequence, (name, notes) in enumerate(VOICINGS.items(), start=4):
                sock.sendall(packet(sequence, notes))
                result = response(sock)
                assert result["sequence"] == sequence
                assert result["analysis"].get("chord") == name, (name, result)
                assert result["processingMs"] >= 0
            print(f"PASS: {len(VOICINGS)} guitar voicings, including original 10, through TCP")

            for sequence, (name, notes) in enumerate(VOICINGS.items(), start=200):
                frame = packet(sequence, notes, sample_count=8192)
                sock.sendall(frame)
                result = response(sock)
                assert result["sequence"] == sequence and result["receivedBytes"] == 32781, result
                assert result["analysis"].get("chord") == name, (name, result)
            print(f"PASS: {len(VOICINGS)} guitar voicings in shorter microphone frames")

            for root, name in enumerate(ROOT_NAMES):
                bass = 40 + (root - 4) % 12
                for offset, (suffix, intervals) in enumerate(INTERVALS.items()):
                    sequence = 100 + root * 8 + offset
                    sock.sendall(packet(sequence, [bass + i for i in intervals]))
                    result = response(sock)
                    assert result["sequence"] == sequence
                    assert result["analysis"].get("chord") == name + suffix, (name + suffix, result)
            print("PASS: all 96 root/type combinations, independently synthesized through TCP")

            sock.sendall(packet(20))
            assert response(sock)["analysis"]["status"] == "silence"
            print("PASS: silence produces no chord")

        # Invalid input must close its connection without killing the server.
        bad_frames = [struct.pack(">I", 0), struct.pack(">I", 1048577)]
        bad_body = struct.pack(">BII", 1, 30, 22050) + struct.pack("<4096f", *([float("nan")] * 4096))
        bad_frames.append(struct.pack(">I", len(bad_body)) + bad_body)
        for frame in bad_frames:
            with connect() as sock:
                sock.sendall(frame)
                try:
                    assert sock.recv(1) == b"", "Malformed frame was not rejected"
                except ConnectionResetError:
                    pass
        with connect() as sock:
            sock.sendall(packet(31, VOICINGS["Em"]))
            assert response(sock)["analysis"]["chord"] == "Em"
        print("PASS: invalid sizes / NaN rejection / fresh connection after errors")
        print("TCP integration: 7 groups passed. No microphone used.")
    finally:
        process.terminate()
        try:
            process.communicate(timeout=3)
        except subprocess.TimeoutExpired:
            process.kill()
            process.communicate()


if __name__ == "__main__":
    main()
