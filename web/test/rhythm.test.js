import assert from "node:assert/strict";
import test from "node:test";
import { exporter, importer } from "@coderline/alphatab";
import { groupMeasures, rescaleNotes } from "../src/notation.js";
import { importNotation } from "../src/score-import.js";
import { scoreMeasures, scoreSeconds, scoreTick } from "../src/score-time.js";
import { transcribe } from "../src/transcribe.js";
import { RATE, stereoWave } from "../src/wave.js";

function bassLine(pitches,bpm) {
  const interval=15/bpm;
  const signal=new Float32Array(Math.round(RATE*interval*(pitches.length+4)));
  for (const [i,midi] of pitches.entries()) {
    const start=Math.round((i+1)*interval*RATE);
    const frequency=440*2**((midi-69)/12);
    for (let frame=0;frame<Math.round(RATE*interval*.82);frame++) {
      const time=frame/RATE;
      signal[start+frame]=.32*Math.sin(2*Math.PI*frequency*time)*Math.exp(-time*4)*Math.min(1,time/.004);
    }
  }
  return stereoWave(signal,signal);
}

test("수동 BPM을 유지하고 베이스 16분음표 재어택을 겹침 없이 기록한다", async ()=>{
  const pitches=[35,35,35,35,35,31,31,31,31,31,33,33,28,45,45,45];
  for (const bpm of [80,90,120,160]) {
    const input=bassLine(pitches,bpm);
    const score=await transcribe(input,input,"bass",()=>{},{bpm,offset:0,tempoDetected:false});
    assert.equal(score.bpm,bpm);
    assert.equal(score.notes.length,pitches.length);
    for (const [i,note] of score.notes.entries()) {
      const string=note.frets.findIndex(value=>value!==null);
      assert.equal(note.tick,i+1);
      assert.equal([28,33,38,43][string]+note.frets[string],pitches[i]);
      assert.equal(note.length,1);
      assert.equal(note.slide,false);
    }
  }
});

test("베이스의 슬라이드와 두 음을 따로 연주한 경우를 구분한다", async ()=>{
  for (const glide of [0,.08,.2,.35]) {
    const signal=new Float32Array(2*RATE);
    let phase=0;
    for (let i=0;i<signal.length;i++) {
      const time=i/RATE;
      const progress=glide ? Math.max(0,Math.min(1,(time-1)/glide)) : Number(time>=1);
      const midi=30+5*progress;
      phase+=2*Math.PI*440*2**((midi-69)/12)/RATE;
      signal[i]=.3*Math.sin(phase);
    }
    const input=stereoWave(signal,signal);
    const score=await transcribe(input,input,"bass",()=>{},{bpm:90,offset:0,tempoDetected:false});
    assert.equal(score.notes.length,2);
    assert.equal(score.notes[1].slide,glide>0);
    if (glide) assert.equal(score.notes[1].frets[0],7);
  }
});

async function readGuitar(source) {
  const score=importer.ScoreLoader.loadAlphaTex(source);
  const file=new File([new exporter.Gp7Exporter().export(score)],"practice.gp");
  return (await importNotation(file)).scores.guitar;
}

test("두 성부의 동시음을 한 화음으로 합치고 템포 변화 지점의 시간을 보존한다", async ()=>{
  const score=await readGuitar(String.raw`\tempo 90 . :4 5.6 3.5 2.5 5.6 | \tempo 120 0.5 0.4 0.3 0.2 \voice 0.4 0.3 0.2 0.1 | 0.4 0.3 0.2 0.1`);
  assert.deepEqual(score.notes.map(note=>note.tick),[0,4,8,12,16,20,24,28]);
  assert.deepEqual(score.notes[0].frets,[5,null,0,null,null,null]);
  assert.ok(score.notes.every(note=>note.frets.filter(fret=>fret!==null).length===2));
  assert.ok(Math.abs(scoreSeconds(score,20)-(4*60/90+60/120))<1e-9);
  for (let tick=0;tick<=32;tick++) assert.equal(scoreTick(score,scoreSeconds(score,tick)),tick);
});

test("붙임줄은 앞 음의 길이로 이어 주고 같은 음의 새 어택은 보존한다", async ()=>{
  const score=await readGuitar(String.raw`\tempo 90 . :4 5.6 -.6 5.6 5.6`);
  assert.deepEqual(score.notes.map(note=>[note.tick,note.length]),[[0,8],[8,4],[12,4]]);
});

test("마디를 넘은 음표의 길이와 편집 ID를 보존하고 주법을 중복 표시하지 않는다", ()=>{
  const note={id:"tie",tick:15,length:8,slide:true,chord:"E5"};
  const bars=groupMeasures([note],16);
  const parts=[...bars.values()].flat();
  assert.deepEqual(parts.map(n=>[n.tick,n.length,n.continued,n.tied]),[
    [15,1,false,true],[16,6,true,true],[22,1,true,false],
  ]);
  assert.ok(parts.every(n=>n.id===note.id));
  assert.ok(parts.slice(1).every(n=>!n.chord&&!n.slide));
  assert.equal(note.length,8);
});

test("BPM 변경 시 동시음은 묶고 서로 다른 어택은 덮어쓰지 않는다", ()=>{
  const notes=[2,3,4,10,10].map(tick=>({tick,length:8}));
  const result=rescaleNotes(notes,.5);
  assert.deepEqual(result.map(n=>n.tick),[1,2,3,5,5]);
  assert.deepEqual(result.map(n=>n.length),[1,1,2,4,4]);
  assert.equal(notes[0].tick,2);
});

test("싱크 오차로 빈 마디를 추가하지 않고 마지막 마디에 이어진 음은 보존한다", ()=>{
  const score={bpm:96,beatsPerBar:4,duration:30,offset:-.005,notes:[]};
  assert.equal(scoreMeasures(score),12);
  score.notes=[{tick:191,length:2}];
  assert.equal(scoreMeasures(score),13);
  score.tempoMap=[{tick:16,bpm:120}];
  score.notes=[];
  score.duration=4.5;
  assert.equal(scoreMeasures(score),2);
  score.duration+=.1;
  assert.equal(scoreMeasures(score),3);
});
