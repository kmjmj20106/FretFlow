import { readFile, rename, writeFile } from "node:fs/promises";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import * as ort from "./vendor/ort/ort.wasm.min.mjs";
import { splitGuitar } from "./src/stereo-guitar.js";
import { transcribeGuitar } from "./src/guitar-transcription.js";
import { transcribe as transcribeBass } from "./src/transcribe.js";
import { waveInfo } from "./src/wave.js";

const emit = event => process.stdout.write(JSON.stringify(event)+"\n");
const convert = promisify(execFile);
const bass = process.argv[2] === "--bass";
const [stemPath, originalPath, outputPath, tempo, offset] = process.argv.slice(bass ? 3 : 2);

async function transcribe() {
  const stem = new Blob([await readFile(stemPath)]);
  await waveInfo(stem);
  let original = stem;
  if (stemPath !== originalPath) {
    try {
      original = new Blob([await readFile(originalPath)]);
      await waveInfo(original);
    } catch {
      try {
        const {stdout} = await convert("ffmpeg",["-nostdin","-v","error","-protocol_whitelist","file,pipe",
          "-i",originalPath,"-t","480","-map","0:a:0","-map_metadata","-1","-ar","44100","-ac","2","-c:a","pcm_s16le","-f","wav","pipe:1"],
          {encoding:"buffer",maxBuffer:96*1024*1024,timeout:90000});
        // 파이프로 나온 WAV의 크기 필드를 실제 길이로 교체한다.
        let marker=12;
        while (marker+8<=stdout.length && stdout.toString("ascii",marker,marker+4)!=="data") {
          const size=stdout.readUInt32LE(marker+4);
          marker += 8+size+size%2;
        }
        if (marker<36 || marker+8>=stdout.length) throw Error("WAV");
        stdout.writeUInt32LE(stdout.length-8,4);
        stdout.writeUInt32LE(stdout.length-marker-8,marker+4);
        original = new Blob([stdout]);
        await waveInfo(original);
      } catch { original = stem; }
    }
  }
  const settings=tempo&&offset!==undefined?{bpm:Number(tempo),offset:Number(offset),tempoDetected:false}:undefined;
  if (bass) {
    const result=await transcribeBass(stem,original,"bass",
      progress=>emit({type:"progress",progress,message:"베이스 음표 분석 중"}),settings);
    await writeFile(outputPath,JSON.stringify(result));
    return;
  }
  ort.env.wasm.numThreads = 1;
  ort.env.wasm.wasmPaths = new URL("./vendor/ort/",import.meta.url).href;
  const session = await ort.InferenceSession.create(await readFile(new URL("./models/basic-pitch.onnx",import.meta.url)));
  try {
    const result=await transcribeGuitar(stem,original,ort,session,
      progress=>emit({type:"progress",progress,message:"기타 양쪽 채널 분석 중"}),settings);
    await writeFile(outputPath,JSON.stringify(result));
  } finally {
    await session.release();
  }
}
async function split() {
  const stem=new Blob([await readFile(originalPath)]);
  const parts=await splitGuitar(stem,progress=>emit({type:"progress",progress,message:"기타 파트 분리 중"}));
  if (!parts) return;
  const destinations=[outputPath,tempo];
  for (const [index,part] of parts.entries()) {
    await writeFile(destinations[index]+".tmp",Buffer.from(await part.arrayBuffer()));
  }
  for (const path of destinations) await rename(path+".tmp",path);
}

try {
  if (stemPath==="--split") await split();
  else await transcribe();
} catch (error) {
  emit({type:"error",message:error.message});
  process.exitCode=1;
}
