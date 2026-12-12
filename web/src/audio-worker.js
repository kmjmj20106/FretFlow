import { pcm16, RATE, stereoWave, waveFile } from "./wave.js";
import { transcribe } from "./transcribe.js";
import { splitGuitar } from "./stereo-guitar.js";
import { transcribeGuitar } from "./guitar-transcription.js";

const MODEL_URL = "https://huggingface.co/StemSplitio/htdemucs-6s-onnx/resolve/49df9b6989cf2150840ea65b0bef77a2e471b678/htdemucs_6s_fp16weights.onnx";
const MODEL_SIZE = 136428532;
const MODEL_SHA256 = "7ce55792e2231c93fbf92de95f5fd5b3a5e6c89f7db690dfd693e8f1dce56869";
const SEGMENT = 343980;
const OVERLAP = 85995;
const STEP = SEGMENT - OVERLAP;
const HEADS = ["drums","bass",null,"vocals","guitar","keys"];
let engine, guitarEngine;

function report(message,fraction) {
  postMessage({type:"progress",message,fraction});
}

async function modelBytes() {
  const cache = await caches.open("fretflow-models-v1").catch(() => null);
  const prior = await cache?.match(MODEL_URL);
  const response = prior ?? await fetch(MODEL_URL,{mode:"cors"});
  if (!response.ok || !response.body) throw new Error("분리 모델을 받지 못했어요. 인터넷 연결을 확인하세요.");
  const target = new Uint8Array(MODEL_SIZE);
  const reader = response.body.getReader();
  let offset = 0;
  try {
    for (;;) {
      const {done,value} = await reader.read();
      if (done) break;
      if (offset+value.length>target.length) throw Error("분리 모델의 크기가 올바르지 않아요.");
      target.set(value,offset);
      offset+=value.length;
      report(prior ? "저장된 모델 읽는 중" : "분리 모델 준비 중 · 136 MB",offset/target.length);
    }
  } finally {
    await reader.cancel().catch(()=>{});
  }
  let hash="";
  if (offset===target.length) {
    const digest = new Uint8Array(await crypto.subtle.digest("SHA-256",target));
    hash = Array.from(digest,x=>x.toString(16).padStart(2,"0")).join("");
  }
  if (hash!==MODEL_SHA256) {
    if (prior) await cache?.delete(MODEL_URL);
    throw new Error("분리 모델을 검증하지 못했어요. 다시 시도하세요.");
  }
  if (!prior) await cache?.put(MODEL_URL,new Response(target)).catch(()=>{});
  return target;
}

async function loadRuntime() {
  const ort = await import("./vendor/ort/ort.wasm.min.mjs");
  ort.env.wasm.wasmPaths = new URL("./vendor/ort/",import.meta.url).href;
  ort.env.wasm.numThreads = globalThis.crossOriginIsolated ? Math.min(4, navigator.hardwareConcurrency || 2) : 1;
  return ort;
}

async function loadEngine() {
  report("분리 엔진 준비 중",0);
  const [ort,bytes] = await Promise.all([loadRuntime(),modelBytes()]);
  report("분리 모델 시작 중",null);
  // 그래프에 포함된 상수 연산을 접으면 WASM 메모리 한도를 넘기므로 실행 시 평가한다.
  const session = await ort.InferenceSession.create(bytes, {
    executionProviders: ["wasm"], graphOptimizationLevel: "disabled",
  });
  return {ort,session};
}

async function loadGuitarEngine() {
  const ort = await loadRuntime();
  const model = new URL("./models/basic-pitch.onnx",import.meta.url).href;
  const session = await ort.InferenceSession.create(model,{executionProviders:["wasm"]});
  return {ort,session};
}

