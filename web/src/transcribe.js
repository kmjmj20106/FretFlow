import FFT from "fft.js";
import { monoSignal, RATE } from "./wave.js";

const tuning = {bass:[28,33,38,43], guitar:[40,45,50,55,59,64]};
const lengths = [1,2,3,4,6,8,12,16];
const rate = RATE / 4;
const hop = Math.floor(rate / 50);
const step = hop / rate;

export function beatGrid(signal, guitarGrid = false) {
  const frames = Math.floor(signal.length / hop);
  if (frames < 100) return {bpm:120, offset:0, tempoDetected:false};
  const envelope = new Float32Array(frames);
  let peak = 0;
  for (let frame = 0; frame < frames; frame++) {
    let sum = 0;
    for (let i = 0; i < hop; i++) sum += signal[frame*hop+i] ** 2;
    envelope[frame] = Math.sqrt(sum / hop);
    peak = Math.max(peak, envelope[frame]);
  }
  const flux = envelope.map((value,i) => i < 2 ? 0 : Math.max(0, value-Math.max(envelope[i-1],envelope[i-2])-peak*.012));
  const total = flux.reduce((sum,x) => sum + x*x,0);
  if (total < 1e-5) return {bpm:120, offset:0, tempoDetected:false};
  const correlations = new Map();
  function correlation(lag) {
    if (correlations.has(lag)) return correlations.get(lag);
    let sum = 0;
    for (let i = lag; i < flux.length; i++) sum += flux[i]*flux[i-lag];
    const value = sum / total;
    correlations.set(lag,value);
    return value;
  }
  let bestLag = 0;
  let best = 0.11;
  for (let lag = Math.ceil(60/210/step); lag <= Math.floor(60/55/step); lag++) {
    const value = correlation(lag) + .38*correlation(lag*2) - .11*Math.abs(Math.log2(60/(lag*step*114)));
    if (value > best) { best = value; bestLag = lag; }
  }
  if (!bestLag) return {bpm:120, offset:0, tempoDetected:false};
  let refined = bestLag;
  if (guitarGrid) {
    // 강한 백비트를 두 배 템포로 해석하지 않도록 반템포의 반복도 확인한다.
    const doubledLag = 2 * bestLag;
    if (60/(bestLag*step) >= 140
        && Math.max(correlation(doubledLag-1),correlation(doubledLag)) >= .69*correlation(bestLag)) bestLag=doubledLag;
    refined = bestLag;
    // 여러 박에 걸쳐 가장 잘 겹치는 간격으로 짧은 RMS 창의 반올림 오차를 줄인다.
    const scorePeriod = lag => {
      const interpolate = at => {
        const left=Math.floor(at), fraction=at-left;
        return correlation(left)*(1-fraction)+correlation(left+1)*fraction;
      };
      return interpolate(lag) + .55*interpolate(2*lag) + .46*interpolate(4*lag) + .24*interpolate(8*lag);
    };
    let refinedScore = scorePeriod(bestLag);
    for (let delta = -10; delta <= 10; delta++) {
      const lag = bestLag + delta * .125;
      const score = scorePeriod(lag);
      if (score > refinedScore) { refined = lag; refinedScore = score; }
    }
  } else {
    const a = correlation(bestLag-1), b = correlation(bestLag), c = correlation(bestLag+1);
    const curve = a-2*b+c;
    if (curve < -1e-6) refined += Math.max(-.5,Math.min(.5,.5*(a-c)/curve));
  }
  let period = refined * step;
  // 일정한 곡에서는 전 구간에서 16분음표 간격이 가장 선명한 템포를 찾는다.
  // 템포가 흔들리는 녹음에서는 짧은 구간의 반복으로 구한 값을 사용한다.
  if (guitarGrid && frames*step >= 24) {
    const weight = flux.reduce((sum,value) => sum+value,0);
    const center = 60/period;
    const resolution = Math.max(.01, 60/(frames*step*20));
    const pulses = [];
    for (let i=0; i<flux.length; i++) if (flux[i]>0) pulses.push(i);
    const coherence=(bpm,harmonic)=>{
      const angle=2*Math.PI*harmonic*bpm*step/60;
      let real=0, imaginary=0;
      for (const i of pulses) {
        real+=flux[i]*Math.cos(angle*i);
        imaginary+=flux[i]*Math.sin(angle*i);
      }
      return Math.hypot(real,imaginary)/weight;
    };
    const refineBand=target=>{
      const radius=Math.max(1,target*.015);
      let bestBPM=target,strength=0;
      for(let bpm=target-radius;bpm<=target+radius;bpm+=resolution) {
        const value=coherence(bpm,4);
        if(value>strength) { strength=value; bestBPM=bpm; }
      }
      return {bpm:bestBPM,strength};
    };
    let candidate=refineBand(center);
    if(center>=94 && candidate.strength<.35) {
      // 4분할을 3분할로 잘못 센 경우에만 3:4 후보를 비교한다.
      const alternative=refineBand(center*.75);
      if (alternative.strength>=candidate.strength+.23 && coherence(alternative.bpm,1)>=.105
          && coherence(alternative.bpm,2)>=.12) candidate=alternative;
    }
    if(candidate.strength>=.19) period=60/candidate.bpm;
  }
  const phases = new Float64Array(24);
  for (let i=0;i<flux.length;i++) phases[Math.round((i*step/period%1)*24)%24] += flux[i];
  const phase = phases.indexOf(Math.max(...phases)) * period / 24;
  return {bpm:Math.round(600/period)/10, offset:phase>.025 ? phase-period : phase, tempoDetected:true};
}

