import { BlobReader, BlobWriter, TextReader, TextWriter, ZipReader, ZipWriter } from "@zip.js/zip.js";
import { isVideoId, VIDEO_OFFSET_LIMIT } from "./youtube.js";
import { MAX_PDF_BYTES } from "./pdf-score.js";
import { GUITAR_CHANNELS, MAX_SECONDS, MAX_WAVE_SIZE, waveInfo } from "./wave.js";

export const trackIDs = new Set(["bass", "guitar", "guitar-1", "guitar-2", "acoustic-guitar", "electric-guitar",
  "electric-guitar-1", "electric-guitar-2", "electric-guitar-3", "vocals", "drums", "keys"]);
const rhythms = new Set([1,2,3,4,6,8,12,16]);
const LIMIT = 25 * 1024 * 1024;
const fail = () => new Error("FretFlow 프로젝트 파일을 읽을 수 없어요.");
const validAnchors = value => value===undefined || Array.isArray(value)&&value.length<=200&&value.every((anchor,i) =>
  Number.isFinite(anchor?.score)&&anchor.score>=0&&anchor.score<=MAX_SECONDS
  && Number.isFinite(anchor?.video)&&anchor.video>=0&&anchor.video<=7200
  && (!i||anchor.score>value[i-1].score&&anchor.video>value[i-1].video));
const instrumentFor = id => id === "bass" ? "bass" : id.includes("guitar") ? "guitar" : null;

export function newProject(title, duration) {
  return {version:1, title:title.slice(0,180), duration, tracks:[], scores:{}, selectedTracks:[],
    activeTab:null, playhead:0, playOriginal:true, speed:1, mode:"detailed"};
}

function validScore(score, kind, duration) {
  if (!kind || score?.instrument !== kind || !(score.bpm >= 35 && score.bpm <= 300)
    || !Number.isFinite(score.offset) || Math.abs(score.offset) > 3
    || !Number.isFinite(score.duration) || Math.abs(score.duration - duration) >= 1
    || !Number.isInteger(score.beatsPerBar) || score.beatsPerBar < 2 || score.beatsPerBar > 7
    || (score.guitarChannel !== undefined && (kind !== "guitar" || !GUITAR_CHANNELS.has(score.guitarChannel)))
    || (score.tempoMap !== undefined && (!Array.isArray(score.tempoMap) || score.tempoMap.length>1000
      || !score.tempoMap.every((item,i) => Number.isInteger(item?.tick)&&item.tick>=0&&item.tick<=16000
        && Number.isFinite(item.bpm)&&item.bpm>=35&&item.bpm<=300&&(!i||item.tick>score.tempoMap[i-1].tick))))
    || (score.tuning !== undefined && (!Array.isArray(score.tuning)||score.tuning.length!==(kind==="bass"?4:6)
      || !score.tuning.every(value=>Number.isInteger(value)&&value>=0&&value<=108)))
    || (score.trackName !== undefined && (typeof score.trackName!=="string"||score.trackName.length>80))
    || (score.meter !== undefined && (!Number.isInteger(score.meter?.beats)||score.meter.beats<1||
      ![2,4,8,16].includes(score.meter.unit)||score.meter.beats*4/score.meter.unit!==score.beatsPerBar))
    || typeof score.tempoDetected !== "boolean" || !Array.isArray(score.notes) || score.notes.length > 48000) return false;
  const ids = new Set();
  for (const note of score.notes) {
    if (!note || typeof note.id !== "string" || !/^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(note.id)
      || ids.has(note.id) || !Number.isInteger(note.tick) || note.tick < 0 || note.tick > 16000
      || !rhythms.has(note.length) || !Array.isArray(note.frets) || note.frets.length !== (kind === "bass" ? 4 : 6)
      || !note.frets.some(fret => fret !== null)
      || note.frets.some(fret => fret !== null && (!Number.isInteger(fret) || fret < 0 || fret > 24))
      || (note.palmMute !== undefined && typeof note.palmMute!=="boolean")
      || (note.deadStrings !== undefined && (!Array.isArray(note.deadStrings)||note.deadStrings.length>6||
        !note.deadStrings.every(string=>Number.isInteger(string)&&string>=0&&string<note.frets.length)))
      || typeof note.slide !== "boolean" || (note.chord != null && (typeof note.chord !== "string" || note.chord.length > 12))) return false;
    ids.add(note.id);
  }
  return true;
}

