import assert from "node:assert/strict";
import test from "node:test";
import { readFile } from "node:fs/promises";
import * as ort from "onnxruntime-web";
import { transcribeGuitar } from "../src/guitar-transcription.js";
import { newProject, openProject, saveProject } from "../src/project.js";
import { transcribe } from "../src/transcribe.js";
import { RATE, stereoWave, waveInfo } from "../src/wave.js";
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

    const oneSided = stereoWave(new Float32Array(audio.length),audio);
    const settings = {bpm:80,offset:0,tempoDetected:false};
    const left = await transcribeGuitar(oneSided,oneSided,ort,session,()=>{},settings,"left");
    const right = await transcribeGuitar(oneSided,oneSided,ort,session,()=>{},settings,"right");
    assert.equal(left.notes.length,0);
    assert.deepEqual(right.notes.map(note => note.frets),result.notes.map(note => note.frets));
    const project = {...newProject("기타",2), tracks:["guitar"], scores:{guitar:right}, activeTab:"guitar"};
    const files = new Map([["source",oneSided],["guitar",oneSided]]);
    const restored = await openProject(await saveProject(project,files));
    assert.equal(restored.project.scores.guitar.guitarChannel,"right");
  } finally {
    await session.release();
  }
});
