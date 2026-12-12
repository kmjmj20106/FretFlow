import assert from "node:assert/strict";
import test from "node:test";
import { readFile } from "node:fs/promises";
import * as ort from "onnxruntime-web";
import { createDemo } from "../src/demo.js";
import { transcribeGuitar } from "../src/guitar-transcription.js";
import { newProject, openProject, saveProject } from "../src/project.js";
import { transcribe } from "../src/transcribe.js";
import { RATE, monoSignal, stereoWave, waveInfo } from "../src/wave.js";
import { exporter, importer } from "@coderline/alphatab";
import { importNotation } from "../src/score-import.js";
import { addAnchor, alignTime, scoreSeconds, scoreTick } from "../src/score-time.js";
import { splitGuitar } from "../src/stereo-guitar.js";
import { parseVideoURL } from "../src/youtube.js";

const tone = Float32Array.from({length: RATE}, (_, i) =>
  .3 * Math.sin(2 * Math.PI * 55 * i / RATE) * Math.sin(Math.PI * i / RATE));
const wav = stereoWave(tone, tone);

test("베이스 전사와 편집 내용이 WAV 및 재생 위치와 함께 복원된다", async () => {
  const score = await transcribe(wav, wav, "bass", () => {});
  assert.equal(score.duration, 1);
  assert.ok(score.notes.some(note => note.frets[1] === 0 || note.frets[0] === 5));
  score.notes[0].slide = true;
  score.notes[0].length = 3;
  const project = Object.assign(newProject("연습", 1), {
    tracks: ["bass"], selectedTracks: ["bass"], scores: {bass: score},
    activeTab: "bass", playhead: .25, playOriginal: false, speed: .75,
    youtube: {id:"M7lc1UVf-VE", offset:2.25, selected:true},
  });
  const {project: restored, files} = await openProject(
    await saveProject(project, new Map([["source", wav], ["bass", wav]])));
  assert.deepEqual(restored, project);
  assert.equal((await waveInfo(files.get("bass"))).duration, 1);
  assert.deepEqual(await files.get("bass").arrayBuffer(), await wav.arrayBuffer());
});

test("깨진 프로젝트와 유효하지 않은 트랙을 거부한다", async () => {
  await assert.rejects(openProject(new Blob(["broken"])));
  const project = newProject("연습", 1);
  await assert.rejects(saveProject({...project, youtube:{id:"https://example.org/",offset:0,selected:true}},new Map([["source",wav]])));
  project.tracks = ["../../source"];
  await assert.rejects(saveProject(project, new Map()));
});

test("YouTube 영상 주소와 시작 시간을 정규화한다", () => {
  const id = "M7lc1UVf-VE";
  assert.deepEqual(parseVideoURL("https://youtu.be/" + id + "?t=1m30s"), {id,start:90});
  for (const path of ["/watch?v=", "/shorts/", "/live/", "/embed/"]) {
    assert.deepEqual(parseVideoURL("https://www.youtube.com" + path + id), {id,start:0});
  }
  assert.equal(parseVideoURL("https://youtube.com.example.org/watch?v=" + id), null);
  assert.equal(parseVideoURL("https://youtube.com/playlist?list=abc"), null);
});

test("동시에 울리는 기타 화음을 한 타브 위치에 기록한다", async () => {
  ort.env.wasm.numThreads = 1;
  const model = await readFile(new URL("../models/basic-pitch.onnx", import.meta.url));
  const session = await ort.InferenceSession.create(model);
  try {
    const expected = [45,52,57,61,64];
    const audio = new Float32Array(RATE*2);
    for (const [index,midi] of expected.entries()) {
      const fundamental = 2*Math.PI*440*2**((midi-69)/12);
      const attack = Math.round(RATE*(.2+index*.01));
      for (let sample=0; sample<RATE*.8; sample++) {
        const t = sample/RATE;
        const wave = Math.sin(fundamental*t)+.4*Math.sin(2*fundamental*t)
          +.24*Math.sin(3*fundamental*t)+.10*Math.sin(4*fundamental*t);
        audio[attack+sample] += .09*wave*Math.min(t/.006,1)*Math.exp(-4*t);
      }
    }
    const input = stereoWave(audio,audio);
    const result = await transcribeGuitar(input,input,ort,session,()=>{},
      {bpm:80,offset:0,tempoDetected:false});
    assert.equal(result.bpm,80);
    assert.equal(result.notes.length,1);
    assert.equal(result.notes[0].tick,1);
    const pitches = [40,45,50,55,59,64].flatMap((base,string) => {
      const fret = result.notes[0].frets[string];
      return fret === null ? [] : [base+fret];
    }).sort((a,b) => a-b);
    assert.deepEqual(pitches,expected);

    for (const input of [stereoWave(new Float32Array(audio.length),audio),
      stereoWave(audio,new Float32Array(audio.length))]) {
      const automatic = await transcribeGuitar(input,input,ort,session,()=>{},{bpm:80,offset:0,tempoDetected:false});
      assert.deepEqual(automatic.notes.map(note=>note.frets),result.notes.map(note=>note.frets));
    }

    const muted = new Float32Array(RATE*2);
    for (let hit=0;hit<6;hit++) for (const midi of [40,47,52]) {
      const frequency=2*Math.PI*440*2**((midi-69)/12), start=Math.round(RATE*(.2+hit*.1875));
      for (let i=0;i<RATE*.15;i++) {
        const t=i/RATE;
        muted[start+i]+=.12*(Math.sin(frequency*t)+.5*Math.sin(2*frequency*t))*Math.min(t/.004,1)*Math.exp(-32*t);
      }
    }
    const shortChords=stereoWave(muted,muted.map(value=>value*.85));
    const shortScore=await transcribeGuitar(shortChords,shortChords,ort,session,()=>{},
      {bpm:80,offset:0,tempoDetected:false});
    assert.ok(shortScore.notes.filter(note=>note.palmMute&&note.chord==="E5"&&note.frets[0]===0&&note.frets[1]===2).length>=4);
  } finally {
    await session.release();
  }
});

