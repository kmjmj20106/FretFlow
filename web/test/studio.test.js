import assert from "node:assert/strict";
import test from "node:test";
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
