import FFT from "fft.js";
import { pcm16, RATE, waveFile, waveInfo } from "./wave.js";

const size=2048, hop=size/2;
const taper=Float64Array.from({length:size},(_,i)=>Math.sin(Math.PI*(i+.5)/size));

// 왼쪽/오른쪽 에너지가 실제로 나뉜 스테레오 음원에만 두 트랙을 만든다.
export async function splitGuitar(stem, report = ()=>{}) {
  const {start,frames}=await waveInfo(stem);
  if (frames<RATE) return null;
  const samples=new Int16Array(await stem.slice(start,start+frames*4).arrayBuffer());
  const fft=new FFT(size), left=fft.createComplexArray(), right=fft.createComplexArray();
  const window=new Float64Array(size);
  function spectrum(at,channel,output) {
    for(let i=0;i<size;i++) window[i]=(samples[2*(at+i)+channel]??0)*taper[i]/32768;
    fft.realTransform(output,window);
  }

  const energy=[0,0,0], sustained=[0,0];
  const positions=Math.min(192,Math.ceil(frames/size));
  for(let index=0;index<positions;index++) {
    const start=Math.floor(index*frames/positions);
    spectrum(start,0,left); spectrum(start,1,right);
    const bins=[0,0,0];
    for(let k=4;k<=360;k++) {
      const i=k*2;
      const l=left[i]**2+left[i+1]**2,r=right[i]**2+right[i+1]**2;
      if(l+r<.002) continue;
      const part=l>2.7*r?0:r>2.7*l?1:2;
      bins[part]+=l+r;
    }
    const total=bins[0]+bins[1]+bins[2];
    if(total>.1) for(let side=0;side<2;side++) if(bins[side]>.14*total) sustained[side]++;
    for(let side=0;side<3;side++) energy[side]+=bins[side];
  }
  const total=energy[0]+energy[1]+energy[2];
  if(!total || energy.slice(0,2).some(share=>share<.11*total) || Math.min(...sustained)<Math.max(4,positions*.08)) return null;

  const selected=new Float32Array(samples.length), transformed=fft.createComplexArray();
  for(let at=-hop;at<frames;at+=hop) {
    spectrum(at,0,left); spectrum(at,1,right);
    for(let i=0;i<=size;i+=2) {
      const l=Math.hypot(left[i],left[i+1]), r=Math.hypot(right[i],right[i+1]);
      const value=Math.max(0,Math.min(1,.5+1.7*(l-r)/(l+r+1e-9)));
      const weight=value*value*(3-2*value);
      left[i]*=weight; left[i+1]*=weight; right[i]*=weight; right[i+1]*=weight;
    }
    for(const [channel,output] of [left,right].entries()) {
      fft.completeSpectrum(output);
      fft.inverseTransform(transformed,output);
      const start=Math.max(0,-at), end=Math.min(size,frames-at);
      for(let sample=start;sample<end;sample++) selected[(at+sample)*2+channel]+=transformed[2*sample]*taper[sample];
    }
    if(at% (hop*64)===0) report(Math.max(0,at/frames));
  }
  const chunks=[[],[]];
  for(let at=0;at<samples.length;at+=RATE*2) {
    const length=Math.min(RATE*2,samples.length-at);
    const first=new Int16Array(length),other=new Int16Array(length);
    for(let i=0;i<length;i++) {
      first[i]=pcm16(selected[at+i]);
      other[i]=Math.max(-32768,Math.min(32767,samples[at+i]-first[i]));
    }
    chunks[0].push(first); chunks[1].push(other);
  }
  return chunks.map(parts=>waveFile(parts,frames));
}
