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

function noteEvents({tone, attack, frameCount}, unit) {
  const minimumGap = Math.max(5, Math.min(10, Math.round(.75*unit*modelRate/frameHop)));
  const events = [];
  for (let midi = opens[0]; midi <= opens.at(-1) + 24; midi++) {
    const bin = midi - midiOffset;
    const level = frame => tone[frame * pitches + bin] ?? 0;
    const onset = frame => attack[frame * pitches + bin] ?? 0;
    const transient = frame => onset(frame) >= .42 && onset(frame) > onset(frame - 1) && onset(frame) >= onset(frame + 1);
    let lastEvent;
    for (let frame = 0; frame < frameCount; ) {
      const nearbyPeak = Math.max(level(frame),level(frame+1),level(frame+2));
      const attacked = transient(frame) && nearbyPeak >= (onset(frame)>=.50 ? .22 : .28);
      const sustained = level(frame)>=.50 && level(frame+1)>=.46 && level(frame+2)>=.40;
      if (!attacked && !sustained) { frame++; continue; }
      const start = frame;
      let last = frame, peak = 0, strength = onset(frame);
      for (; frame < frameCount; frame++) {
        const value = level(frame);
        // 울리고 있는 음은 어택 확률의 작은 봉우리마다 다시 치지 않는다.
        if (frame-start>=minimumGap && transient(frame)) {
          const valley=Math.min(level(frame-1),level(frame-2),level(frame-3),level(frame-4));
          const next=Math.max(value,level(frame+1),level(frame+2),level(frame+3),level(frame+4));
          const priorAttack = Math.max(onset(frame-3),onset(frame-4),onset(frame-5),onset(frame-6));
          const newAttack = onset(frame)>=.68 && onset(frame)-priorAttack>.14 && next>=valley;
          const recovery = onset(frame)>=.53 && next-valley>.12 && valley<peak*.8;
          if (newAttack || recovery) break;
        }
        if (value >= .24) {
          peak = Math.max(value, peak);
          last = frame;
        }
        if (frame - start < 5) strength = Math.max(strength, onset(frame));
        if (frame - last >= 4) break;
      }
      const shortAttack = attacked && strength>=.53 && nearbyPeak>=.22 && last-start>=2;
      if (!(last-start>=4 && (peak>=.42 || strength>=.50)) && !shortAttack) continue;
      const confidence=.65*peak+.35*strength;
      if(lastEvent && start-lastEvent.end<=4 && (strength<.53 || start-lastEvent.start<minimumGap)) {
        lastEvent.end=last+1;
        continue;
      }
      if(confidence<.37 || (strength<.42 && peak<.62)) continue;
      lastEvent={start,end:last+1,midi,strength,confidence};
      events.push(lastEvent);
    }
  }
  return events.sort((a,b) => a.start-b.start || a.midi-b.midi);
}

// 낮은 두 음이 같은 줄을 요구해도 나머지 줄의 음은 보존한다.
function chordPositions(events) {
  const pitches = [...events].sort((a,b) => b.confidence-a.confidence).slice(0, opens.length);
  pitches.sort((a,b) => a.midi-b.midi);
  const options = [];
  const frets = opens.map(() => null), notes = [];
  function place(index, previousString, low, high, cost) {
    if (index === pitches.length) {
      if (!notes.length) return;
      const position = high ? (low+high)/2 : 0;
      const spread = high ? high-low : 0;
      const effort = spread*.5 + position*.10 + Math.max(0,position-10)*.25;
      options.push({notes:[...notes], frets:[...frets], position, cost:cost+effort});
      return;
    }
    const note = pitches[index];
    for (let string=previousString+1; string<opens.length; string++) {
      const fret = note.midi-opens[string];
      if (fret < 0 || fret > 24) continue;
      const nextLow = fret ? Math.min(low,fret) : low, nextHigh = Math.max(high,fret);
      if (nextHigh-nextLow > 4) continue;
      const skipped = previousString < 0 ? 0 : string-previousString-1;
      frets[string] = fret;
      notes.push(note);
      place(index+1,string,nextLow,nextHigh,cost+skipped*1.40);
      notes.pop();
      frets[string] = null;
    }
    place(index+1,previousString,low,high,cost+.75+7*note.confidence);
  }
  place(0,-1,Infinity,0,0);
  options.sort((a,b)=>a.cost-b.cost);
  return options.filter(item=>item.cost<=options[0].cost+3.5).slice(0,16);
}

