import { waveInfo } from "./wave.js";

const peaks = new WeakMap();

async function readPeaks(blob) {
  const {start,frames} = await waveInfo(blob);
  const count = 2048;
  const values = new Float32Array(count);
  const block = 262144;
  let peak = 1;
  for (let from=0; from<frames; from+=block) {
    const end = Math.min(frames,from+block);
    const raw = await blob.slice(start+from*4,start+end*4).arrayBuffer();
    const samples = new Int16Array(raw);
    const step = Math.max(1,Math.floor(frames / (count*100)));
    for (let i=0; i<end-from; i+=step) {
      const index = Math.floor((from+i)*count/frames);
      const value = Math.max(Math.abs(samples[2*i]),Math.abs(samples[2*i+1]));
      values[index] = Math.max(values[index],value);
      peak = Math.max(peak,value);
    }
  }
  return values.map(value => value / peak);
}

function draw(canvas, samples, color) {
  const box = canvas.getBoundingClientRect();
  if (!box.width || !box.height) return;
  const ratio = window.devicePixelRatio || 1;
  canvas.width = Math.round(box.width*ratio);
  canvas.height = Math.round(box.height*ratio);
  const context = canvas.getContext("2d");
  context.scale(ratio,ratio);
  const center = box.height/2;
  const gradient = context.createLinearGradient(0,0,box.width,0);
  gradient.addColorStop(0,"#ff582d");
  gradient.addColorStop(.34,"#ff9160");
  gradient.addColorStop(.7,"#ffb455");
  gradient.addColorStop(1,"#ff6640");
  context.fillStyle = color || gradient;
  const columns = Math.max(1,Math.floor(box.width / (color ? 2 : 3)));
  const step = box.width/columns;
  for (let i=0; i<columns; i++) {
    const a = Math.floor(i*samples.length/columns);
    const b = Math.ceil((i+1)*samples.length/columns);
    let power = 0;
    for(let j=a;j<b;j++) power+=samples[j]**2;
    const height = Math.max(1.5,Math.sqrt(power/(b-a))*box.height);
    context.fillRect(i*step,center-height/2,Math.max(1,step-1),height);
  }
}

const canvases = new WeakMap();
const resize = new ResizeObserver(entries => {
  for(const {target} of entries) {
    if (!target.isConnected) { resize.unobserve(target); continue; }
    const data = canvases.get(target);
    if(data?.values) draw(target,data.values,data.color);
  }
});

export function showWave(canvas,blob,color) {
  if (!blob) {
    resize.unobserve(canvas);
    canvases.delete(canvas);
    canvas.width=0;
    return;
  }
  if (canvases.get(canvas)?.blob === blob) return;
  const data={blob,color};
  canvases.set(canvas,data);
  if (!peaks.has(blob)) peaks.set(blob,readPeaks(blob));
  peaks.get(blob).then(values=>{
    if (!canvas.isConnected || canvases.get(canvas)!==data) return;
    data.values=values;
    resize.observe(canvas);
    draw(canvas,values,color);
  }).catch(()=>{ peaks.delete(blob); });
}