test("Guitar Pro 악보와 영상 싱크점을 음원 없이 저장하고 다시 연다", async () => {
  const sample=importer.ScoreLoader.loadAlphaTex('\\title "연습" \\tempo 80 . :8 (2.6 4.5) r 5.2 5.2 | :4 0.6 0.5 0.4 0.3');
  const file = new File([new exporter.Gp7Exporter().export(sample)],"practice.gp");
  const score=await importNotation(file);
  assert.equal(score.scores.guitar.bpm,80);
  assert.equal(score.scores.guitar.notes[0].frets.filter(fret=>fret!==null).length,2);
  assert.equal(scoreSeconds(score.scores.guitar,16),3);
  const first=addAnchor([],{score:0,video:2.0});
  const both=addAnchor(first,{score:3,video:5.4});
  assert.ok(Math.abs(alignTime(both,1.5)-3.7)<1e-9);
  assert.ok(Math.abs(alignTime(both,3.7,true)-1.5)<1e-9);
  assert.equal(addAnchor(both,{score:1,video:6}),null);
  assert.equal(scoreTick(score.scores.guitar,3),16);
  const project={...newProject(score.title,score.duration),...score,scoreOnly:true,activeTab:"guitar",
    youtube:{id:"M7lc1UVf-VE",offset:0,selected:true,anchors:both}};
  assert.deepEqual((await openProject(await saveProject(project,new Map()))).project,project);
});

test("명확하게 다른 스테레오 위치가 있을 때만 기타 트랙을 나눈다", async () => {
  const wave=(frequency)=>Float32Array.from({length:RATE*2},(_,i)=>.28*Math.sin(i/RATE*frequency*2*Math.PI));
  const l=wave(220), r=wave(660);
  assert.equal(await splitGuitar(stereoWave(l,l)),null);
  const [left,right]=await splitGuitar(stereoWave(l,r));
  const power=signal=>signal.reduce((sum,value)=>sum+value**2,0);
  const measure=async (blob,channel)=>power((await monoSignal(blob,4,channel)).signal);
  assert.ok(await measure(left,"left") > 20*await measure(left,"right"));
  assert.ok(await measure(right,"right") > 20*await measure(right,"left"));
});

test("독주 WAV를 다시 읽어도 피킹 주기로 템포를 찾고 침묵 구간에는 음표를 만들지 않는다", async () => {
  const {project,files}=createDemo();
  const guitar=files.get(project.activeTab);
  const model=await readFile(new URL("../models/basic-pitch.onnx", import.meta.url));
  ort.env.wasm.numThreads=1;
  const session=await ort.InferenceSession.create(model);
  try {
    const tab=await transcribeGuitar(guitar,guitar.slice(),ort,session,()=>{});
    assert.equal(tab.bpm,project.scores[project.activeTab].bpm);
    assert.ok(tab.notes.length>40);
    for (let i=1;i<tab.notes.length;i++) {
      assert.ok(tab.notes[i-1].tick+tab.notes[i-1].length<=tab.notes[i].tick);
    }
    const silent=new Float32Array(RATE*2);
    const input=stereoWave(silent,silent);
    const empty=await transcribeGuitar(input,input,ort,session,()=>{});
    assert.deepEqual(empty.notes,[]);
  } finally { await session.release(); }
});
