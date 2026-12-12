import { importer } from "@coderline/alphatab";
import { scoreSeconds } from "./score-time.js";
import { MAX_SECONDS } from "./wave.js";

const tickSize=240;
const guitar=[40,45,50,55,59,64], bass=[28,33,38,43];
const guitarTracks=["guitar","electric-guitar-1","electric-guitar-2","electric-guitar-3","acoustic-guitar","electric-guitar"];
const lengths=[1,2,3,4,6,8,12,16];
const unrecognized=()=>Error("기타 또는 베이스 악보를 읽을 수 없어요. MusicXML이나 Guitar Pro 파일을 확인하세요.");

function hasFingering(note, opens) {
  return Number.isInteger(note.string) && note.string>=1 && note.string<=opens.length
    && Number.isInteger(note.fret) && note.fret>=0 && note.fret<=24;
}

function readStaff(staff, bars, opens) {
  const groups=new Map();
  for (const [index,bar] of staff.bars.entries()) {
    if (!bars[index]) continue;
    for (const voice of bar.voices) for (const beat of voice.beats) {
      if (beat.isRest || !beat.notes.length) continue;
      const tick=Math.max(0,Math.round((bars[index].start+beat.displayStart)/tickSize));
      if (!groups.has(tick)) groups.set(tick,[]);
      groups.get(tick).push(...beat.notes);
    }
  }
  const notes=[], origins=new Map();
  for (const [tick,group] of [...groups].sort(([a],[b])=>a-b)) {
    // 여러 성부가 함께 시작하면 지정된 줄부터 배치하고 한 타브 화음으로 합친다.
    group.sort((a,b)=>Number(hasFingering(b,opens))-Number(hasFingering(a,opens)) || a.realValue-b.realValue);
    const frets=opens.map(()=>null);
    const event={id:crypto.randomUUID(),tick,length:1,frets,slide:false,palmMute:false,deadStrings:[]};
    for (const note of group) {
      const duration=note.beat.displayDuration/tickSize;
      const length=lengths.reduce((a,b)=>Math.abs(a-duration)<=Math.abs(b-duration)?a:b);
      const origin=origins.get(note.tieOrigin);
      if (origin && lengths.includes(tick+length-origin.tick)) {
        origin.length=Math.max(origin.length,tick+length-origin.tick);
        origins.set(note,origin);
        continue;
      }
      let string=note.string-1, fret=note.fret;
      if (hasFingering(note,opens) && frets[string]===fret) {
        origins.set(note,event);
        event.length=Math.max(event.length,length);
        continue;
      }
      if (!hasFingering(note,opens) || frets[string]!==null) {
        const playable=opens.map((open,i)=>({i,fret:note.realValue-open})).filter(item=>
          frets[item.i]===null&&item.fret>=0&&item.fret<=24).sort((a,b)=>a.fret-b.fret);
        if (!playable.length) continue;
        ({i:string,fret}=playable[0]);
      }
      frets[string]=fret;
      if (note.isDead) event.deadStrings.push(string);
      event.length=Math.max(event.length,length);
      event.palmMute ||= Boolean(note.beat.isPalmMute || note.isPalmMute);
      event.slide ||= note.slideInType!==0 || Boolean(note.slideOrigin);
      origins.set(note,event);
    }
    if (frets.some(value=>value!==null)) notes.push(event);
  }
  return notes;
}

export async function importNotation(file) {
  if (file.size>12*1024*1024) throw Error("12MB 이하의 악보를 선택하세요.");
  let document;
  try { document=importer.ScoreLoader.loadScoreFromBytes(new Uint8Array(await file.arrayBuffer())); }
  catch { throw unrecognized(); }
  const score={};
  const bars=document.masterBars;
  if (!bars.length || bars.length>1000) throw unrecognized();
  const first=bars[0];
  const beatsPerBar=first.timeSignatureNumerator*4/first.timeSignatureDenominator;
  if (![2,3,4,5,6,7].includes(beatsPerBar) || bars.some(bar=>bar.timeSignatureNumerator!==first.timeSignatureNumerator
      || bar.timeSignatureDenominator!==first.timeSignatureDenominator)) {
    throw Error("가져오기는 박자표가 일정한 악보를 지원해요.");
  }
  if (bars.some(bar=>bar.alternateEndings || bar.isRepeatStart || bar.isRepeatEnd || bar.isAnacrusis
      || bar.directions?.size)) {
    throw Error("반복·도돌이표나 못갖춘마디를 펼친 악보로 내보내 주세요.");
  }

  const bpm=document.tempo||120;
  const changes=new Map([[0,bpm]]);
  for (const bar of bars) for (const entry of bar.tempoAutomations) {
    if (entry.value>=35&&entry.value<=300) changes.set(Math.round((bar.start+bar.calculateDuration()*entry.ratioPosition)/tickSize),entry.value);
  }
  const tempoMap=[...changes].sort(([a],[b])=>a-b).map(([tick,bpm])=>({tick,bpm}));
  const base={bpm:tempoMap[0].bpm,offset:0,tempoMap,tempoDetected:false,beatsPerBar,
    meter:{beats:first.timeSignatureNumerator,unit:first.timeSignatureDenominator}};
  const end=bars.at(-1);
  const duration=scoreSeconds(base,(end.start+end.calculateDuration())/tickSize);
  if (duration<=0||duration>MAX_SECONDS) throw Error("8분 이내의 악보를 선택하세요.");

  for (const track of document.tracks) {
    if (track.isPercussion) continue;
    const frettedName=/guit|bass|기타|베이스/i.test(track.name??"");
    const staff=track.staves.find(staff=>staff.tuning.length===4||staff.tuning.length===6)
      ?? (frettedName||track.playbackInfo.program>=24&&track.playbackInfo.program<=39 ? track.staves[0] : null);
    if (!staff) continue;
    const instrument=staff.tuning.length===4||!staff.tuning.length&&(/bass|베이스/i.test(track.name??"")||track.playbackInfo.program>=32&&track.playbackInfo.program<=39)?"bass":"guitar";
    const available=instrument==="bass"?["bass"]:guitarTracks;
    const id=available.find(key=>!score[key]);
    if (!id) continue;
    const opens=staff.tuning.length ? [...staff.tuning].reverse().map(midi=>midi+staff.capo) : instrument==="bass"?bass:guitar;
    if (opens.length!==(instrument==="bass"?4:6)) continue;
    const notes=readStaff(staff,bars,opens);
    if (notes.length) score[id]={...base,instrument,duration,tuning:opens,trackName:track.name?.slice(0,80),notes};
  }
  const tracks=Object.keys(score);
  if (!tracks.length) throw unrecognized();
  return {title:document.title?.trim()||file.name.replace(/\.[^.]+$/,""), duration, tracks, scores:score};
}
