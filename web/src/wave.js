export const RATE = 44100;
export const MAX_SECONDS = 480;
export const MAX_WAVE_SIZE = 128 * 1024 * 1024;
export const GUITAR_CHANNELS = new Set(["mix", "left", "right"]);

export function waveFile(chunks, frames) {
  const header = new ArrayBuffer(44);
  const view = new DataView(header);
  const text = (at, word) => [...word].forEach((char, i) => view.setUint8(at + i, char.charCodeAt(0)));
  text(0, "RIFF"); view.setUint32(4, 36 + frames * 4, true); text(8, "WAVE");
  text(12, "fmt "); view.setUint32(16, 16, true); view.setUint16(20, 1, true);
  view.setUint16(22, 2, true); view.setUint32(24, RATE, true); view.setUint32(28, RATE * 4, true);
  view.setUint16(32, 4, true); view.setUint16(34, 16, true);
  text(36, "data"); view.setUint32(40, frames * 4, true);
  return new Blob([header, ...chunks], {type: "audio/wav"});
}

export function pcm16(x) { return Math.round(32767 * Math.max(-1, Math.min(1, x))); }

export function stereoWave(left, right) {
  const chunks = [];
  for (let start = 0; start < left.length; start += RATE) {
    const count = Math.min(RATE, left.length - start);
    const data = new Int16Array(count * 2);
    for (let i = 0; i < count; i++) {
      data[2 * i] = pcm16(left[start + i]);
      data[2 * i + 1] = pcm16(right[start + i]);
    }
    chunks.push(data);
  }
  return waveFile(chunks, left.length);
}

export async function waveInfo(blob) {
  if (!blob || blob.size < 44 || blob.size > MAX_WAVE_SIZE) throw new Error("프로젝트의 음원 크기를 읽을 수 없어요.");
  const bytes = await blob.slice(0, 65536).arrayBuffer();
  const view = new DataView(bytes);
  const text = (at, name) => [...name].every((char, i) => view.getUint8(at + i) === char.charCodeAt(0));
  const invalid = () => new Error("44.1 kHz 스테레오 PCM 프로젝트 파일을 확인하세요.");
  if (!text(0, "RIFF") || !text(8, "WAVE")) throw invalid();
  let format = false;
  for (let at = 12; at + 8 <= bytes.byteLength;) {
    const size = view.getUint32(at + 4, true);
    const body = at + 8;
    if (text(at, "fmt ") && size >= 16 && body + 16 <= bytes.byteLength) {
      format = view.getUint16(body, true) === 1 && view.getUint16(body + 2, true) === 2
        && view.getUint32(body + 4, true) === RATE && view.getUint16(body + 14, true) === 16;
    }
    if (text(at, "data") && format) {
      if (size === 0 || size % 4 || body + size > blob.size || size / 4 > RATE * MAX_SECONDS) throw invalid();
      return {start: body, frames: size / 4, duration: size / (4 * RATE)};
    }
    at = body + size + (size % 2);
  }
  throw invalid();
}

export async function monoSignal(blob, stride = 4, channel = "mix") {
  if (!GUITAR_CHANNELS.has(channel)) throw new Error("기타 타브 분석 채널을 확인하세요.");
  const left = Number(channel !== "right");
  const right = Number(channel !== "left");
  const scale = 32768 * (left + right);
  const {start, frames, duration} = await waveInfo(blob);
  const signal = new Float32Array(Math.ceil(frames / stride));
  const batch = RATE * 4;
  for (let from = 0; from < frames; from += batch) {
    const count = Math.min(batch, frames - from);
    const view = new Int16Array(await blob.slice(start + from * 4, start + (from + count) * 4).arrayBuffer());
    for (let i = 0; i < count; i += stride) {
      let mix = 0;
      const length = Math.min(stride, count - i);
      for (let j = 0; j < length; j++) mix += left * view[(i + j) * 2] + right * view[(i + j) * 2 + 1];
      signal[(from + i) / stride] = mix / (scale * length);
    }
  }
  return {signal, duration};
}