function validatedManifest(data) {
  if (data?.version !== 1 || typeof data.title !== "string" || !(data.duration > 0 && data.duration <= MAX_SECONDS)
    || !Array.isArray(data.tracks) || data.tracks.length > trackIDs.size
    || data.tracks.some(id => !trackIDs.has(id)) || new Set(data.tracks).size !== data.tracks.length
    || !data.scores || typeof data.scores !== "object" || Array.isArray(data.scores)
    || !Object.entries(data.scores).every(([id, score]) =>
      data.tracks.includes(id) && validScore(score, instrumentFor(id), data.duration))
    || !Array.isArray(data.selectedTracks) || data.selectedTracks.some(id => !data.tracks.includes(id))
    || !Number.isFinite(data.playhead) || ![1, 0.75, 0.5].includes(data.speed)
    || (data.scoreOnly !== undefined && typeof data.scoreOnly !== "boolean")
    || (data.scoreOnly===true && (data.selectedTracks.length || !data.tracks.every(id=>Object.hasOwn(data.scores,id))))
    || (data.pdfPages!==undefined && (data.scoreOnly!==true || data.tracks.length
      || !Number.isInteger(data.pdfPages)||data.pdfPages<1||data.pdfPages>100
      || !Number.isInteger(data.pdfPage)||data.pdfPage<1||data.pdfPage>data.pdfPages))
    || typeof data.playOriginal !== "boolean"
    || (data.youtube != null && (!isVideoId(data.youtube.id)
      || !Number.isFinite(data.youtube.offset) || Math.abs(data.youtube.offset) > VIDEO_OFFSET_LIMIT
      || typeof data.youtube.selected !== "boolean" || !validAnchors(data.youtube.anchors)))) throw fail();
  return {...data, title:data.title.slice(0,180), selectedTracks:[...new Set(data.selectedTracks)],
    activeTab:Object.hasOwn(data.scores, data.activeTab) ? data.activeTab : null,
    playhead:Math.max(0,Math.min(data.duration,data.playhead))};
}

export async function openProject(file, report = () => {}) {
  if (file.size > (trackIDs.size + 1) * MAX_WAVE_SIZE + LIMIT) throw fail();
  const reader = new ZipReader(new BlobReader(file), {useWebWorkers:false});
  try {
    const entries = new Map();
    for await (const entry of reader.getEntriesGenerator()) {
      if (entry.directory || entries.has(entry.filename) || entries.size >= trackIDs.size + 2) throw fail();
      entries.set(entry.filename, entry);
    }
    const meta = entries.get("manifest.json");
    if (!meta || meta.uncompressedSize > LIMIT) throw fail();
    const project = validatedManifest(JSON.parse(await meta.getData(new TextWriter(), {checkSignature:true})));
    const wanted = project.scoreOnly ? (project.pdfPages?["score.pdf"]:[]) : ["source", ...project.tracks];
    if (entries.size !== wanted.length + 1) throw fail();
    const files = new Map();
    for (const [index, id] of wanted.entries()) {
      if (id==="score.pdf") {
        const pdf=entries.get(id);
        if (!pdf||pdf.uncompressedSize>MAX_PDF_BYTES) throw fail();
        files.set(id,await pdf.getData(new BlobWriter("application/pdf"),{checkSignature:true}));
        continue;
      }
      const entry = entries.get(id + ".wav");
      if (!entry || entry.uncompressedSize > MAX_WAVE_SIZE || entry.uncompressedSize <= 44) throw fail();
      const blob = await entry.getData(new BlobWriter("audio/wav"), {checkSignature:true});
      const info = await waveInfo(blob);
      if (Math.abs(info.duration - project.duration) >= 1) throw fail();
      files.set(id, blob);
      report((index + 1) / wanted.length);
    }
    return {project, files};
  } finally {
    await reader.close();
  }
}

export async function saveProject(project, files, report = () => {}) {
  const data = JSON.stringify(validatedManifest(project));
  if (new Blob([data]).size > LIMIT) throw fail();
  const writer = new ZipWriter(new BlobWriter("application/zip"), {level:0, useWebWorkers:false});
  await writer.add("manifest.json", new TextReader(data));
  const ids = project.scoreOnly ? [] : ["source", ...project.tracks];
  for (const [index, id] of ids.entries()) {
    const audio = files.get(id);
    if (!audio || audio.size > MAX_WAVE_SIZE) throw fail();
    await writer.add(id + ".wav", new BlobReader(audio));
    report((index + 1) / ids.length);
  }
  if (project.pdfPages) {
    const pdf=files.get("score.pdf");
    if (!pdf||pdf.size>MAX_PDF_BYTES) throw fail();
    await writer.add("score.pdf",new BlobReader(pdf));
  }
  return writer.close();
}

export async function saveTracks(tracks) {
  const writer = new ZipWriter(new BlobWriter("application/zip"), {level:0, useWebWorkers:false});
  for (const [id, audio] of tracks) {
    await writer.add(id + ".wav", new BlobReader(audio));
  }
  return writer.close();
}
