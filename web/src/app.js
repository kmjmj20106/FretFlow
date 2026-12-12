import { bindPlaybackKeys } from "./playback-keys.js";
import { groupMeasures, lengths, rescaleNotes } from "./notation.js";
import { createDemo } from "./demo.js";
import { showWave } from "./waveform.js";
import { setupIcons, playIcon, practiceIcon, trackIcon, downloadIcon, soloIcon, checkIcon, scoreIcon, musicIcon } from "./controls.js";
import { newProject, openProject, saveProject, saveTracks } from "./project.js";
import { MAX_SECONDS, RATE } from "./wave.js";
import { openPDF, paintPDF } from "./pdf-score.js";
import { addAnchor, alignTime, scoreMeasures, scoreSeconds, scoreTick } from "./score-time.js";
import { mountVideo, parseVideoURL, VIDEO_OFFSET_LIMIT, watchURL } from "./youtube.js";

if (crossOriginIsolated && !("credentialless" in HTMLIFrameElement.prototype) && location.pathname !== "/watch") {
    location.replace("/watch" + location.search + location.hash);
}
const $ = id => document.getElementById(id);
const labels = {bass:"베이스",guitar:"기타","guitar-1":"기타 왼쪽","guitar-2":"기타 오른쪽", "electric-guitar":"일렉기타", "acoustic-guitar":"통기타", keys:"피아노", vocals:"보컬", drums:"드럼"};
const fretted = id => id === "bass" || id.includes("guitar");
const name = id => labels[id] || id.replace("electric-guitar-", "일렉기타 ");
const rhythms = ["16분","8분","점8분","4분","점4분","2분","점2분","온음"];
const names = {bass:["E","A","D","G"],guitar:["E","A","D","G","B","e"]};
const tuning = {bass:[28,33,38,43],guitar:[40,45,50,55,59,64]};
let project = null, busy = false, selected = null;
let demoProject;
let visibleCursor;
let solo = null;
let timelineDuration = -1;
let files = new Map(), urls = new Map(), worker, job, nextJob = 0, operation;
let players = [], playhead = 0, moving = false, clockFrame = 0, lastSystem = -1;
let selectedString = 0;
let practicing = false, totalBars = 0;
let video = null, screenMeasures = 4, printing = false;
let pdfDocument = null, pdfRender = 0;
const undoHistory = new WeakMap();
const scoreFile = /\.(?:xml|musicxml|mxl|gp[34578x]?|pdf)$/i;