// 한 음이 다음 줄을 가리거나 같은 칸에 겹치지 않도록 운지 전에 타이밍을 정리한다.
function bassEvents(pitches, power, brightness, beat) {
  const unit=15/beat.bpm;
  const minimumFrames=Math.min(3,Math.max(2,Math.round(unit*.33/step)));
  const rounded=pitches.map(value=>value===null?null:Math.round(value));
  const smoothed=rounded.map((value,i)=>rounded[i-1]!=null && rounded[i-1]===rounded[i+1]
    && power[i]>.6*Math.min(power[i-1],power[i+1]) ? rounded[i-1] : value);
  const attacks = brightness.map((value,i)=>{
    if (i<4 || value<brightness[i-1] || value<=brightness[i+1]) return false;
    // 같은 음을 다시 뜯을 때 저음의 크기는 유지돼도 고역의 어택은 짧게 튄다.
    const earlier = Math.max(...brightness.slice(i-4,i));
    return value>earlier*1.75 && value>power[i]*.01 && power[i]>.65*power[i-1];
  });
  const events=[];
  for (let from=0;from<smoothed.length;) {
    const midi=smoothed[from];
    let end=from+1;
    while (end<smoothed.length && smoothed[end]===midi) {
      if (midi!==null && end-from>=3 && (attacks[end] || power[end]>1.55*power[end-1])) break;
      end++;
    }
    const frames=end-from;
    if (midi!==null && frames>=minimumFrames) {
      const tick=Math.max(0,Math.round(((from-.5)*step-beat.offset)/unit));
      const previous=events.at(-1);
      // 음정 추적이 잠깐 끊긴 구간과 슬라이드 중간의 짧은 반음은 별도 음표로 세지 않는다.
      const shortGap=previous && from-previous.end<=1 && previous.midi===midi;
      if (shortGap && !attacks.slice(previous.end,from+1).some(Boolean)
          && power[from]<1.55*Math.min(...power.slice(previous.end-1,from+1))) {
        previous.end=end;
      } else if (!previous || tick!==previous.tick) {
        events.push({midi,tick,from,end});
      } else if (frames>previous.end-previous.from) {
        events[events.length-1]={midi,tick,from,end};
      }
    }
    from=end;
  }
  // 긴 슬라이드는 지나가는 프렛에서 잠깐씩 다른 음표로 검출될 수 있다.
  return events.filter((event,i)=>{
    if (i===0 || i===events.length-1 || event.end-event.from>5) return true;
    if ((event.midi-events[i-1].midi)*(events[i+1].midi-event.midi)<=0) return true;
    return !isSlide(pitches,events[i-1],events[i+1]);
  });
}

function isSlide(pitches, previous, current) {
  if (!previous || current.from-previous.end>18 || Math.abs(previous.midi-current.midi)<2) return false;
  const direction=Math.sign(current.midi-previous.midi);
  const distance=Math.abs(current.midi-previous.midi);
  // 시작음과 도착음 사이에서 실제 음높이가 같은 방향으로 연속 이동했는지 확인한다.
  let first=null, last=null;
  let gap=0;
  for (const pitch of pitches.slice(previous.end-2,current.from+2)) {
    if (pitch===null) {
      if (++gap>1) return false;
      continue;
    }
    gap=0;
    const progress=(pitch-previous.midi)*direction;
    if (progress<-.4 || progress>distance+.4) return false;
    if (last!==null && (progress<last-.12 || progress>last+1.8)) return false;
    if (progress<.3 || progress>distance-.3) continue;
    first??=progress;
    last=progress;
  }
  return first!==null && last-first>=.45;
}

