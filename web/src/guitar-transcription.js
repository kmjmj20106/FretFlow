import { beatGrid } from "./transcribe.js";
import { monoSignal, RATE } from "./wave.js";

const noteName = "StatefulPartitionedCall:1";
const onsetName = "StatefulPartitionedCall:2";
const contourName = "StatefulPartitionedCall:0";
const modelRate = RATE / 2;
const windowSize = 43844;
const frameHop = 256;
const trim = 15;
const framesPerWindow = 172 - 2 * trim;
const windowStep = windowSize - 2 * trim * frameHop;
const pitches = 88;
const midiOffset = 21;
const opens = [40, 45, 50, 55, 59, 64];
const rhythms = [1, 2, 3, 4, 6, 8, 12, 16];

async function infer(signal, ort, session, report) {
  const frameCount = Math.ceil(signal.length / windowStep * framesPerWindow);
  const tone = new Float32Array(frameCount * pitches);
  const attack = new Float32Array(tone.length);
  const contour = new Float32Array(tone.length * 3);
  const window = new Float32Array(windowSize);
  let peak = 0;
  for (const sample of signal) peak = Math.max(peak, Math.abs(sample));
  const gain = Math.min(8, .75 / Math.max(peak, .001));
  for (let at = 0, frame = 0; frame < frameCount; at += windowStep, frame += framesPerWindow) {
    const sourceStart = at - trim * frameHop;
    for (let i = 0; i < windowSize; i++) window[i] = (signal[sourceStart + i] ?? 0) * gain;
    const input = new ort.Tensor("float32", window, [1, windowSize, 1]);
    let result;
    try {
      result = await session.run({"serving_default_input_2:0": input});
      const count = Math.min(framesPerWindow, frameCount - frame);
      for (const [name, target, stride] of [
        [noteName, tone, pitches], [onsetName, attack, pitches], [contourName, contour, pitches * 3],
      ]) {
        target.set(result[name].data.subarray(trim * stride, (trim + count) * stride), frame * stride);
      }
    } finally {
      input.dispose();
      if (result) for (const tensor of Object.values(result)) tensor.dispose();
    }
    report(Math.min(1, (at + windowStep) / signal.length));
  }
  return {tone, attack, contour, frameCount};
}

function eventTime(frame) {
  return (Math.floor(frame / framesPerWindow) * windowStep + frame % framesPerWindow * frameHop) / modelRate;
}

function noteEvents({tone, attack, frameCount}) {
  const events = [];
  for (let midi = opens[0]; midi <= opens.at(-1) + 24; midi++) {
    const bin = midi - midiOffset;
    const level = frame => tone[frame * pitches + bin] ?? 0;
    const onset = frame => attack[frame * pitches + bin] ?? 0;
    const transient = frame => onset(frame) >= .34 && onset(frame) > onset(frame - 1) && onset(frame) >= onset(frame + 1);
    for (let frame = 0; frame < frameCount; ) {
      const attacked = transient(frame) && Math.max(level(frame), level(frame + 1), level(frame + 2)) >= .27;
      const sustained = level(frame) >= .48 && level(frame + 1) >= .42 && level(frame + 2) >= .38;
      if (!attacked && !sustained) { frame++; continue; }
      const start = frame;
      let last = frame, peak = 0, strength = onset(frame);
      for (; frame < frameCount; frame++) {
        if (frame - start >= 5 && transient(frame)) break;
        const value = level(frame);
        if (value >= .24) {
          peak = Math.max(value, peak);
          last = frame;
        }
        if (frame - start < 4) strength = Math.max(strength, onset(frame));
        if (frame - last >= 5) break;
      }
      if (last - start >= 4 && (peak >= .42 || strength >= .49)) {
        events.push({start, end:last+1, midi, strength, confidence:.65*peak+.35*strength});
      }
    }
  }
  return events.sort((a,b) => a.start-b.start || a.midi-b.midi);
}