function moveCost(before, after) {
  let cost=0;
  if (before.position && after.position) cost+=Math.abs(before.position-after.position)*.4;
  for (let i=0;i<opens.length;i++) {
    const from=before.frets[i], to=after.frets[i];
    if (from!==null && to!==null) cost+=Math.min(4,Math.abs(from-to))*.1;
  }
  if (before.notes.length===1 && after.notes.length===1) {
    const jump = Math.abs(before.frets.findIndex(f=>f!==null)-after.frets.findIndex(f=>f!==null));
    cost += jump*.58;
  }
  return Math.min(cost,3.2);
}

// 각 음표의 최저 프렛만 고르면 짧은 리프에서도 왼손이 계속 이동한다.
// 이웃한 운지를 함께 비교한 뒤 전체 이동 비용이 가장 작은 경로를 복원한다.
function choosePositions(groups, unit) {
  let previous=[];
  for (const group of groups) {
    const candidates=chordPositions(group.events);
    for (const option of candidates) {
      let bestCost=Infinity;
      for (const prior of previous) {
        const movement=unit*(group.tick-prior.tick)<.85 ? moveCost(prior,option) : 0;
        if (prior.total+movement < bestCost) {
          bestCost=prior.total+movement;
          option.previous=prior;
        }
      }
      option.tick=group.tick;
      option.total=option.cost+(option.previous ? bestCost : 0);
    }
    previous=candidates;
  }
  let choice=previous.sort((a,b)=>a.total-b.total)[0];
  for(let i=groups.length-1;i>=0;i--) {
    groups[i].tab=choice;
    choice=choice.previous;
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

// 팜뮤트는 낮은 기본음이 계속 울리는 동안에도 고역의 피킹 소리가 먼저 사라진다.
function attackEnergy(signals, time, seconds) {
  const start = Math.max(1,Math.round(time*modelRate));
  const end = Math.min(signals[0].length,start+Math.round(seconds*modelRate));
  let power = 0, high = 0;
  for (const signal of signals) {
    for (let i=start; i<end; i++) {
      power += signal[i]**2;
      high += (signal[i]-signal[i-1])**2;
    }
  }
  return {power, brightness: Math.sqrt(high/Math.max(power,1e-8))};
}

function lowAttackProbe(signals) {
  const size=4096;
  const hann=seconds=>Float64Array.from({length:Math.round(modelRate*seconds)},
    (_,i)=>.5-.5*Math.cos(2*Math.PI*i/(Math.round(modelRate*seconds)-1)));
  const short=hann(.081), sustained=hann(.145);
  const fft=new FFT(size), spectrum=fft.createComplexArray(), input=new Float64Array(size);
  const bins=Array.from({length:28},(_,i)=>440*2**((i+38-69)/12)*size/modelRate);
  return (time, lowest) => {
    const early=attackEnergy(signals,time-.008,.042);
    const late=attackEnergy(signals,time+.097,.042);
    const decay=early.power>.003 && late.power<.20*early.power;
    const strike=attackEnergy(signals,time-.045,.115);
    const tail=attackEnergy(signals,time+.115,.095);
    const damped=strike.brightness>.18 && tail.brightness<.15 &&
      tail.brightness<strike.brightness*.48 && tail.power>.005;
    const window=decay?short:sustained;
    const start=Math.max(0,Math.round((time+(decay?-.008:.055))*modelRate));
    const amplitude=new Float64Array(bins.length);
    input.fill(0,window.length);
    for(const signal of signals) {
      for(let i=0;i<window.length;i++) input[i]=(signal[start+i]??0)*window[i];
      fft.realTransform(spectrum,input);
      const power=n=>Math.hypot(spectrum[2*n],spectrum[2*n+1]);
      for(const [i,bin] of bins.entries()) {
        const lo=Math.floor(bin), mix=bin-lo;
        amplitude[i]=Math.max(amplitude[i],power(lo)*(1-mix)+power(lo+1)*mix);
      }
    }
    const peak=index=>amplitude[index]>Math.max(amplitude[index-1],amplitude[index+1])*1.028;
    let best=null, strength=0;
    for(let index=2;index<=17;index++) {
      if(!peak(index)||!peak(index+7)) continue;
      const root=amplitude[index], fifth=amplitude[index+7];
      if(root<.9||fifth<.75||Math.min(root,fifth)<.19*Math.max(root,fifth)) continue;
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
    const rootBin=lowest-38;
    if (lowest<=55 && peak(rootBin+7) && amplitude[rootBin]>.9
        && amplitude[rootBin]>.92*Math.max(amplitude[rootBin-1],amplitude[rootBin+1])
        && amplitude[rootBin+7]>.45*amplitude[rootBin]) best=lowest;
    if (damped && best>=52 && (lowest===best-12 || lowest===best-5)) {
      const lower=best-50;
      if (amplitude[lower]>.15*amplitude[lower+12] && amplitude[lower+7]>.28*amplitude[lower+19]) {
        best-=12;
      }
    }
    return {muted:decay||damped,damped,root:best};
  };
}

function audible(signals, time) {
  const start=Math.max(0, Math.round((time-.01)*modelRate));
  const end=start+Math.round(.09*modelRate);
  return signals.some(signal=>{
    let energy=0;
    for(let i=start;i<end && i<signal.length;i++) energy+=signal[i]*signal[i];
    return energy>(end-start)*.0008**2;
  });
}

function isHarmonic(event, group) {
  return [12,19,24].some(interval => {
    const root = group.get(event.midi-interval);
    if (!root) return false;
    const simultaneous = Math.abs(event.start-root.start)<=4;
    if (simultaneous && event.confidence < .70*root.confidence && event.end<=root.end+2) return true;
    const relative = simultaneous ? .81 : .78;
    return event.strength < .80*root.strength && event.confidence < relative*root.confidence;
  });
}

function lowChord(events, probe) {
  const transient = events.find(event => event.midi<=58 && event.strength>=.39);
  if (!transient) return {events,confirmedMute:false};
  const lowest = Math.min(...events.map(event=>event.midi));
  const {root, damped, muted} = probe(eventTime(transient.start), lowest);
  const octaves = events.length>1 && events.every(event=>(event.midi-lowest)%12===0);
  if (root===null || (!muted && !(root===lowest && octaves))) return {events,confirmedMute:muted};
  // 다른 코드 구성음이 확실하면 근음과 5도로 단순화하지 않는다.
  const matches = event => [0,7].includes((event.midi-root+24)%12);
  if (!events.some(matches) || events.some(event=>!matches(event) && event.midi<=65 && event.confidence>=.64)) {
    return {events,confirmedMute:muted};
  }
  const cleaned = events.filter(event => {
    if (event.midi===root || event.midi===root+7) return false;
    if (event.midi===root+12) return !damped || event.confidence>=.64;
    return event.confidence>=.85;
  });
  for (const midi of [root,root+7]) cleaned.push({...transient,midi,confidence:.92});
  return {events:cleaned,confirmedMute:muted};
}

// 반복 리프에서 작게 묻힌 음은 다른 마디의 같은 위치와 현재 어택이 모두 뒷받침할 때만 살린다.
function recoverRepetitions(prediction, groups, unit, offset, endTick, signals) {
  const {frameCount,tone,attack}=prediction;
  const candidates=new Map();
  for (let frame=1;frame<frameCount-1;frame++) {
    const time=eventTime(frame);
    const tick=Math.round((time-offset)/unit);
    if (tick<0 || tick>=endTick || Math.abs(time-offset-tick*unit)>.46*unit) continue;
    for (let midi=opens[0];midi<=opens.at(-1)+24;midi++) {
      const i=frame*pitches+midi-midiOffset;
      const onset=attack[i];
      if (onset<.39 || onset<=attack[i-pitches] || onset<attack[i+pitches] || groups.get(tick)?.has(midi)) continue;
      const adjacent = groups.get(tick-1)?.has(midi) || groups.get(tick+1)?.has(midi);
      // 비트 사이의 약한 소리는 앞뒤의 같은 음이 계속 울렸을 가능성이 높다.
      if (tick%2 && onset<.60) continue;
      // 이미 화음이 잡힌 곳은 건드리지 않고 박에 가까운 강한 8분음표만 재어택으로 인정한다.
      if (adjacent && tick%4!==0 && (tick%2 || onset<.55 || groups.get(tick)?.size>1 ||
          Math.abs(time-offset-tick*unit)>.30*unit)) continue;
      let support=0;
      for (const lag of [16,32,64]) {
        if (groups.get(tick-lag)?.has(midi)) support++;
        if (groups.get(tick+lag)?.has(midi)) support++;
      }
      if (!support) continue;
      let peak=0, end=frame;
      for(let j=frame; j<Math.min(frameCount,frame+10); j++) {
        const value=tone[j*pitches+midi-midiOffset];
        peak=Math.max(peak,value);
        if(value>.18) end=j+1;
      }
      if (peak<.19 || end-frame<3 || peak+onset<(support>1 ? .65 : .80)) continue;
      const floor = Math.min(attack[i-2*pitches]??0,attack[i-3*pitches]??0,attack[i-4*pitches]??0);
      if (onset-floor<.085) continue;
      const weight=onset*.55+peak*.45+Math.min(2,support)*.06;
      if (weight>(candidates.get(tick)?.confidence??0)) {
        candidates.set(tick,{midi,start:frame,end,strength:onset,confidence:weight});
      }
    }
  }
  for (const [tick,event] of candidates) {
    if (!audible(signals,eventTime(event.start))) continue;
    if (!groups.has(tick)) groups.set(tick,new Map());
    groups.get(tick).set(event.midi,event);
  }
}

function guitarScore(prediction, beat, duration, signals) {
  const unit = 15 / beat.bpm;
  const groups = new Map();
  let groupTime=-Infinity, groupTick;
  const endTick = Math.max(1, Math.ceil((duration-beat.offset)/unit));
  for (const event of noteEvents(prediction,unit)) {
    const time = eventTime(event.start);
    if (time>=duration || !audible(signals,time)) continue;
    // 스트럼이 그리드 중간을 지나가도 수십 ms 안에 연주된 줄은 한 화음으로 묶는다.
    if (time-groupTime > Math.min(.058,.48*unit)) {
      groupTime=time;
      groupTick=Math.max(0, Math.min(endTick-1,Math.round((time-beat.offset)/unit)));
    }
    if (!groups.has(groupTick)) groups.set(groupTick, new Map());
    const group = groups.get(groupTick);
    if ((group.get(event.midi)?.confidence ?? -1) < event.confidence) group.set(event.midi,event);
  }
  recoverRepetitions(prediction,groups,unit,beat.offset,endTick,signals);
  const probe = lowAttackProbe(signals);
  const attacks = [];
  for (const [tick, group] of [...groups].sort(([a],[b])=>a-b)) {
    const fundamentals = [...group.values()].filter(event => !isHarmonic(event,group));
    const {events,confirmedMute} = lowChord(fundamentals,probe);
    const prior = attacks.at(-1);
    if (prior?.confirmedMute && !confirmedMute && (tick-prior.tick)*unit<.22 &&
        events.every(event=>event.confidence<.5 && event.strength<.62)) continue;
    attacks.push({tick,events,confirmedMute});
  }
  choosePositions(attacks,unit);
  const notes = [], muted = [];
  for (const [i,group] of attacks.entries()) {
    const {tick,tab,confirmedMute} = group;
    const holds = tab.notes.map(note => (eventTime(note.end)-eventTime(note.start))/unit).sort((a,b)=>a-b);
    const next = attacks[i+1];
    const available = (next?.tick ?? endTick)-tick;
    const hold = confirmedMute && next?.confirmedMute && available<=2 ? available : holds[Math.floor(holds.length/2)];
    const length = rhythms.filter(value=>value<=available)
      .reduce((a,b) => Math.abs(a-hold)<=Math.abs(b-hold) ? a : b);
    const chord = powerChord(tab.notes);
    const note = {id:crypto.randomUUID(),tick,length,frets:tab.frets,
      slide:slideBetween(attacks[i-1],group,prediction.contour)};
    if (chord) note.chord = chord;
    if (confirmedMute && (chord || tab.notes.length===1)) muted.push(note);
    else if ((chord||tab.notes.length===1) && tab.notes.some(item=>item.midi<=54&&item.strength>=.47)
        && tab.notes.every(item=>eventTime(item.end)-eventTime(item.start)<=.20)) muted.push(note);
    notes.push(note);
  }
  // 한 번의 짧은 음만으로 주법을 붙이지 않고 저음 어택의 반복을 확인한다.
  for (const [i,note] of muted.entries()) {
    const previousGap=muted[i-1]?(note.tick-muted[i-1].tick)*unit:Infinity;
    const nextGap=muted[i+1]?(muted[i+1].tick-note.tick)*unit:Infinity;
    if (Math.max(previousGap,nextGap)<=.40 || note.chord&&Math.min(previousGap,nextGap)<=.40) note.palmMute=true;
  }
  return {instrument:"guitar",duration,...beat,beatsPerBar:4,notes};
}

// 드럼이 없는 녹음에서는 세기 변화보다 실제 피킹 시점이 박자를 더 잘 보여 주기도 한다.
function pickingGrid({attack,frameCount}, beat, duration) {
  if (duration<12) return beat;
  const pulses=[];
  let weight=0;
  for (let frame=1;frame<frameCount-1;frame++) {
    let strength=0;
    for (let midi=opens[0];midi<=opens.at(-1)+24;midi++) {
      const i=frame*pitches+midi-midiOffset;
      const value=attack[i];
      if (value>.48 && value>attack[i-pitches] && value>=attack[i+pitches]) strength+=value**2;
    }
    if (strength) {
      weight+=strength;
      pulses.push({angle:eventTime(frame)*Math.PI/30,strength});
    }
  }
  if (pulses.length<24) return beat;
  function evaluate(bpm) {
    let x=0, y=0, x2=0, y2=0, x4=0, y4=0;
    for (const {angle,strength} of pulses) {
      const cos=Math.cos(angle*bpm), sin=Math.sin(angle*bpm);
      const cos2=cos*cos-sin*sin, sin2=2*cos*sin;
      x+=strength*cos;
      y+=strength*sin;
      x2+=strength*cos2;
      y2+=strength*sin2;
      x4+=strength*(cos2*cos2-sin2*sin2);
      y4+=strength*2*cos2*sin2;
    }
    const score=(.4*Math.hypot(x,y)+.8*Math.hypot(x2,y2)+Math.hypot(x4,y4))/weight;
    const unit=15/bpm;
    const sixteenth=Math.atan2(y4,x4)*unit/(2*Math.PI);
    const eighth=Math.atan2(y2,x2)*unit/Math.PI;
    let offset=sixteenth+Math.round((eighth-sixteenth)/unit)*unit;
    if (offset>.025) offset-=2*unit;
    return {bpm,offset,score};
  }
  const original=evaluate(beat.bpm);
  if (original.score>.65) return beat;
  let best=original;
  for (let i=550;i<=1850;i++) {
    const candidate=evaluate(i/10);
    if (candidate.score>best.score) best=candidate;
  }
  // 약한 주기나 비슷한 후보로 원래의 템포와 위상을 바꾸지 않는다.
  const threshold=Math.max(.2,1.3/Math.sqrt(pulses.length));
  if (best.score<threshold || best.score<original.score+.10) return beat;
  return {bpm:best.bpm, offset:best.offset, tempoDetected:true};
}

export async function transcribeGuitar(wave, original, ort, session, report, settings) {
  const [left,right]=await Promise.all([monoSignal(wave,2,"left"),monoSignal(wave,2,"right")]);
  // 모노로 복제된 트랙은 한 번만 추론한다.
  const stereo=left.signal.some((sample,i)=>sample!==right.signal[i]);
  const signals=stereo?[left.signal,right.signal]:[left.signal];
  const reference=settings ? null : (await monoSignal(original)).signal;
  let beat=settings??beatGrid(reference,true);
  // 저장했다 다시 연 독주 프로젝트는 동일한 녹음도 서로 다른 Blob으로 복원된다.
  const direct=!settings && (wave===original || (reference.length===Math.ceil(left.signal.length/2)
    && reference.every((value,i)=>{
      const j=2*i;
      if (j+1>=left.signal.length) return true;
      const mix=(left.signal[j]+right.signal[j]+left.signal[j+1]+right.signal[j+1])/4;
      return Math.abs(value-mix)<1/32768 || i===reference.length-1;
    })));
  if (!settings&&!beat.tempoDetected) beat=beatGrid((await monoSignal(wave)).signal,true);
  const prediction=await infer(signals,ort,session,report);
  if (!settings && (direct || !beat.tempoDetected)) beat=pickingGrid(prediction,beat,left.duration);
  return guitarScore(prediction,beat,left.duration,signals);
}