export async function transcribe(wave, original, instrument, report, settings) {
  const {signal,duration} = await monoSignal(wave);
  let beat = settings??beatGrid((await monoSignal(original)).signal,true);
  if (!settings && !beat.tempoDetected) beat = beatGrid(signal,true);
  const opens = tuning[instrument];
  // 저음 E의 두 주기 이상을 담는 짧은 창으로 빠르게 반복하는 16분음표를 구분한다.
  const frameSize = 640;
  const fft = new FFT(2048);
  const input = new Float64Array(fft.size);
  const spectrum = fft.createComplexArray(), inverse = fft.createComplexArray();
  const prefix = new Float64Array(frameSize+1);
  const frequency = midi => 440 * 2 ** ((midi - 69) / 12);
  const minLag = Math.max(3, Math.floor(rate / frequency(opens.at(-1)+24.6)));
  const maxLag = Math.min(frameSize/2, Math.ceil(rate / frequency(opens[0]-.6)));
  const diff = new Float64Array(maxLag+2);
  const pitches = [], power = [], brightness = [];
  let peak = 0;
  for (const sample of signal) peak = Math.max(peak, Math.abs(sample));
  const floor = Math.max(.00035, Math.min(.002, peak * .016));
  for (let start=0;start<signal.length;start+=hop) {
    let p = 0, high = 0;
    for (let i=start;i<Math.min(start+hop,signal.length);i++) {
      p+=signal[i]**2;
      if (i>=2) high+=(signal[i]-2*signal[i-1]+signal[i-2])**2;
    }
    brightness.push(Math.sqrt(high/hop));
    p = Math.sqrt(p/hop);
    power.push(p);
    let pitch = null;
    if (p > floor) {
      let mean = 0;
      for (let i=0;i<frameSize;i++) {
        input[i] = signal[start-frameSize/2+i] ?? 0;
        mean += input[i]/frameSize;
      }
      for (let i=0;i<frameSize;i++) {
        input[i] -= mean;
        prefix[i+1] = prefix[i]+input[i]**2;
      }
      fft.realTransform(spectrum,input);
      fft.completeSpectrum(spectrum);
      for (let i=0;i<spectrum.length;i+=2) {
        spectrum[i]=spectrum[i]**2+spectrum[i+1]**2;
        spectrum[i+1]=0;
      }
      fft.inverseTransform(inverse,spectrum);
      let sum = 0;
      diff[0]=1;
      for (let lag=1;lag<=maxLag+1;lag++) {
        const error = Math.max(0,prefix[frameSize-lag]+prefix[frameSize]-prefix[lag]-2*inverse[lag*2])/(frameSize-lag);
        sum+=error; diff[lag]=sum>0?error*lag/sum:1;
      }
      const trough = i=>diff[i]<diff[i-1]&&diff[i]<=diff[i+1];
      for (let lag=minLag;lag<=maxLag;lag++) {
        if (!trough(lag) || diff[lag]>=.22) continue;
        let place=lag;
        if (diff[lag]>.045 && 2*lag+2<=maxLag) {
          for(let alt=2*lag-2;alt<=2*lag+2;alt++) if(trough(alt)&&diff[alt]<diff[place]*.42) place=alt;
        }
        const a=diff[place-1], b=diff[place], c=diff[place+1];
        const offset=.5*(a-c)/Math.max(1e-12,a-2*b+c);
        const midi=69+12*Math.log2(rate/(place+offset)/440);
        if (Math.round(midi)>=opens[0] && Math.round(midi)<=opens.at(-1)+24) { pitch=midi; break; }
      }
    }
    pitches.push(pitch);
    if (pitches.length%256===0) report(start/signal.length);
  }
  const events=bassEvents(pitches,power,brightness,beat);
  const notes=[];
  let previous=null;
  const unit=15/beat.bpm;
  for (const [index,event] of events.entries()) {
    const {midi,tick,from,end}=event;
    const positions=opens.map((open,string)=>({string,fret:midi-open})).filter(pos=>pos.fret>=0&&pos.fret<=24);
    const sliding=isSlide(pitches,previous,event);
    function cost(pos) {
      const moved=previous&&from-previous.end<=5
        ?Math.abs(previous.string-pos.string)*.8+Math.abs(previous.fret-pos.fret)*.5:0;
      const slideBonus=sliding&&previous.string===pos.string&&previous.fret&&pos.fret?3:0;
      return moved + pos.fret*.035 - slideBonus;
    }
    const {string,fret}=positions.reduce((a,b)=>cost(a)<=cost(b)?a:b);
    const frets=opens.map((_,i)=>i===string?fret:null);
    const hold=(end-from)*step/unit;
    const gap=(events[index+1]?.tick??Infinity)-tick;
    const length=lengths.reduce((a,b)=>b<=gap&&Math.abs(b-hold)<Math.abs(a-hold)?b:a);
    const slide=sliding&&previous.string===string&&previous.fret>0&&fret>0;
    notes.push({id:crypto.randomUUID(),tick,length,frets,slide});
    previous={...event,string,fret};
  }
  return {instrument,duration,...beat,beatsPerBar:4,notes};
}
