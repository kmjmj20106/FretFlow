import FFT from "fft.js";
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

async function infer(signals, ort, session, report) {
  const samples = signals[0].length;
  const frameCount = Math.ceil(samples / windowStep * framesPerWindow);
  const tone = new Float32Array(frameCount * pitches);
  const attack = new Float32Array(tone.length);
  const contour = new Float32Array(tone.length * 3);
  const window = new Float32Array(windowSize * signals.length);
  const gains = signals.map(signal => {
    let peak = 0;
    for (const sample of signal) peak = Math.max(peak,Math.abs(sample));
    return Math.min(8,.75/Math.max(peak,.001));
  });
  for (let at = 0, frame = 0; frame < frameCount; at += windowStep, frame += framesPerWindow) {
    const sourceStart = at - trim * frameHop;
    for (const [channel,signal] of signals.entries()) {
      for (let i=0; i<windowSize; i++) window[channel*windowSize+i]=(signal[sourceStart+i]??0)*gains[channel];
    }
    const input = new ort.Tensor("float32",window,[signals.length,windowSize,1]);
    let result;
    try {
      result = await session.run({"serving_default_input_2:0":input});
      const count = Math.min(framesPerWindow,frameCount-frame);
      for (const [name,target,stride] of [
        [noteName,tone,pitches], [onsetName,attack,pitches], [contourName,contour,pitches*3],
      ]) {
        const data=result[name].data, first=trim*stride, size=172*stride;
        for (let i=0; i<count*stride; i++) {
          let value=data[first+i];
          for (let channel=1; channel<signals.length; channel++) value=Math.max(value,data[channel*size+first+i]);
          target[frame*stride+i]=value;
        }
      }
    } finally {
      input.dispose();
      if (result) for (const tensor of Object.values(result)) tensor.dispose();
    }
    report(Math.min(1,(at+windowStep)/samples));
  }
  return {tone, attack, contour, frameCount};
}

function eventTime(frame) {
  return (Math.floor(frame / framesPerWindow) * windowStep + frame % framesPerWindow * frameHop) / modelRate;
}

