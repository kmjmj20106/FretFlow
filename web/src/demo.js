import { newProject } from "./project.js";
import { RATE, stereoWave } from "./wave.js";

// 예제의 타브와 오디오는 같은 연주 데이터로 만든다.
const bpm = 96;
const seconds = 15 / bpm;
const bars = 12;
const duration = bars * 16 * seconds;
const frames = duration * RATE;
const guitar = [40, 45, 50, 55, 59, 64];
const bass = [28, 33, 38, 43];
const riffs = [
  [[2, 5], [2, 8], [1, 5], [1, 8], [1, 7, 4], [2, 8], [2, 5]],
  [[2, 6, 4], [2, 8], [2, 6], [3, 7, 4], [3, 5, 4]],
  [[3, 5], [2, 5], [2, 8], [1, 5], [1, 8, 4], [1, 7], [2, 8]],
  [[2, 8, 4], [2, 5], [3, 7], [3, 4, 6], null],
];
const roots = [5, 1, 8, 3];

function makePart(instrument, trackName) {
  const notes = [];
  const isBass = instrument === "bass";
  const strings = isBass ? bass : guitar;
  const lead = trackName === "리드 기타";
  function add(tick, length, string, fret, chord, palmMute = false) {
    const frets = strings.map(() => null);
    frets[string] = fret;
    if (chord) frets[string + 1] = fret + 2;
    notes.push({id:crypto.randomUUID(), tick, length, frets, slide:false, chord, palmMute});
  }
  for (let bar = 0; bar < bars; bar++) {
    const index = bar % 4;
    const start = bar * 16;
    if (lead) {
      let tick = start;
      for (const item of riffs[index]) {
        if (!item) break;
        const [string, fret, length = 2] = item;
        // 가운데 네 마디는 한 옥타브 낮은 포지션으로 응답한다.
        const lower = bar >= 4 && bar < 8;
        const index = strings.length - string;
        const target = lower ? index - 2 : index;
        add(tick, length, target, fret + strings[index] - strings[target] - (lower ? 12 : 0));
        tick += length;
      }
    } else {
      const root = roots[index];
      if (isBass) {
        for (const t of [0,4,6,8,12]) add(start+t, t === 4 || t === 6 ? 2 : 4, t === 6 ? 1 : 0, root + (t === 6 ? 2 : 0));
      } else {
        for (const t of [0,4,6,8,12]) {
          add(start+t, t === 4 || t === 6 ? 2 : 4, 0, root, ["A5","F5","C5","G5"][index], t === 4 || t === 6);
        }
      }
    }
  }
  return {instrument, trackName, notes, duration, bpm, beatsPerBar:4, offset:0, tempoDetected:true};
}

// 한 번 뜯은 줄의 파형을 짧은 지연선으로 합성한다.
function synthesize(score, random) {
  const opens = score.instrument === "bass" ? bass : guitar;
  const output = new Float32Array(frames);
  for (const note of score.notes) {
    note.frets.forEach((fret, string) => {
      if (fret === null) return;
      const frequency = 440 * 2 ** ((opens[string] + fret - 69) / 12);
      const period = RATE / frequency;
      const delay = Float32Array.from({length:Math.round(period)}, () => random());
      const start = Math.round(note.tick * seconds * RATE);
      const count = Math.min(frames - start, Math.round(note.length * seconds * RATE));
      const damping = Math.exp(-(note.palmMute ? 23 : 2.2) / frequency);
      let low = 0;
      for (let i = 0; i < count; i++) {
        const k = i % delay.length;
        const t = i / RATE;
        low += .38 * (delay[k] - low);
        delay[k] = damping * (.55 * delay[k] + .45 * delay[(k+1) % delay.length]);
        const fundamental = Math.sin(2*Math.PI*frequency*t) * Math.exp(-t * (note.palmMute ? 19 : 3));
        const fade = Math.min(1, i/65, (count-i)/850);
        output[start+i] += (.46*low + .26*fundamental) * fade;
      }
    });
  }
  return output;
}

function drums(random) {
  const output = new Float32Array(frames);
  for (let tick = 0; tick < bars*16; tick += 2) {
    const start = Math.round(tick*seconds*RATE);
    const kick = tick%8 === 0 || tick%16 === 6;
    const snare = tick%8 === 4;
    for (let i=0; i<RATE*.25; i++) {
      const t=i/RATE, noise=random();
      const drum = kick ? .6*Math.sin(310*t + 18*(1-Math.exp(-50*t)))*Math.exp(-15*t) : 0;
      const hit = snare ? (.46*noise+.22*Math.sin(1200*t))*Math.exp(-22*t) : 0;
      output[start+i] = drum + hit + .17*noise*Math.exp(-85*t);
    }
  }
  return output;
}

export function createDemo() {
  const scores = {
    "electric-guitar-1":makePart("guitar", "리드 기타"),
    "electric-guitar-2":makePart("guitar", "리듬 기타"),
    bass:makePart("bass", "베이스"),
  };
  const tracks = [...Object.keys(scores),"drums"];
  const project = {...newProject("Midnight Drive",duration), tracks, selectedTracks:[...tracks],
    scores, activeTab:tracks[0], playOriginal:false};
  let seed = 1;
  function noise() {
    seed = (Math.imul(seed,1664525)+1013904223)>>>0;
    return seed / 2147483648 - 1;
  }
  const files = new Map();
  const mix = new Float32Array(frames);
  for (const id of tracks) {
    const part = id === "drums" ? drums(noise) : synthesize(scores[id],noise);
    for (let i=0; i<frames; i++) mix[i] += part[i] / 2;
    files.set(id,stereoWave(part,part));
  }
  files.set("source",stereoWave(mix,mix));
  return {project, files};
}