function fingerChord(events, prior) {
  const notes = [...events].sort((a,b) => b.confidence-a.confidence).slice(0, opens.length);
  const frets = opens.map(() => null);
  let best, bestCost;
  function find(index, low, high, movement) {
    if (index === notes.length) {
      const spread = high ? high-low : 0;
      const position = high ? (low+high)/2 : 0;
      const cost = movement + spread*.85 + position*.095
        + (prior?.position && position ? Math.abs(prior.position-position)*.6 : 0);
      if (cost < bestCost) {
        best = {frets:[...frets], position};
        bestCost = cost;
      }
      return;
    }
    const {midi} = notes[index];
    for (let string=0; string<opens.length; string++) {
      const fret = midi-opens[string];
      if (frets[string] !== null || fret < 0 || fret > 24) continue;
      const nextLow = fret ? Math.min(low, fret) : low;
      const nextHigh = Math.max(high, fret);
      if (nextHigh && nextHigh-nextLow > 5) continue;
      const lastFret = prior?.frets[string];
      const cost = lastFret == null ? 0 : Math.abs(fret-lastFret)*.15;
      frets[string] = fret;
      find(index+1,nextLow,nextHigh,movement+cost);
      frets[string] = null;
    }
  }
  while (notes.length) {
    bestCost = Infinity;
    find(0, Infinity, 0, 0);
    if (best) return {...best, notes};
    notes.pop();
  }
}

function slideBetween(previous, current, contour) {
  if (!previous || previous.tab.notes.length !== 1 || current.tab.notes.length !== 1) return false;
  const start = previous.tab.notes[0], next = current.tab.notes[0];
  const string = current.tab.frets.findIndex(fret => fret !== null);
  if (!previous.tab.frets[string] || !current.tab.frets[string]
      || next.start-start.end > 7 || start.midi === next.midi) return false;
  const low = (Math.min(start.midi,next.midi)-midiOffset)*3;
  const high = (Math.max(start.midi,next.midi)-midiOffset)*3;
  let first = null, last = null;
  for (let i=Math.max(0,next.start-5);i<next.start+3;i++) {
    let peak = .22, pitch = null;
    for (let bin=low; bin<=high; bin++) {
      const value = contour[i*pitches*3+bin];
      if (value > peak) { peak=value; pitch=bin; }
    }
    if (pitch !== null && pitch > low && pitch < high) {
      first ??= pitch;
      last = pitch;
    }
  }
  return first !== null && Math.sign(last-first) === Math.sign(next.midi-start.midi);
}

function guitarScore(prediction, beat, duration) {
  const unit = 15 / beat.bpm;
  const groups = new Map();
  for (const event of noteEvents(prediction)) {
    const tick = Math.max(0,Math.round((eventTime(event.start)-beat.offset)/unit));
    if (!groups.has(tick)) groups.set(tick, new Map());
    const group = groups.get(tick);
    if ((group.get(event.midi)?.confidence ?? -1) < event.confidence) group.set(event.midi,event);
  }
  const notes = [];
  let previous;
  for (const [tick, group] of groups) {
    const events = [...group.values()].filter(event => ![12, 19, 24].some(interval => {
      const root = group.get(event.midi-interval);
      if (!root) return false;
      const sameAttack = Math.abs(event.start-root.start) <= 2;
      return (event.strength < .32 && event.confidence < .73*root.confidence)
        || (sameAttack && event.strength < .80*root.strength && event.confidence < .81*root.confidence);
    }));
    const tab = fingerChord(events,previous && (tick-previous.tick)*unit < 1 ? previous.tab : null);
    if (!tab) continue;
    const holds = tab.notes.map(note => (eventTime(note.end)-eventTime(note.start))/unit).sort((a,b)=>a-b);
    const hold = holds[Math.floor(holds.length/2)];
    const length = rhythms.reduce((a,b) => Math.abs(a-hold)<=Math.abs(b-hold) ? a : b);
    const current = {tick,tab};
    notes.push({id:crypto.randomUUID(),tick,length,frets:tab.frets,
      slide:slideBetween(previous,current,prediction.contour)});
    previous = current;
  }
  return {instrument:"guitar",duration,...beat,beatsPerBar:4,notes};
}

export async function transcribeGuitar(wave, original, ort, session, report, settings, channel = "mix") {
  const {signal,duration} = await monoSignal(wave,2,channel);
  let beat = settings ?? beatGrid((await monoSignal(original)).signal, true);
  if (!settings && !beat.tempoDetected) beat = beatGrid((await monoSignal(wave)).signal,true);
  const score = guitarScore(await infer(signal,ort,session,report),beat,duration);
  return {...score, guitarChannel:channel};
}