function noteEvents({tone, attack, frameCount}, recoverShort) {
  const events = [];
  for (let midi = opens[0]; midi <= opens.at(-1) + 24; midi++) {
    const bin = midi - midiOffset;
    const level = frame => tone[frame * pitches + bin] ?? 0;
    const onset = frame => attack[frame * pitches + bin] ?? 0;
    const transient = frame => onset(frame) >= .34 && onset(frame) > onset(frame - 1) && onset(frame) >= onset(frame + 1);
    for (let frame = 0; frame < frameCount; ) {
      const nearbyPeak = Math.max(level(frame),level(frame+1),level(frame+2));
      const weakFloor = recoverShort && onset(frame)>=.50 ? .21 : .27;
      const attacked = transient(frame) && nearbyPeak>=weakFloor;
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
      const shortAttack = recoverShort && attacked && strength>=.50 && nearbyPeak>=.22 && last-start>=2;
      if ((last-start>=4 && (peak>=.42 || strength>=.49)) || shortAttack) {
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

const pitchNames = ["C","C♯","D","E♭","E","F","F♯","G","A♭","A","B♭","B"];

function powerChord(notes) {
  const root = Math.min(...notes.map(note=>note.midi));
  const intervals = notes.map(note=>(note.midi-root)%12);
  return intervals.includes(7) && intervals.every(interval=>interval===0||interval===7)
    ? pitchNames[root%12]+"5" : null;
}

function lowAttackProbe(signals) {
  const size=4096, width=Math.round(modelRate*.081);
  const window=Float64Array.from({length:width},(_,i)=>.5-.5*Math.cos(2*Math.PI*i/(width-1)));
  const fft=new FFT(size), spectrum=fft.createComplexArray(), input=new Float64Array(size);
  const bins=Array.from({length:28},(_,i)=>440*2**((i+38-69)/12)*size/modelRate);
  return (time) => {
    const start=Math.max(0,Math.round((time-.008)*modelRate));
    const amplitude=new Float64Array(bins.length);
    let early=0, late=0;
    const decayStart=Math.round(.105*modelRate), decayEnd=Math.round(.147*modelRate);
    for(const signal of signals) {
      let beginning=0, end=0;
      for(let i=0;i<width;i++) {
        const sample=signal[start+i]??0;
        input[i]=sample*window[i];
        if(i<decayEnd-decayStart) beginning+=sample*sample;
      }
      for(let i=decayStart;i<decayEnd;i++) end+=(signal[start+i]??0)**2;
      early=Math.max(early,beginning); late=Math.max(late,end);
      fft.realTransform(spectrum,input);
      for(const [i,bin] of bins.entries()) {
        const lo=Math.floor(bin), mix=bin-lo;
        const power=n=>Math.hypot(spectrum[2*n],spectrum[2*n+1]);
        amplitude[i]=Math.max(amplitude[i],power(lo)*(1-mix)+power(lo+1)*mix);
      }
    }
    const decay=early>.003 && late<.20*early;
    if(!decay) return null;
    const peak=(index)=>amplitude[index]>Math.max(amplitude[index-1],amplitude[index+1])*1.028;
    let best=null, strength=0;
    for(let index=2;index<=17;index++) {
      if(!peak(index)||!peak(index+7)) continue;
      const root=amplitude[index], fifth=amplitude[index+7];
      if(root<.9||fifth<.75||Math.min(root,fifth)<.22*Math.max(root,fifth)) continue;
      const score=Math.sqrt(root*fifth);
      if(score>strength) { strength=score; best=index+38; }
    }
    // 짧은 저음은 스펙트럼 봉우리가 넓다. 배음 아래에서 근음과 5도를 함께 확인한다.
    if(best>=52) {
      const lower=best-50;
      if(peak(lower+7) && amplitude[lower]>=.60*amplitude[lower+12]
          && amplitude[lower+7]>=.60*amplitude[lower+19]
          && amplitude[lower]>=.94*Math.max(amplitude[lower-1],amplitude[lower+1])) best-=12;
    }
    return best;
  };
}

function guitarScore(prediction, beat, duration, recoverShort, signals) {
  const unit = 15 / beat.bpm;
  const groups = new Map();
  for (const event of noteEvents(prediction,recoverShort)) {
    const tick = Math.max(0,Math.round((eventTime(event.start)-beat.offset)/unit));
    if (!groups.has(tick)) groups.set(tick, new Map());
    const group = groups.get(tick);
    if ((group.get(event.midi)?.confidence ?? -1) < event.confidence) group.set(event.midi,event);
  }
  const notes = [], muted = [];
  const probe=lowAttackProbe(signals);
  let previous;
  for (const [tick, group] of groups) {
    let events = [...group.values()].filter(event => ![12, 19, 24].some(interval => {
      const root = group.get(event.midi-interval);
      if (!root) return false;
      const sameAttack = Math.abs(event.start-root.start) <= 2;
      return (event.strength < .32 && event.confidence < .73*root.confidence)
        || (sameAttack && event.strength < .80*root.strength && event.confidence < .81*root.confidence);
    }));
    const transient=events.find(event=>event.midi<=58&&event.strength>=.39);
    let confirmedMute=false;
    if(transient) {
      const root=probe(eventTime(transient.start));
      if(root!==null && events.some(event=>[0,7].includes((event.midi-root+120)%12))) {
        const compatible=event=>[0,7].includes((event.midi-root+120)%12);
        if(!events.some(event=>!compatible(event)&&event.midi<=65&&event.confidence>=.64)) {
          events=events.filter(event=>event.midi!==root&&event.midi!==root+7
            && (event.midi<=root+12 ? compatible(event)||event.confidence>=.65 : event.confidence>=.85));
          for(const midi of [root,root+7]) events.push({...transient,midi,confidence:.92});
          confirmedMute=true;
        }
      }
    }
    const tab = fingerChord(events,previous && (tick-previous.tick)*unit < 1 ? previous.tab : null);
    if (!tab) continue;
    const holds = tab.notes.map(note => (eventTime(note.end)-eventTime(note.start))/unit).sort((a,b)=>a-b);
    const hold = holds[Math.floor(holds.length/2)];
    const length = rhythms.reduce((a,b) => Math.abs(a-hold)<=Math.abs(b-hold) ? a : b);
    const current = {tick,tab};
    const chord = powerChord(tab.notes);
    const note = {id:crypto.randomUUID(),tick,length,frets:tab.frets,
      slide:slideBetween(previous,current,prediction.contour)};
    if (chord) note.chord = chord;
    if (confirmedMute&&chord) muted.push(note);
    else if ((chord||tab.notes.length===1) && tab.notes.some(item=>item.midi<=54&&item.strength>=.47)
        && tab.notes.every(item=>eventTime(item.end)-eventTime(item.start)<=.20)) muted.push(note);
    notes.push(note);
    previous = current;
  }
  // 한 번의 짧은 음만으로 주법을 붙이지 않고 저음 어택의 반복을 확인한다.
  for (const [i,note] of muted.entries()) {
    const previousGap=muted[i-1]?(note.tick-muted[i-1].tick)*unit:Infinity;
    const nextGap=muted[i+1]?(muted[i+1].tick-note.tick)*unit:Infinity;
    if (Math.max(previousGap,nextGap)<=.40 || note.chord&&Math.min(previousGap,nextGap)<=.40) note.palmMute=true;
  }
  return {instrument:"guitar",duration,...beat,beatsPerBar:4,notes};
}

export async function transcribeGuitar(wave, original, ort, session, report, settings) {
  const [left,right]=await Promise.all([monoSignal(wave,2,"left"),monoSignal(wave,2,"right")]);
  // 모노로 복제된 트랙은 한 번만 추론한다.
  const stereo=left.signal.some((sample,i)=>sample!==right.signal[i]);
  const signals=stereo?[left.signal,right.signal]:[left.signal];
  let beat=settings??beatGrid((await monoSignal(original)).signal,true);
  if (!settings&&!beat.tempoDetected) beat=beatGrid((await monoSignal(wave)).signal,true);
  return guitarScore(await infer(signals,ort,session,report),beat,left.duration,stereo,signals);
}