function link(id) { return urls.get(id); }
function status(text) {
    $("status").textContent = text;
    $("status-line").hidden = !text;
}
function projectScore() { return project?.scores[project.activeTab]; }
function fileName(title, suffix) { return title.replace(/[\\/:*?"<>|]/g, "_").slice(0, 120) + suffix; }
function download(url, filename) {
    const anchor = document.createElement("a");
    anchor.href = url; anchor.download = filename; anchor.click();
}

function downloadBlob(blob, filename) {
    const url=URL.createObjectURL(blob);
    download(url,filename);
    setTimeout(()=>URL.revokeObjectURL(url),30000);
}

function progress(message, fraction) {
    status(message);
    $("progress").hidden = false;
    if (Number.isFinite(fraction)) $("progress").value = fraction;
    else $("progress").removeAttribute("value");
}

function audioTask(kind, value, transfer = []) {
    if (!worker) {
        worker = new Worker(new URL("./audio-worker.js",import.meta.url), {type:"module"});
        worker.onmessage = ({data}) => {
            if (data.type==="progress" && job) return progress(data.message,data.fraction);
            if (!job || data.id!==job.id) return;
            const current=job;
            job=null;
            if (data.type==="complete") current.resolve(data.result);
            else current.reject(new Error(data.message));
        };
        worker.onerror = () => {
            const current=job;
            worker?.terminate();
            worker=null;
            job=null;
            current?.reject(new Error("오디오 엔진이 중단됐어요. 데스크톱 브라우저에서 다시 시도해 주세요."));
        };
    }
    return new Promise((resolve,reject)=>{
        job={id:++nextJob,resolve,reject};
        buttons();
        worker.postMessage({kind,id:job.id,value}, transfer);
    });
}

async function decode(file) {
    if(file.size>192*1024*1024)throw Error("192 MB 이하의 오디오 파일을 선택하세요.");
    const ctx=new AudioContext({sampleRate:RATE});
    try {
        const audio=await ctx.decodeAudioData(await file.arrayBuffer());
        if(!audio.length||audio.length>RATE*MAX_SECONDS)throw Error("8분 이하의 음원만 열 수 있어요.");
        const left=audio.getChannelData(0).slice();
        const right=audio.getChannelData(audio.numberOfChannels>1?1:0).slice();
        return {left,right};
    } catch(error) {
        if (error.name==="EncodingError") throw Error("이 브라우저에서 읽을 수 있는 WAV, MP3, M4A 또는 FLAC을 선택하세요.");
        throw error;
    } finally { await ctx.close(); }
}

function swapProject(manifest, audioFiles, document = null) {
    if (pdfDocument && pdfDocument!==document) pdfDocument.destroy().catch(()=>{});
    pdfDocument = document;
    for(const url of urls.values())URL.revokeObjectURL(url);
    files=audioFiles;
    urls=new Map([...files].map(([id,file])=>[id,URL.createObjectURL(file)]));
    if(manifest!==demoProject) demoProject=null;
    if (practicing) practiceMode(false);
    project=manifest;
    $("tools-toggle").setAttribute("aria-expanded","false");
    expandTracks(Boolean(manifest.tracks.length && !manifest.activeTab));
    solo=null;
    $("sheet").scrollTop=0;
    playhead=project.playhead;
    selected=null;
    render();
    if (projectScore()) sync(true);
}

async function request(op, data) {
    if(busy)return;
    if(op!=="save"&&op!=="export")pause();
    busy=true;
    operation=op;
    buttons();
    progress("작업 준비 중",null);
    try {
        if(op==="audio") {
            const {left,right}=await decode(data);
            const duration=left.length/RATE;
            const wav=await audioTask("wave",{left,right},[left.buffer,right.buffer]);
            if (video) video.anchors=[];
            swapProject(newProject(data.name.replace(/\.[^.]+$/,""),duration),new Map([["source",wav]]));
            if (video?.player) video.player.seekTo(Math.max(0, video.offset), true);
        } else if(op==="score") {
            if (/\.pdf$/i.test(data.name)) {
                const pdf=await openPDF(data);
                const title=data.name.replace(/\.pdf$/i,"");
                swapProject({...newProject(title,MAX_SECONDS), scoreOnly:true,pdfPages:pdf.numPages,pdfPage:1},
                    new Map([["score.pdf",data]]),pdf);
            } else {
                const notation=await (await import("./score-import.js")).importNotation(data);
                swapProject({...newProject(notation.title,notation.duration),...notation,scoreOnly:true,
                    activeTab:notation.tracks[0]},new Map());
            }
            if (video) { video.selected=true; video.anchors=[]; }
            updateTransport();
        } else if(op==="project") {
            const restored=await openProject(data,n=>progress("프로젝트 읽는 중",n));
            const pdf=restored.project.pdfPages ? await openPDF(restored.files.get("score.pdf")) : null;
            if (pdf && pdf.numPages!==restored.project.pdfPages) {
                await pdf.destroy();
                throw Error("PDF 악보의 페이지 수가 달라요.");
            }
            closeVideo();
            swapProject(restored.project,restored.files,pdf);
            if (project.youtube) openVideo(project.youtube);
        } else if(op==="separate") {
            const source=files.get("source");
            const {left,right}=await decode(source);
            const output=await audioTask("separate",{left,right},[left.buffer,right.buffer]);
            const tracks=Object.keys(output);
            const selectedTracks=output["guitar-1"]&&output["guitar-2"]?tracks.filter(id=>id!=="guitar"):tracks;
            swapProject({...project,tracks,selectedTracks,scores:{},activeTab:null,playhead:0,
                playOriginal:false},new Map([["source",source],...Object.entries(output)]));
        } else if(op==="transcribe") {
            const id=data.id;
            const source=files.get("source");
            const score=await audioTask("transcribe",{wave:data.direct?source:files.get(id),original:source,
                instrument:id==="bass"?"bass":"guitar",settings:data.settings});
            if (!score.notes.length) throw Error("연주음을 찾지 못했어요. 악기와 트랙을 확인해 주세요.");
            if (data.direct) {
                project.tracks=[id];
                project.selectedTracks=[id];
                project.playOriginal=false;
                files.set(id,source);
                urls.set(id,link("source"));
            }
            const old=project.scores[id];
            if (old) {
                score.beatsPerBar=old.beatsPerBar;
                recordEdit(old);
                if (old.trackName) score.trackName=old.trackName;
                undoHistory.set(score,undoHistory.get(old));
            }
            project.scores[id]=score;
            project.activeTab=id;
            expandTracks(false);
            selected=null;
            render();
            sync(true);
        } else if(op==="save") {
            const youtube = video ? {id:video.id, offset:video.offset, selected:video.selected, anchors:video.anchors} : null;
            const blob=await saveProject({...project,playhead,youtube},files,n=>progress("프로젝트 저장 중",n));
            downloadBlob(blob,fileName(project.title,".fretflow"));
        } else if(op==="export") {
            const ids=project.selectedTracks;
            if(ids.length===1) download(link(ids[0]),fileName(project.title,"-"+ids[0]+".wav"));
            else if(ids.length>1) {
                const blob=await saveTracks(ids.map(id=>[id,files.get(id)]));
                downloadBlob(blob,fileName(project.title,"-tracks.zip"));
            }
        }
        status("");
    } catch(error) {
        status(error?.message??"작업을 완료하지 못했어요.");
    } finally {
        busy=false;
        operation=null;
        $("progress").hidden=true;
        buttons();
    }
}
function buttons() {
    document.querySelectorAll(".toolbar button,.toolbar input,.toolbar select").forEach(control => control.disabled = busy);
    $("save").disabled = busy || !project;
    $("export-tracks").disabled = busy || !project?.selectedTracks.length;
    $("regenerate").disabled = busy;
    $("measure-limit").disabled = busy;
    $("tempo").disabled = busy||Boolean(project?.scoreOnly);
    $("export-tracks").hidden = !project?.tracks.length || Boolean(project.scoreOnly);
    $("separate").hidden = !files.has("source") || project===demoProject;
    $("direct-tab").hidden = !files.has("source") || project.tracks.length>0;
    $("score-controls").inert = busy;
    $("sheet").inert = busy && (operation==="transcribe" || operation==="separate");
    $("direct-tab").inert = busy;
    $("tracks").inert = busy;
    $("cancel").hidden = !(job && (operation==="separate" || operation==="transcribe"));
    $("tracks").querySelectorAll("button").forEach(button=>button.disabled=busy);
    $("separate").disabled = busy || !files.has("source");
    $("youtube-url").disabled = busy;
    $("youtube-form").querySelector("button").disabled = busy;
    $("remove-video").disabled = busy;
    const kind = sourceKind();
    $("play").disabled = busy || (kind === "youtube" ? !video?.player
        : !files.has("source") || (kind === "tracks" && !project.selectedTracks.length));
    $("seek").disabled = busy || !duration();
    $("speed").disabled = busy || !duration();
    for (const id of ["rewind","back-five","forward-five"]) $(id).disabled=busy || !duration();
    $("tools-toggle").disabled=busy;
    $("part-controls").inert=busy;
    $("bar-nav").inert=busy;
    $("practice").disabled=busy;
    $("source").disabled = busy || !files.has("source") || (!project.tracks.length && !video);
    $("set-anchor").disabled = busy || !video?.player;
}
function render() {
    const parts=project?.tracks.filter(id=>project.scores[id]) ?? [];
    $("part-select").replaceChildren(...parts.map(id=>new Option(trackName(id),id)));
    $("part-select").disabled=parts.length<2;
    updateTransport();
    const demo=Boolean(project && project===demoProject);
    $("demo-tag").hidden=!demo;
    $("cover").classList.toggle("album",demo);
    $("cover").replaceChildren(...(demo?[]:[musicIcon()]));
    showWave($("waveform"),files.get("source"));
    $("project-title").textContent = project?.title || "음원 분리와 타브";
    $("project-info").textContent = project?.pdfPages ? "PDF 악보 · "+project.pdfPages+"쪽"
        : project?.scoreOnly ? "가져온 타브 · "+project.tracks.length+"파트"
        : demo ? "기타 · 베이스 · 드럼" : project ? format(project.duration) + " · " + (project.tracks.length
            ? "분리 트랙 " + project.tracks.length + "개" : "원본 음원") : "최대 8분 · 음원은 이 기기에서 처리";
    const tracks = $("tracks");
    tracks.replaceChildren();
    const trackCount = project?.tracks.length ?? 0;
    $("tracks-empty").hidden = trackCount > 0;
    $("tracks-empty").textContent = project?.pdfPages?"영상과 동기화할 PDF 악보가 열렸어요.":"음원 분리를 시작하면 악기별 트랙이 여기에 표시돼요.";
    $("track-count").hidden = trackCount === 0;
    $("track-count").textContent = String(trackCount);
    for (const id of project?.tracks ?? []) tracks.append(trackRow(id));
    renderScore();
}

function trackSelection(id, checked) {
    const wasPlaying=moving;
    pause();
    solo=null;
    if (video) video.selected=false;
    project.playOriginal=false;
    const base=id.replace(/-\d+$/,"");
    project.selectedTracks=project.selectedTracks.filter(value=>{
        if (value===id) return false;
        if (!checked || !base.includes("guitar")) return true;
        return id===base ? !value.startsWith(id+"-") : value!==base;
    });
    if (checked) project.selectedTracks.push(id);
    refreshTracks(wasPlaying);
}

function refreshTracks(resume) {
    for(const input of $("tracks").querySelectorAll("[data-track-checkbox]")) {
        input.checked=project.selectedTracks.includes(input.dataset.trackCheckbox);
    }

    updateTransport();
    buttons();
    if(resume && !$("play").disabled) play();
}

function soloTrack(id) {
    const resume=moving;
    pause();
    if (solo?.id===id && sourceKind()==="tracks") {
        project.selectedTracks=solo.previous;
        project.playOriginal=solo.original;
        if(video) video.selected=solo.youtube;
        solo=null;
        if(sourceKind()==="youtube") seek(playhead);
    } else {
        solo={id,previous:solo?.previous??project.selectedTracks,
            original:solo?.original??project.playOriginal,youtube:solo?.youtube??Boolean(video?.selected)};
        if(video) video.selected=false;
        project.playOriginal=false;
        project.selectedTracks=[id];
    }
    refreshTracks(resume);
}

function trackName(id) {
    return project.scores[id]?.trackName ||
        (project.tracks.includes(id+"-1") ? name(id)+" 전체" : name(id));
}

function expandTracks(open) {
    $("track-toggle").setAttribute("aria-expanded",String(open));
}

function showPart(id) {
    if (!project?.scores[id]) return;
    const followSolo=solo?.id===project.activeTab && sourceKind()==="tracks" && id!==project.activeTab;
    project.activeTab=id;
    selected=null;
    expandTracks(false);
    if (followSolo) soloTrack(id);
    renderScore();
    sync(true);
}

function refreshSolo() {
    const active=sourceKind()==="tracks"?solo?.id:null;
    for (const button of $("tracks").querySelectorAll("[data-solo]")) {
        const pressed=active===button.dataset.solo;
        button.setAttribute("aria-pressed",String(pressed));
        button.title=pressed?"이전 재생 선택으로 복귀":button.getAttribute("aria-label");
    }
    const pressed=Boolean(active && project?.activeTab===active);
    $("part-solo").setAttribute("aria-pressed",String(pressed));
    $("part-solo").title=pressed?"이전 재생 선택으로 복귀":"현재 악보 트랙만 듣기";
}

function trackRow(id) {
    const row=document.createElement("div");
    row.className="track";
    const colors={bass:"#41ceba",drums:"#f6c05d",keys:"#90df82",vocals:"#fa809a"};
    const color=colors[id]??(id.endsWith("-2")||id==="acoustic-guitar"?"#6eb4ff":"#ff8050");
    row.style.setProperty("--track",color);
    const labelName=trackName(id);
    const glyph=document.createElement("span");
    glyph.className="instrument";
    glyph.append(trackIcon(id));
    row.append(glyph);
    const label=document.createElement(project.scoreOnly?"strong":"label");
    label.className="track-name";
    if(!project.scoreOnly) {
        const input=document.createElement("input");
        input.type="checkbox";
        input.dataset.trackCheckbox=id;
        input.checked=project.selectedTracks.includes(id);
        input.onchange=()=>trackSelection(id,input.checked);
        label.append(input,checkIcon());
    }
    label.append(labelName);
    row.append(label);
    if(files.has(id)) {
        const listen=document.createElement("button");
        listen.className="icon-only solo";
        listen.dataset.solo=id;
        listen.title=labelName+"만 듣기";
        listen.setAttribute("aria-label",listen.title);
        listen.setAttribute("aria-pressed",String(solo?.id===id));
        listen.append(soloIcon());
        listen.onclick=()=>soloTrack(id);
        const wav=document.createElement("a");
        wav.href=link(id);
        wav.title=labelName+" WAV 저장";
        wav.setAttribute("aria-label",wav.title);
        wav.download=fileName(project.title,"-"+id+".wav");
        wav.append(downloadIcon());
        const mini=document.createElement("canvas");
        mini.setAttribute("aria-hidden","true");
        row.append(listen,wav,mini);
        showWave(mini,files.get(id),color);
    }
    if (fretted(id)) {
        const tab=document.createElement("button");
        tab.className="open-tab";
        tab.append(scoreIcon(),project.scores[id]?"타브 열기":"타브 만들기");
        tab.dataset.track=id;
        tab.onclick=()=>{
            if (!project.scores[id]) request("transcribe",{id});
            else showPart(id);
        };
        row.append(tab);
    }
    return row;
}

function sourceKind() {
    if (video && (!files.has("source") || video.selected)) return "youtube";
    return files.has("source") && !project.playOriginal ? "tracks" : "original";
}

function duration() {
    const videoDuration=video?.player?.getDuration();
    return project?.pdfPages ? videoDuration||0 : project?.duration ?? videoDuration ?? 0;
}
function videoTime(time,inverse=false) {
    return alignTime(project?.pdfPages?[]:video.anchors,time,inverse,video.offset);
}

function updateTransport() {
    refreshSolo();
    const source = $("source");
    source.options[0].disabled = !files.has("source");
    source.options[1].disabled = !files.has("source") || !project?.tracks.length;
    source.options[2].hidden = !video;
    source.options[2].disabled = !video;
    source.options[1].textContent=solo && sourceKind()==="tracks" ? trackName(solo.id)+"만" : "선택 트랙";
    source.value = sourceKind();
    $("video-sync").hidden = !project || !video || Boolean(project.pdfPages);
    updateAnchorControls();
    $("speed").value = String(sourceKind() === "youtube" ? video?.speed ?? 1 : project?.speed ?? 1);
    $("seek").max = duration() || 1;
    const seconds=duration();
    if(timelineDuration!==seconds) {
        timelineDuration=seconds;
        const ruler=$("time-ruler");
        ruler.replaceChildren();
        if(seconds>0) {
            for(let i=0;i<=6;i++) {
                const label=document.createElement("span");
                label.textContent=format(seconds*i/6);
                ruler.append(label);
            }
        }
    }
    sync();
}
function format(t) { const n = Math.floor(t); return Math.floor(n/60) + ":" + String(n%60).padStart(2,"0"); }
function tick() { const score = projectScore(); return score ? scoreTick(score,playhead) : 0; }

function setPlaying(value) {
    moving = value;
    playIcon(value);
}

function pause(stopVideo = true) {
    setPlaying(false);
    cancelAnimationFrame(clockFrame);
    players.forEach(audio => { audio.pause(); audio.removeAttribute("src"); audio.load(); });
    players = [];
    if (stopVideo && [1,3].includes(video?.player?.getPlayerState())) video.player.pauseVideo();
}
async function play() {
    if (moving) return;
    if (sourceKind() === "youtube") {
        if (!video?.player) return;
        $("video-details").open = true;
        const host = $("youtube-player");
        const bounds = host.getBoundingClientRect();
        const visibleHeight = Math.min(innerHeight, bounds.bottom) - Math.max(0, bounds.top);
        if (visibleHeight <= bounds.height / 2) host.scrollIntoView({block:"center"});
        if (playhead >= duration() - .02) seek(0);
        video.player.playVideo();
        return;
    }
    if (!files.has("source")) return;
    const ids = project.playOriginal ? ["source"] : project.selectedTracks;
    if (!ids.length) return;
    if (playhead > project.duration - .02) playhead = 0;
    setPlaying(true);
    const group = ids.map(id => new Audio(link(id)));
    players = group;
    try {
        await Promise.all(group.map(audio => new Promise((resolve,reject) => {
            if(audio.readyState>=1)return resolve();
            audio.addEventListener("loadedmetadata",resolve,{once:true});
            audio.addEventListener("error",reject,{once:true});
        })));
        if (players !== group) return;
        for (const audio of group) {
            audio.currentTime = playhead;
            audio.volume = 1 / Math.sqrt(group.length);
            audio.playbackRate = project.speed;
        }
        await Promise.all(group.map(audio => audio.play()));
        const advance = () => {
            if (players !== group) return;
            if (group[0].ended) { pause(); playhead = project.duration; sync(); return; }
            playhead = group[0].currentTime;
            for (const other of group.slice(1)) if (Math.abs(other.currentTime-playhead)>.060) other.currentTime=playhead;
            sync();
            clockFrame = requestAnimationFrame(advance);
        };
        advance();
    } catch {
        if (players === group) { pause(); status("오디오를 재생할 수 없어요."); }
    }
}
function seek(t) {
    playhead = Math.max(0, Math.min(duration(), t));
    if (sourceKind() === "youtube" && video?.player) video.player.seekTo(Math.max(0, videoTime(playhead)), true);
    for (const audio of players) if (audio.readyState) audio.currentTime = playhead;
    sync(true);
}

function videoStatus(message) {
    $("youtube-status").textContent = message;
    $("youtube-status").hidden = !message;
}

function closeVideo() {
    if (!video) return;
    if (sourceKind() === "youtube") pause();
    const current = video;
    video = null;
    current.controller.abort();
    if (!project) playhead = 0;
    $("youtube-player").replaceChildren();
    $("youtube-panel").hidden = true;
    $("youtube-url").value = "";
    videoStatus("");
    updateTransport();
    buttons();
}

function openVideo({id, start = 0, offset = 0, selected = true, anchors = []}) {
    closeVideo();
    const entry = {id, offset, selected, anchors, speed:1, controller:new AbortController()};
    video = entry;
    $("video-details").open = true;
    $("youtube-panel").hidden = false;
    $("youtube-url").value = watchURL(id);
    $("youtube-link").href = watchURL(id);
    $("video-offset").value = offset;
    videoStatus("YouTube 플레이어 불러오는 중");
    updateTransport();
    buttons();

    function error(message) {
        if (video !== entry) return;
        if (sourceKind() === "youtube") pause();
        entry.player = null;
        videoStatus(message);
        updateTransport();
        buttons();
    }
    mountVideo($("youtube-player"), id, {
        ready(player) {
            if (video !== entry) return;
            entry.player = player;
            videoStatus("");
            if (start) playhead = Math.max(0, videoTime(start,true));
            if (playhead || offset || anchors.length&&!project?.pdfPages) {
                const position = Math.max(0, videoTime(playhead));
                player.cueVideoById({videoId:id, startSeconds:position});
            }
            updateTransport();
            buttons();
        },
        state(state) {
            if (video !== entry || !entry.player) return;
            if (state === 1) {
                videoStatus("");
                pause(false);
                entry.selected = true;
                setPlaying(true);
                updateTransport();
                buttons();
                const advance = () => {
                    if (!moving || video !== entry || sourceKind() !== "youtube") return;
                    const time = videoTime(entry.player.getCurrentTime(),true);
                    if (project && !project.pdfPages && time >= project.duration) {
                        playhead = project.duration;
                        pause();
                        sync();
                        return;
                    }
                    playhead = Math.max(0, Math.min(duration(), time));
                    sync();
                    clockFrame = requestAnimationFrame(advance);
                };
                advance();
            } else if (sourceKind() === "youtube") {
                if (state === 0 || state === 2 || state === 5) {
                    pause(false);
                    playhead = Math.max(0, Math.min(duration(), videoTime(entry.player.getCurrentTime(),true)));
                }
                updateTransport();
                buttons();
            }
        },
        blocked() {
            if (video === entry) videoStatus("영상 안의 재생 버튼을 눌러 주세요.");
        },
        error,
    }, entry.controller.signal).catch(() => error("YouTube 플레이어에 연결하지 못했어요."));
}

function updateAnchorControls() {
    const score=projectScore(), pdf=project?.pdfPages;
    $("anchor-controls").hidden=!video||!(score||pdf);
    $("sync-position-label").textContent=pdf?"PDF 쪽":"마디";
    const input=$("sync-position");
    input.max=pdf||(score?scoreMeasures(score):1);
    if (pdf) input.value=project.pdfPage;
    const count=video?.anchors.length??0;
    $("clear-anchors").hidden=!count;
    $("anchor-count").value=count?count+"개 싱크점":"";
}

async function renderPDF() {
    const render=++pdfRender;
    const page=project.pdfPage;
    $("pdf-position").value=page+" / "+project.pdfPages;
    $("pdf-previous").disabled=page<=1;
    $("pdf-next").disabled=page>=project.pdfPages;
    try {
        const canvas=await paintPDF(pdfDocument,page);
        if (render===pdfRender && project?.pdfPages) $("sheet").replaceChildren(canvas);
    } catch {
        if (render===pdfRender && project?.pdfPages) status("PDF 페이지를 표시할 수 없어요.");
    }
}

function setPDFPage(page) {
    if (!project?.pdfPages) return;
    const next=Math.max(1,Math.min(project.pdfPages,page));
    if (next!==project.pdfPage) {
        project.pdfPage=next;
        $("sheet").scrollTop=0;
        updateAnchorControls();
        renderPDF();
    }
}

function svg(tag, attrs={}, content="") {
    const el = document.createElementNS("http://www.w3.org/2000/svg",tag);
    for (const [key,value] of Object.entries(attrs)) el.setAttribute(key,value);
    if (content) el.textContent = content;
    return el;
}
const measureEnd = 207;
const measureStart = leading => leading ? 32 : 7;
const measuresPerSystem = score => Math.min(printing ? 4 : Math.min(screenMeasures,Number($("measure-limit").value)), score.beatsPerBar > 4 ? 3 : 4);

function staffIndex(score, string, fret) {
    const instrument=score.instrument;
    const midi = (score.tuning??tuning[instrument])[string] + fret + 12;
    const diatonic = [0,0,1,1,2,3,3,4,4,5,5,6];
    const bottomLine = instrument === "bass" ? 18 : 30;
    return (Math.floor(midi/12)-1)*7 + diatonic[midi%12] - bottomLine;
}

function measure(score, bar, notes, first, top) {
    const view = svg("svg",{viewBox:`0 ${top} 214 ${138-top}`,"data-bar":bar});
    const start = measureStart(first), ticks = score.beatsPerBar*4;
    const step = (measureEnd-start)/ticks, pos = t=>start+(t+.5)*step;
    const line = (x1,y1,x2,y2,color="var(--staff)",stroke=".65") =>
        view.append(svg("line",{x1,y1,x2,y2,stroke:color,"stroke-width":stroke}));
    const text = (x,y,content,size=10) => {
        const musical=content.codePointAt(0)>=0x1d100;
        const font=musical?"Noto Music, serif":"Georgia, Noto Music, serif";
        view.append(svg("text",{x,y,"font-size":size,"text-anchor":"middle","font-family":font},content));
    };
    const strings = names[score.instrument], bottom = 93+(strings.length-1)*7;
    const cursor = svg("rect",{class:"cursor",x:start,y:top+5,width:2,height:bottom-top+3,visibility:"hidden"});
    view.append(cursor);
    for(let i=0;i<5;i++) line(0,27+i*6,214,27+i*6);
    for(let i=0;i<strings.length;i++) line(0,93+i*7,214,93+i*7);
    line(213,27,213,51); line(213,93,213,bottom);
    if(first) {
        line(0,27,0,bottom);
        text(8,top+13,String(bar+1),9);
        text(11,49,score.instrument==="bass"?"𝄢":"𝄞",24);
        if(bar===0) { text(23,37,String(score.meter?.beats??score.beatsPerBar),12); text(23,48,String(score.meter?.unit??4),12); }
        view.append(svg("rect",{x:4,y:88,width:10,height:24,fill:"var(--paper)"}));
        ["T","A","B"].forEach((letter,index)=>text(9,95+index*7,letter,8));
    }
    const stems=[];
    const alterations=new Map();
    let previous = [], previousMuted=false, previousChord=null;
    for(const note of notes) {
        const local=note.tick%ticks, x=pos(local);
        const target = svg("g",{role:"button",tabindex:"0","aria-label":"마디 "+(bar+1)+" 음표",
                                class:note.id===selected?"selected":""});
        target.append(svg("rect",{class:"hit",x:x-step*.45,y:top,width:step*.9,height:bottom-top+10,fill:"transparent"}));
        const pick = (event) => {
            if (practicing) {
                seek(scoreSeconds(score,note.tick));
                return;
            }
            selected = note.id;
            selectedString = Math.max(0,note.frets.findIndex(f=>f!==null));
            if (event.type==="click") {
                const box=view.getBoundingClientRect(), y=top+(event.clientY-box.top)*(138-top)/box.height;
                if (y>=89 && y<=bottom+4) selectedString=Math.max(0,Math.min(strings.length-1,strings.length-1-Math.round((y-93)/7)));
            }
            view.closest(".sheet").querySelector(".selected")?.classList.remove("selected");
            target.classList.add("selected");
            updateEditor();
            seek(scoreSeconds(score,note.tick));
            // 좁은 화면에서 도구가 펼쳐져도 선택한 프렛을 화면 안에 둔다.
            const editorTop=$("note-controls").getBoundingClientRect().top;
            const toolbar=document.querySelector(".transport").offsetHeight;
            const noteBottom=target.getBoundingClientRect().bottom;
            if (noteBottom>innerHeight || editorTop<toolbar) {
                window.scrollBy(0, Math.min(editorTop-toolbar-10,Math.max(0,noteBottom-innerHeight+14)));
                const row=target.getBoundingClientRect();
                const margin=row.top-$("sheet").getBoundingClientRect().top;
                if (row.bottom>innerHeight && margin>0) $("sheet").scrollTop+=Math.min(margin,row.bottom-innerHeight+14);
            }
        };
        target.addEventListener("click",pick);
        target.addEventListener("keydown",ev=>{if(!ev.defaultPrevented && (ev.key==="Enter"||ev.key===" ")){ev.preventDefault();if(!ev.repeat)pick(ev);}});
        if (note.chord && note.chord!==previousChord) text(x,top+13,note.chord,9);
        previousChord=note.chord;
        if(note.palmMute&&!previousMuted) text(x,86,"P.M.",7);
        previousMuted=Boolean(note.palmMute);
        const ys = [];
        note.frets.forEach((fret,string)=>{
            if(fret===null)return;
            const row=93+(strings.length-1-string)*7;
            const pc=((score.tuning??tuning[score.instrument])[string]+fret)%12;
            const staff=staffIndex(score,string,fret);
            const y=51-staff*3;
            ys.push(y);
            if (note.continued || note.tied) {
                const from=note.continued?Math.max(start-1,x-10):x+2;
                const to=note.tied?Math.min(212,x+step*note.length-2):x-2;
                target.append(svg("path",{d:"M "+from+" "+(y+3)+" Q "+((from+to)/2)+" "+(y+8)+" "+to+" "+(y+3),
                    fill:"none",stroke:"currentColor","stroke-width":.85}));
            }
            if(note.slide && previous[string] && fret!==previous[string].fret) {
                const slope=fret>previous[string].fret?2.5:-2.5;
                line(previous[string].x+4,row+slope,x-4,row-slope,"currentColor","1.1");
            }
            previous[string]={x,fret};
            target.append(svg("rect",{x:x-5,y:row-4,width:10,height:8,fill:"var(--paper)"}));
            target.append(svg("text",{x,y:row+2.7,"font-size":fret>=10?8:9.2,"font-weight":"600","text-anchor":"middle"},note.deadStrings?.includes(string)?"x":String(fret)));
            for(let i=-2;i>=staff;i-=2) line(x-4,51-i*3,x+4,51-i*3);
            for(let i=10;i<=staff;i+=2) line(x-4,51-i*3,x+4,51-i*3);
            const sharp=[1,3,6,8,10].includes(pc);
            if (sharp!==(alterations.get(staff)??false)) text(x-6,y+2.5,sharp?"♯":"♮",9);
            alterations.set(staff,sharp);
            target.append(svg("ellipse",{cx:x,cy:y,rx:3,ry:2,fill:note.length>=8?"var(--paper)":"currentColor",stroke:"currentColor"}));
            if ([3,6,12].includes(note.length)) target.append(svg("circle",{cx:x+5,cy:y-1,r:1}));
        });
        if(ys.length&&note.length<16) {
            const low=Math.max(...ys), high=Math.min(...ys);
            stems.push({x,low,high,tick:local,length:note.length});
        }
        view.append(target);
    }
    for(let i=0;i<stems.length;) {
        const first=stems[i];
        let end=i+1;
        while(first.length<=2 && end<stems.length && stems[end].length<=2
            && Math.floor(first.tick/4)===Math.floor(stems[end].tick/4)
            && stems[end-1].tick+stems[end-1].length===stems[end].tick) end++;
        const group=stems.slice(i,end);
        const down=group.reduce((sum,n)=>sum+n.low+n.high,0)/group.length<78;
        const direction=down?-1:1;
        const beam=down?Math.max(...group.map(n=>n.low))+13:Math.min(...group.map(n=>n.high))-13;
        const xAt=stem=>stem.x+direction*2.7;
        for(const stem of group) line(xAt(stem),down?stem.high:stem.low,xAt(stem),beam,"currentColor",".85");
        if(group.length>1) {
            line(xAt(first),beam,xAt(group.at(-1)),beam,"currentColor","2.2");
            group.forEach((stem,index)=>{
                if(stem.length!==1) return;
                const next=group[index+1], previous=group[index-1];
                const second=beam+3.5*direction;
                if(next?.length===1) line(xAt(stem),second,xAt(next),second,"currentColor","1.5");
                else if(previous?.length!==1) line(xAt(stem),second,xAt(stem)+(next?4:-4),second,"currentColor","1.5");
            });
        } else if(first.length<=3) {
            const x=xAt(first);
            for(let flag=0;flag<(first.length===1?2:1);flag++) {
                const y=beam+flag*direction*3.5;
                view.append(svg("path",{d:"M "+x+" "+y+" q 5 "+(3*direction)+" 3 "+(7*direction)+" q 0 "+(-3*direction)+" -3 "+(-4*direction)}));
            }
        }
        i=end;
    }
    if(!notes.length) line(102,36,111,36,"currentColor","3");
    else {
        const occupied=Array(ticks).fill(false);
        for (const note of notes) for(let i=note.tick%ticks;i<Math.min(ticks,note.tick%ticks+note.length);i++) occupied[i]=true;
        for(let from=0;from<ticks;) {
            if(occupied[from]) { from++; continue; }
            const rest=[8,4,2,1].find(length=>from%length===0&&from+length<=ticks&&occupied.slice(from,from+length).every(value=>!value));
            const x=pos(from);
            if(rest===8) line(x-3,39,x+3,39,"currentColor","2.5");
            else text(x,45,{4:"𝄽",2:"𝄾",1:"𝄿"}[rest],18);
            from+=rest;
        }
    }
    view.addEventListener("click",ev=>{
        if(ev.target.closest('[role="button"]'))return;
        const r=view.getBoundingClientRect(), c=(ev.clientX-r.left)*214/r.width;
        seek(scoreSeconds(score,bar*ticks+Math.min(ticks-1,Math.max(0,Math.trunc((c-start)/step)))));
    });
    return view;
}
function renderScore() {
    const sheet=$("sheet"), score=projectScore();
    const previousScroll=sheet.scrollTop;
    $("score-controls").hidden=!score;
    if (!score) totalBars=0;
    $("bar-fit").hidden=!score;
    $("part-controls").hidden=!score;
    $("bar-nav").hidden=!score;
    $("tools-toggle").hidden=!score;
    $("practice").hidden=!score && !project?.pdfPages;
    $("part-select").value=project?.activeTab??"";
    $("part-solo").hidden=!score || !files.has(project.activeTab);
    refreshSolo();
    $("regenerate").hidden = !score || Boolean(project?.scoreOnly);
    $("score-part").textContent=score?(score.meter?score.meter.beats+"/"+score.meter.unit:score.beatsPerBar+"/4"):"";
    $("sheet").hidden=files.has("source") && !project.tracks.length;
    visibleCursor=null;
    $("pdf-controls").hidden=!project?.pdfPages;
    sheet.replaceChildren();
    updateAnchorControls();
    if (project?.pdfPages) { renderPDF(); return; }
    if (!score) {
        const empty = document.createElement("div");
        empty.className = "sheet-empty";
        empty.innerHTML = '<div class="tab-mark" aria-hidden="true"><span></span><span></span><span></span><span></span><span></span><span></span></div><strong>타브 악보</strong><p></p>';
        empty.lastElementChild.textContent = project?.tracks.length
            ? "기타 또는 베이스 트랙에서 타브를 열어 주세요."
            : project ? "분리 시작을 누르면 타브로 만들 트랙을 고를 수 있어요." : "음원이나 저장한 프로젝트를 열어 주세요.";
        sheet.append(empty);
        return;
    }
    for (const tab of $("tracks").querySelectorAll("[data-track]")) {
        tab.setAttribute("aria-pressed", String(tab.dataset.track === project.activeTab));
    }
    const page = document.createElement("div");
    page.className = "score-page";
    const title=document.createElement("h2"); title.textContent=project.title;
    const meta=document.createElement("p"); meta.className="meta";
    meta.textContent=(score.trackName||name(project.activeTab))+" 타브 · "+score.bpm+" BPM · "+(score.meter?score.meter.beats+"/"+score.meter.unit:score.beatsPerBar+"/4");
    page.append(title,meta);
    sheet.append(page);
    $("tempo").value=score.bpm;
    $("offset").value=score.offset.toFixed(3);
    const ticks=score.beatsPerBar*4, perSystem=measuresPerSystem(score);
    score.notes.sort((a,b)=>a.tick-b.tick);
    const groups=groupMeasures(score.notes,ticks);
    const bars=scoreMeasures(score);
    totalBars=bars;
    $("bar-number").max=String(bars);
    $("bar-total").textContent="/ "+bars+" 마디";
    for(let bar=0;bar<bars;bar+=perSystem) {
        const system=document.createElement("div"); system.className="system";
        let top = 0;
        for (let index=bar; index<Math.min(bars,bar+perSystem); index++) {
            for (const note of groups.get(index) ?? []) {
                note.frets.forEach((fret,string) => {
                    if (fret !== null) top = Math.min(top, 33-staffIndex(score,string,fret)*3);
                });
            }
        }
        for(let local=0;local<perSystem;local++){
            const index=bar+local;
            system.append(index<bars?measure(score,index,groups.get(index)||[],local===0,top):svg("svg",{viewBox:`0 ${top} 214 ${138-top}`}));
        }
        page.append(system);
    }
    updateEditor();
    updateUndo();
    sheet.scrollTop=previousScroll;
    lastSystem=-1;
    sync();
}
function sync(jump=false) {
    const total = duration();
    $("seek").value=Math.min(total, playhead);
    const elapsed=format(playhead), length=format(total);
    if ($("elapsed").textContent!==elapsed) $("elapsed").textContent=elapsed;
    if ($("duration").textContent!==length) $("duration").textContent=length;
    $("play-marker").style.left=(total?100*Math.min(1,playhead/total):0)+"%";
    const score=projectScore();
    if (project?.pdfPages && video?.player && $("pdf-follow").checked && (moving||jump)) {
        let page=1;
        for (const point of video.anchors) {
            if (point.video>video.player.getCurrentTime()) break;
            page=Math.floor(point.score)+1;
        }
        if (video.anchors.length) setPDFPage(page);
    }
    if(!score || !totalBars)return;
    const ticks=score.beatsPerBar*4, measured=Math.min(tick(),totalBars*ticks-1), bar=Math.floor(measured/ticks);
    if (visibleCursor?.bar!==bar) {
        if (document.activeElement!==$("bar-number")) $("bar-number").value=bar+1;
        $("bar-prev").disabled=bar<=0;
        $("bar-next").disabled=bar>=totalBars-1;
        visibleCursor?.element.setAttribute("visibility","hidden");
        visibleCursor?.element.parentNode.classList.remove("active-bar");
        const view=$("sheet").querySelector('[data-bar="'+bar+'"]');
        if(!view) { visibleCursor=null; return; }
        view.classList.add("active-bar");
        visibleCursor={bar,element:view.querySelector(".cursor")};
    }
    const current=visibleCursor.element.parentNode;
    const perSystem=measuresPerSystem(score);
    const start=measureStart(bar%perSystem===0);
    const cursor=visibleCursor.element;
    cursor.setAttribute("x",start+(measured%ticks)*(measureEnd-start)/ticks);
    cursor.setAttribute("visibility","visible");
    const system=Math.floor(bar/perSystem);
    if(jump || (system!==lastSystem && moving && (practicing || $("follow").checked))){
        const owner=$("sheet"), row=current.parentElement;
        const bounds=owner.getBoundingClientRect(), target=row.getBoundingClientRect();
        if (!jump || target.top<bounds.top || target.bottom>bounds.bottom) {
            owner.scrollTop+=target.top-bounds.top-14;
        }
    }
    lastSystem=system;
}
function updateEditor(){
    const score=projectScore(), note=score?.notes.find(n=>n.id===selected);
    $("note-controls").hidden=!note;
    if(!note)return;
    $("tools-toggle").setAttribute("aria-expanded","true");
    const opens=score.tuning??tuning[score.instrument];
    const pitchNames=["C","C♯","D","E♭","E","F","F♯","G","A♭","A","B♭","B"];
    const options=opens.map((midi,i)=>new Option((opens.length-i)+"번 "+pitchNames[midi%12],i)).reverse();
    $("string").replaceChildren(...options);
    $("string").value=String(selectedString);
    $("length").replaceChildren(...lengths.map((n,i)=>new Option(rhythms[i],n)));
    $("length").value=String(note.length);
    $("fret").value=note.frets[selectedString]??"";
    $("clear-string").disabled=note.frets[selectedString]===null||note.frets.filter(fret=>fret!==null).length<=1;
    $("slide").checked=Boolean(note.slide);
    $("palm-mute").checked=Boolean(note.palmMute);
}
function updateUndo() {
    const history=undoHistory.get(projectScore());
    $("undo").disabled=!history?.past.length;
    $("redo").disabled=!history?.future.length;
}
function recordEdit(score) {
    if (!undoHistory.has(score)) undoHistory.set(score,{past:[],future:[]});
    const record=undoHistory.get(score);
    record.past.push(structuredClone(score));
    if (record.past.length>30) record.past.shift();
    record.future.length=0;
}
function restoreEdit(undo) {
    const score=projectScore(), record=undoHistory.get(score);
    if (!record) return;
    const take=undo?record.past:record.future, give=undo?record.future:record.past;
    if (!take.length) return;
    give.push(structuredClone(score));
    Object.assign(score,take.pop());
    renderScore();
}
function edit(action) {
    const score=projectScore(), note=score?.notes.find(n=>n.id===selected);
    if (note) {
        recordEdit(score);
        action(note,score);
        renderScore();
    }
}
$("open-audio").onclick=()=>$("audio-file").click();
$("open-project").onclick=()=>$("project-file").click();
$("open-score").onclick=()=>$("score-file").click();
$("score-file").onchange=e=>{const f=e.target.files[0];if(f)request("score",f);e.target.value="";};
$("audio-file").onchange=e=>{const f=e.target.files[0];if(f)request("audio",f);e.target.value="";};
$("project-file").onchange=e=>{const f=e.target.files[0];if(f)request("project",f);e.target.value="";};
$("separate").onclick=()=>{
    if(project.tracks.length && !window.confirm("다시 분리하면 현재 트랙과 편집한 타브가 교체됩니다. 계속할까요?")) return;
    request("separate");
};
$("direct-guitar").onclick=()=>request("transcribe",{id:"guitar",direct:true});
$("direct-bass").onclick=()=>request("transcribe",{id:"bass",direct:true});
function practiceMode(active) {
    practicing=active;
    if (selected) deselect();
    document.body.classList.toggle("practicing",active);
    practiceIcon(active);
    requestAnimationFrame(()=>{
        if (active) window.scrollTo(0,0);
        sync(true);
    });
}

function goToBar(bar) {
    const score=projectScore();
    if (!score || !totalBars) return;
    const destination=Math.max(1,Math.min(totalBars,Math.round(bar)));
    seek(scoreSeconds(score,(destination-1)*score.beatsPerBar*4));
}
const currentBar=()=>Math.min(totalBars,Math.floor(tick()/(projectScore().beatsPerBar*4))+1);

$("bar-prev").onclick=()=>goToBar(currentBar()-1);
$("bar-next").onclick=()=>goToBar(currentBar()+1);
$("bar-number").onfocus=event=>event.target.select();
$("bar-number").onchange=event=>{
    const value=event.target.valueAsNumber;
    if (Number.isFinite(value)) goToBar(value);
};
$("bar-number").onblur=event=>{ if(projectScore()) event.target.value=currentBar(); };
$("bar-number").onkeydown=event=>{
    if (event.key==="Escape") event.target.value=currentBar();
    if (event.key==="Enter" || event.key==="Escape") {
        event.preventDefault();
        event.target.blur();
    }
};
$("practice").onclick=()=>practiceMode(!practicing);
$("part-select").onchange=event=>showPart(event.target.value);
$("part-solo").onclick=()=>soloTrack(project.activeTab);
$("tools-toggle").onclick=()=>{
    const open=$("tools-toggle").getAttribute("aria-expanded")==="true";
    if (open && selected) deselect();
    $("tools-toggle").setAttribute("aria-expanded",String(!open));
};
$("track-toggle").onclick=()=>expandTracks($("track-toggle").getAttribute("aria-expanded")!=="true");
$("shortcuts").onclick=()=>$("key-guide").showModal();
$("rewind").onclick=()=>seek(0);
$("back-five").onclick=()=>seek(playhead-5);
$("forward-five").onclick=()=>seek(playhead+5);
$("follow").onchange=event=>{ if (event.target.checked) sync(true); };
$("cancel").onclick=()=>{
    const current=job;
    worker?.terminate();
    worker=null;job=null;
    current?.reject(new Error("작업을 취소했어요."));
};
$("save").onclick=()=>request("save");
$("export-tracks").onclick=()=>request("export");
$("play").onclick=()=>moving?pause():play();
$("seek").oninput=e=>{if(duration())seek(Number(e.target.value));};
$("speed").onchange=e=>{
    const speed = Number(e.target.value);
    if (sourceKind() === "youtube" && video?.player) {
        if (video.player.getAvailablePlaybackRates().includes(speed)) {
            video.player.setPlaybackRate(speed);
            video.speed = speed;
        }
        else $("speed").value = String(video.speed);
    } else if(project) {
        project.speed=speed;
        players.forEach(a=>a.playbackRate=speed);
    }
};
$("source").onchange=e=>{
    const was=moving;
    pause();
    if (solo && e.target.value!=="tracks") {
        project.selectedTracks=solo.previous;
        solo=null;
        for(const input of $("tracks").querySelectorAll("[data-track-checkbox]")) {
            input.checked=project.selectedTracks.includes(input.dataset.trackCheckbox);
        }
    }
    if (video) video.selected=e.target.value==="youtube";
    if (project && e.target.value!=="youtube") project.playOriginal=e.target.value==="original";
    if (sourceKind() === "youtube") seek(playhead);
    updateTransport();
    buttons();
    if(was)play();
};
$("youtube-form").onsubmit = event => {
    event.preventDefault();
    const link = parseVideoURL($("youtube-url").value);
    if (!link) return videoStatus("YouTube 영상 주소를 확인해 주세요.");
    pause();
    if (project && project===demoProject && !Object.values(project.scores).some(score=>undoHistory.has(score))) {
        demoProject=null;
        for(const url of urls.values()) URL.revokeObjectURL(url);
        files.clear();
        urls.clear();
        solo=null;
        project=null;
        selected=null;
        playhead=0;
        render();
    }
    openVideo(link);
};
$("remove-video").onclick = closeVideo;
$("video-details").ontoggle = () => {
    if (!$("video-details").open && sourceKind() === "youtube") pause();
};
$("video-offset").onchange = event => {
    if (!video) return;
    video.offset = Math.max(-VIDEO_OFFSET_LIMIT, Math.min(VIDEO_OFFSET_LIMIT, Number(event.target.value)));
    event.target.value = video.offset;
    if (sourceKind() === "youtube") seek(playhead);
};
$("set-anchor").onclick=()=>{
    if (!video?.player||!project) return;
    const position=Number($("sync-position").value)-1;
    const score=projectScore();
    if (!Number.isInteger(position)||position<0||position>=Number($("sync-position").max)) return;
    const time=project.pdfPages?position:scoreSeconds(score,position*score.beatsPerBar*4);
    const anchors=addAnchor(video.anchors,{score:Math.max(0,time),video:video.player.getCurrentTime()});
    if (!anchors) return videoStatus("마디나 페이지가 뒤로 갈수록 영상 시각도 뒤여야 해요.");
    video.anchors=anchors;
    videoStatus("");
    updateAnchorControls();
};
$("clear-anchors").onclick=()=>{ if(video){video.anchors=[];updateAnchorControls();} };
$("pdf-previous").onclick=()=>setPDFPage(project.pdfPage-1);
$("pdf-next").onclick=()=>setPDFPage(project.pdfPage+1);
$("measure-limit").onchange=()=>{
    if (!projectScore()) return;
    renderScore();
    sync(true);
};
$("print").onclick=()=>window.print();
$("undo").onclick=()=>restoreEdit(true);
$("redo").onclick=()=>restoreEdit(false);
$("regenerate").onclick=()=>{
    const score=projectScore();
    if (!score || !window.confirm("선택한 트랙의 타브를 다시 만들까요? 현재 편집한 음표는 새 결과로 바뀝니다.")) return;
    const settings = score.tempoDetected ? undefined : {bpm:score.bpm, offset:score.offset, tempoDetected:false};
    request("transcribe",{id:project.activeTab,settings});
};
$("add").onclick=()=>{
    const score=projectScore(), frets=Array(names[score.instrument].length).fill(null);
    const at=tick();
    if (at>16000 || scoreSeconds(score,at)>=score.duration) return status("곡이 끝나기 전에 음표를 추가할 위치를 선택하세요.");
    const existing=score.notes.find(n=>n.tick===at);
    if (existing) {
        selected=existing.id;
        const free=existing.frets.indexOf(null);
        selectedString=free<0?0:free;
        renderScore();
        $("fret").focus();
        status(free<0?"모든 줄이 채워진 화음입니다.":"같은 위치의 화음에 추가할 줄과 프렛을 입력하세요.");
        return;
    }
    status("");
    frets[0]=0;selected=crypto.randomUUID();selectedString=0;
    recordEdit(score);
    const next=score.notes.find(n=>n.tick>at);
    const length=lengths.filter(n=>n<=Math.min(4,(next?.tick??at+4)-at)).at(-1);
    score.notes.push({id:selected,tick:at,length,frets,slide:false});
    renderScore();
    $("fret").focus();
    $("fret").select();
};
$("delete").onclick=()=>{const score=projectScore();recordEdit(score);score.notes=score.notes.filter(n=>n.id!==selected);selected=null;renderScore();};
function moveNote(delta) {
    const score=projectScore();
    const note=score.notes.find(n=>n.id===selected);
    if (!note) return;
    const destination=note.tick+delta;
    if(destination<0 || destination>16000 || scoreSeconds(score,destination)>=score.duration) return;
    if (score.notes.some(n=>n.tick===destination)) return status("그 위치에 이미 음표가 있어요.");
    status("");
    edit(n=>n.tick=destination);
    seek(scoreSeconds(score,destination));
}
function deselect() {
    selected=null;
    $("sheet").querySelector(".selected")?.classList.remove("selected");
    updateEditor();
    status("");
}
$("prev").onclick=()=>moveNote(-1);
$("next").onclick=()=>moveNote(1);
$("done").onclick=deselect;
$("slide").onchange=e=>edit(n=>n.slide=e.target.checked);
$("palm-mute").onchange=e=>edit(n=>n.palmMute=e.target.checked);
$("clear-string").onclick=()=>edit(n=>{
    n.frets[selectedString]=null;
    n.deadStrings=n.deadStrings?.filter(string=>string!==selectedString);
    n.chord=null;
});
$("length").onchange=e=>edit(n=>n.length=Number(e.target.value));
$("string").onchange=e=>{ selectedString=Number(e.target.value);updateEditor(); };
$("fret").onchange=e=>{
    if (!e.target.value || !e.target.validity.valid) return updateEditor();
    edit(n=>{
        n.chord=null;
        n.deadStrings=n.deadStrings?.filter(string=>string!==selectedString);
        n.frets[selectedString]=Number(e.target.value);
    });
};
$("offset").onchange=e=>{
    const score=projectScore();
    recordEdit(score);
    score.offset=Math.max(-3,Math.min(3,Number(e.target.value)));
    score.tempoDetected=false;
    renderScore();
};
$("tempo").onchange=e=>{
    const score=projectScore();
    if (!e.target.value || !e.target.validity.valid || project.scoreOnly) return renderScore();
    const bpm=Number(e.target.value);
    if (bpm===score.bpm) return;
    const ratio=bpm/score.bpm;
    const adjusted=rescaleNotes(score.notes,ratio);
    const crowded=adjusted.some((note,i)=>note.tick>16000 || Math.abs(note.tick-score.notes[i].tick*ratio)>1);
    if (crowded) {
        e.target.value=score.bpm;
        if (window.confirm("새 BPM에서 음표가 겹칩니다. 이 템포로 트랙을 다시 분석할까요? 실행 취소로 편집본을 복원할 수 있어요.")) {
            request("transcribe",{id:project.activeTab,settings:{bpm,offset:score.offset,tempoDetected:false}});
        }
        return;
    }
    recordEdit(score);
    score.notes=adjusted;
    score.bpm=bpm;
    score.tempoDetected=false;
    renderScore();
};
$("version").textContent="웹 v"+FRET_FLOW_VERSION;
const dropZone=window;
dropZone.addEventListener("dragover",event=>{
    event.preventDefault();
    if (event.dataTransfer.types.includes("Files")) $("drop-message").hidden=false;
});
dropZone.addEventListener("dragleave",event=>{
    if(!event.relatedTarget) $("drop-message").hidden=true;
});
dropZone.addEventListener("drop",event=>{
    event.preventDefault();
    $("drop-message").hidden=true;
    const file=event.dataTransfer.files[0];
    if(file)request(file.name.toLowerCase().endsWith(".fretflow")?"project":scoreFile.test(file.name)?"score":"audio",file);
});
new ResizeObserver(([{contentRect}]) => {
    const perRow = Math.max(1, Math.min(4, Math.floor(contentRect.width / 212)));
    if (perRow !== screenMeasures) {
        screenMeasures = perRow;
        if (projectScore() && !printing) { renderScore(); sync(true); }
    }
}).observe($("sheet"));
document.addEventListener("keydown",event=>{
    if (busy || event.defaultPrevented || event.isComposing || event.target.closest("dialog,textarea,[contenteditable]")) return;
    if (event.target.matches('input[type="number"]') && event.key==="Enter") {
        event.preventDefault();
        event.target.blur();
        return;
    }
    if (event.key==="Escape" && practicing) return practiceMode(false);
    if (event.key==="Escape" && selected && event.target.closest("#note-controls,#sheet")) {
        event.target.blur();
        return deselect();
    }
    if (event.target.closest("input,select,summary") || !projectScore() || practicing) return;
    if (event.key==="Escape" && selected) return deselect();
    if ((event.metaKey||event.ctrlKey)&&event.key.toLowerCase()==="z") {
        event.preventDefault(); restoreEdit(!event.shiftKey);
    } else if (selected&&(event.key==="Delete"||event.key==="Backspace")) {
        event.preventDefault(); $("delete").click();
    }
});
addEventListener("beforeprint", () => {
    printing = true;
    if (projectScore()) renderScore();
});
addEventListener("afterprint", () => {
    printing = false;
    if (projectScore()) renderScore();
});
setupIcons();
practiceIcon(false);
playIcon(false);
bindPlaybackKeys({toggle:$("play"),back:$("back-five"),forward:$("forward-five")});
{
    const demo=createDemo();
    demoProject=demo.project;
    swapProject(demo.project,demo.files);
}
buttons();