async function separate(left,right) {
  if (left.length!==right.length || !left.length || left.length>480*RATE) throw new Error("8분 이하의 음원을 열어 주세요.");
  if (!engine) engine = loadEngine().catch(error=>{engine=null;throw error;});
  const {ort,session}=await engine;
  const output=HEADS.map(id=>id && ({parts:[],tail:new Float32Array(OVERLAP*2),energy:0}));
  const input=new Float32Array(SEGMENT*2);
  const fade=Float32Array.from({length:OVERLAP},(_,i)=>.5-.5*Math.cos(Math.PI*(i+.5)/OVERLAP));
  let signalEnergy=0;
  for(let start=0;start<left.length;start+=STEP) {
    const limit=Math.min(start+SEGMENT,left.length);
    const last=limit===left.length;
    const length=limit-start;
    const written=last ? length : STEP;
    input.fill(0);
    input.set(left.subarray(start,limit));
    input.set(right.subarray(start,limit),SEGMENT);
    report("악기 분리 중",start/left.length);
    const tensor=new ort.Tensor("float32",input,[1,2,SEGMENT]);
    let stems;
    try {
      stems = (await session.run({mix:tensor})).stems;
      if (!stems || stems.data.length!==HEADS.length*2*SEGMENT) throw Error("분리 모델 출력을 읽을 수 없어요.");
      const prediction=stems.data;
      for(let stem=0;stem<HEADS.length;stem++) {
        const holder=output[stem];
        if (!holder) continue;
        const part=new Int16Array(written*2);
        for(let channel=0;channel<2;channel++) {
          const from=(stem*2+channel)*SEGMENT;
          for(let sample=0;sample<written;sample++) {
            let value=prediction[from+sample];
            if(start>0&&sample<OVERLAP) {
              const w=fade[sample];
              value=value*w+holder.tail[2*sample+channel]*(1-w);
            }
            if (!Number.isFinite(value)) throw Error("분리 결과를 읽을 수 없어요.");
            part[2*sample+channel]=pcm16(value);
            if (sample%16===0) holder.energy+=value*value;
          }
          if(!last) for(let i=0;i<OVERLAP;i++) holder.tail[2*i+channel]=prediction[from+STEP+i];
        }
        holder.parts.push(part);
      }
    } finally {
      tensor.dispose();
      stems?.dispose();
    }
    for(let i=start;i<start+written;i+=16) signalEnergy+=left[i]**2+right[i]**2;
    if(last) break;
  }
  const minEnergy=Math.max(signalEnergy*.0007,left.length/16*2*.00035**2);
  const files=Object.fromEntries(HEADS.flatMap((id,i)=>id && output[i].energy>=minEnergy
    ? [[id,waveFile(output[i].parts,left.length)]] : []));
  if(!Object.keys(files).length) throw Error("분리할 수 있는 악기 소리가 없어요.");
  if (files.guitar) {
    report("기타의 스테레오 위치 확인 중",null);
    const split=await splitGuitar(files.guitar,n=>report("기타 파트 분리 중",n));
    if (split) {
      [files["guitar-1"],files["guitar-2"]]=split;
    }
  }
  return files;
}

self.onmessage = async ({data}) => {
  const {kind,value,id}=data;
  try {
    let result;
    if(kind==="separate") result=await separate(value.left,value.right);
    else if(kind==="transcribe") {
      const progress = fraction => report("타브 분석 중",fraction);
      if (value.instrument === "guitar") {
        if (!guitarEngine) guitarEngine = loadGuitarEngine().catch(error=>{guitarEngine=null;throw error;});
        const {ort,session} = await guitarEngine;
        result = await transcribeGuitar(value.wave,value.original,ort,session,progress,value.settings);
      } else {
        result = await transcribe(value.wave,value.original,value.instrument,progress,value.settings);
      }
    }
    else if(kind==="wave") result=stereoWave(value.left,value.right);
    else throw Error("알 수 없는 오디오 작업입니다.");
    postMessage({type:"complete",id,result});
  } catch(error) {
    postMessage({type:"error",id,message:error?.message??"오디오 처리에 실패했어요."});
  }
};
