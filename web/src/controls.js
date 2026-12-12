import {
  createElement, AudioLines, Guitar, Drum, Piano, MicVocal, Download, FileMusic, FileDown, FolderOpen,
  Headphones, Save, Upload, Play, Pause, SkipBack, ListMusic, Layers, Music2,
  Plus, RefreshCw, Undo2, Redo2, X, Check, ChevronRight, ChevronLeft, ChevronDown, ArrowUpRight,
  Keyboard, SlidersHorizontal, RotateCcw, RotateCw, Maximize2, Minimize2,
} from "lucide";

export function icon(symbol, size = 17) {
  return createElement(symbol, {width:size, height:size, "stroke-width":1.8, "aria-hidden":true});
}

const icons = {
  "open-audio":Upload, "open-score":FileMusic, "open-project":FolderOpen,
  "tools-toggle":SlidersHorizontal, shortcuts:Keyboard, "guide-close":X, "track-toggle":ChevronDown,
  "back-five":RotateCcw, "forward-five":RotateCw,
  "bar-prev":ChevronLeft, "bar-next":ChevronRight, "part-solo":Headphones,
  save:Save, separate:Layers, rewind:SkipBack, "export-tracks":Download,
  undo:Undo2, redo:Redo2, regenerate:RefreshCw, add:Plus, print:FileDown,
  done:X, "score-title":ListMusic, "direct-guitar":Guitar, "direct-bass":AudioLines,
};
export function setupIcons() {
  for(const [id,symbol] of Object.entries(icons)) document.getElementById(id).prepend(icon(symbol));
  document.querySelector(".desktop-link").append(icon(ArrowUpRight,15));
  document.querySelector("summary").append(icon(ChevronRight,16));
}

export function playIcon(playing) {
  const button=document.getElementById("play");
  const action=playing?"일시정지":"재생";
  button.replaceChildren(icon(playing?Pause:Play,21));
  button.setAttribute("aria-label",action);
  button.title=action+" (Space)";
  document.getElementById("play-action").textContent=action;
}

export function practiceIcon(active) {
  const button=document.getElementById("practice");
  button.replaceChildren(icon(active?Minimize2:Maximize2,15), active?"집중 종료":"집중 모드");
  button.setAttribute("aria-pressed",String(active));
  button.title=active?"집중 모드 종료 (Esc)":"악보를 크게 보고 연주하기";
}

export function trackIcon(id) {
  if(id==="bass") return icon(AudioLines,20);
  if(id==="drums") return icon(Drum,20);
  if(id==="keys") return icon(Piano,20);
  if(id==="vocals") return icon(MicVocal,20);
  return icon(Guitar,20);
}

export const downloadIcon=()=>icon(Download,15);
export const soloIcon=()=>icon(Headphones,16);
export const checkIcon=()=>icon(Check,14);
export const scoreIcon=()=>icon(Music2,15);
export const musicIcon=()=>icon(Music2,25);
