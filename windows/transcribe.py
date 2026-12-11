"""Windows용 기타·베이스 단음 전사와 16분음표 박자 격자."""
import math
import uuid
import wave

TUNING = {"bass": [28, 33, 38, 43], "guitar": [40, 45, 50, 55, 59, 64]}
LENGTHS = (1, 2, 3, 4, 6, 8, 12, 16)


def audio_signal(file):
    import numpy as np
    with wave.open(str(file), "rb") as wav:
        signal = np.frombuffer(wav.readframes(wav.getnframes()), dtype="<i2").reshape(-1, wav.getnchannels())
        return signal[::4].mean(axis=1).astype("float32") / 32768, wav.getframerate() / 4


def beat_grid(signal, rate):
    import numpy as np
    hop = int(rate / 50)
    blocks = signal[:len(signal) // hop * hop].reshape(-1, hop)
    if len(blocks) < 100:
        return 120.0, 0.0, False
    power = np.sqrt(np.mean(blocks ** 2, axis=1))
    flux = np.maximum(0, power[2:] - np.maximum(power[1:-1], power[:-2]) - power.max() * 0.012)
    total = float(np.dot(flux, flux))
    if total <= 0.00001:
        return 120.0, 0.0, False
    step = hop / rate

    def correlation(lag):
        return float(np.dot(flux[:-lag], flux[lag:])) / total if lag < len(flux) else 0.0
    candidates = range(int(60 / 210 / step), int(60 / 55 / step) + 1)
    def weight(lag):
        return correlation(lag) + 0.38 * correlation(lag * 2) - 0.11 * abs(math.log2(60 / (lag * step * 114)))
    lag = max(candidates, key=weight)
    if weight(lag) < 0.11:
        return 120.0, 0.0, False
    a, b, c = (correlation(lag + i) for i in (-1, 0, 1))
    curve = a - 2 * b + c
    refine = max(-0.5, min(0.5, 0.5 * (a - c) / curve)) if curve < -0.000001 else 0
    period = (lag + refine) * step
    phase = np.zeros(24)
    bins = np.rint((np.arange(2, 2 + len(flux)) * step / period % 1) * 24).astype(int) % 24
    np.add.at(phase, bins, flux)
    offset = int(phase.argmax()) * period / 24
    return round(60 / period, 1), offset - period if offset > 0.025 else offset, True


def transcribe(file, source, instrument):
    import numpy as np
    signal, rate = audio_signal(file)
    original, original_rate = audio_signal(source)
    tuning = TUNING[instrument]
    bpm, offset, detected = beat_grid(original, original_rate)
    if not detected:
        bpm, offset, detected = beat_grid(signal, rate)
    unit = 15 / bpm
    hop = int(rate / 50)
    length = 1024
    pad = np.pad(signal, length // 2)
    lower = max(3, int(rate / (440 * 2 ** ((tuning[-1] + 24 - 69) / 12))))
    upper = min(length // 2, int(rate / (440 * 2 ** ((tuning[0] - 70) / 12))))
    lags = np.arange(1, upper + 2)
    pitches = []
    volumes = []
    floor = max(0.00035, min(0.002, float(np.max(np.abs(signal))) * 0.016))
    for start in range(0, len(signal), hop):
        frame = pad[start:start + length]
        frame = frame - frame.mean()
        rms = float(np.sqrt(np.mean(signal[start:start+hop] ** 2)))
        volumes.append(rms)
        pitch = None
        if rms > floor:
            fft = np.fft.rfft(frame, n=2048)
            ac = np.fft.irfft(fft * fft.conj(), n=2048)
            energy = np.r_[0, np.cumsum(frame ** 2)]
            diff = np.maximum(0, energy[length - lags] + energy[length] - energy[lags] - 2 * ac[lags])
            diff /= length - lags
            cmnd = np.r_[1, diff * lags / np.maximum(1e-12, np.cumsum(diff))]
            choices = np.flatnonzero((cmnd[1:-1] < cmnd[:-2]) & (cmnd[1:-1] <= cmnd[2:]) & (cmnd[1:-1] < 0.16)) + 1
            for lag in choices:
                if lower <= lag <= upper:
                    a, b, c = cmnd[lag - 1:lag + 2]
                    correction = 0.5 * (a - c) / max(1e-12, a - 2*b + c)
                    value = 69 + 12 * math.log2(rate / (lag + correction) / 440)
                    if tuning[0] <= round(value) <= tuning[-1] + 24:
                        pitch = value
                        break
        pitches.append(pitch)
    midi = [round(note) if note is not None else None for note in pitches]
    smoothed = midi.copy()
    for index in range(1, len(midi) - 1):
        if midi[index-1] is not None and midi[index-1] == midi[index+1]:
            smoothed[index] = midi[index-1]
    notes = []
    previous = None
    index = 0
    while index < len(smoothed):
        sound = smoothed[index]
        end = index + 1
        while end < len(smoothed) and smoothed[end] == sound:
            if (sound is not None and end - index >= 5 and end >= 3 and end + 1 < len(smoothed)
                    and volumes[end] > max(volumes[end-3:end]) * 2.2):
                break
            end += 1
        if sound is not None and end - index >= 2:
            positions = [(string, sound - open_midi) for string, open_midi in enumerate(tuning)
                         if 0 <= sound - open_midi <= 24]
            if previous and index - previous[2] <= 5:
                string, fret = min(positions, key=lambda p: abs(p[0]-previous[0])*.8
                                   + abs(p[1]-previous[1])*.5 + p[1]*.035)
            else:
                string, fret = min(positions, key=lambda p: p[1])
            slide = False
            if previous and string == previous[0] and previous[1] > 0 and fret > 0 and fret != previous[1] and index - previous[2] <= 4:
                old = tuning[string] + previous[1]
                lo, hi = sorted((old, sound))
                path = [v for v in pitches[max(0, index-4):index+4] if v is not None and lo+.18 < v < hi-.18]
                slide = len(path) >= 2 and max(path)-min(path) >= .2
            frets = [None] * len(tuning)
            frets[string] = fret
            start = max(0, round(((index - .5)*hop/rate - offset)/unit))
            hold = min(LENGTHS, key=lambda n: abs(n-(end-index)*hop/rate/unit))
            notes.append(dict(id=str(uuid.uuid4()), tick=start, length=hold, frets=frets, slide=slide))
            previous = (string, fret, end)
        index = end
    return dict(instrument=instrument, duration=len(signal)/rate, bpm=bpm, offset=offset,
                tempoDetected=detected, beatsPerBar=4, notes=notes)
