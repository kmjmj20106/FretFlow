import { newProject, openProject, saveProject, saveTracks } from "./project.js";
import { MAX_SECONDS, RATE } from "./wave.js";
import { mountVideo, parseVideoURL, VIDEO_OFFSET_LIMIT, watchURL } from "./youtube.js";

if (crossOriginIsolated && !("credentialless" in HTMLIFrameElement.prototype) && location.pathname !== "/watch") {
    location.replace("/watch" + location.search + location.hash);
}
const $ = id => document.getElementById(id);
const labels = {bass:"베이스",guitar:"기타", "electric-guitar":"일렉기타", "acoustic-guitar":"통기타", keys:"피아노", vocals:"보컬", drums:"드럼"};
const fretted = id => id === "bass" || id.includes("guitar");
const name = id => labels[id] || id.replace("electric-guitar-", "일렉기타 ");
const lengths = [1,2,3,4,6,8,12,16];
const rhythms = ["16분","8분","점8분","4분","점4분","2분","점2분","온음"];
const names = {bass:["E","A","D","G"],guitar:["E","A","D","G","B","e"]};
const tuning = {bass:[28,33,38,43],guitar:[40,45,50,55,59,64]};
let project = null, busy = false, selected = null;
let files = new Map(), urls = new Map(), worker, job, nextJob = 0, operation;
let players = [], playhead = 0, moving = false, clockFrame = 0, lastSystem = -1;
let selectedString = 0, channelSettingsScore;
let video = null, screenMeasures = 4, printing = false;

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

function swapProject(manifest, audioFiles) {
    for(const url of urls.values())URL.revokeObjectURL(url);
    files=audioFiles;
    urls=new Map([...files].map(([id,file])=>[id,URL.createObjectURL(file)]));
    project=manifest;
    playhead=project.playhead;
    selected=null;
    render();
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
            swapProject(newProject(data.name.replace(/\.[^.]+$/,""),duration),new Map([["source",wav]]));
            if (video?.player) video.player.seekTo(Math.max(0, video.offset), true);
        } else if(op==="project") {
            const restored=await openProject(data,n=>progress("프로젝트 읽는 중",n));
            closeVideo();
            swapProject(restored.project,restored.files);
            if (project.youtube) openVideo(project.youtube);
        } else if(op==="separate") {
            const source=files.get("source");
            const {left,right}=await decode(source);
            const output=await audioTask("separate",{left,right},[left.buffer,right.buffer]);
            const tracks=Object.keys(output);
            swapProject({...project,tracks,selectedTracks:tracks,scores:{},activeTab:null,playhead:0,
                playOriginal:false},new Map([["source",source],...Object.entries(output)]));
        } else if(op==="transcribe") {
            const id=data.id;
            const score=await audioTask("transcribe",{wave:files.get(id),original:files.get("source"),
                instrument:id==="bass"?"bass":"guitar",settings:data.settings,channel:data.channel});
            project.scores[id]=score;
            project.activeTab=id;
            selected=null;
            render();
        } else if(op==="save") {
            const youtube = video ? {id:video.id, offset:video.offset, selected:video.selected} : null;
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
    $("guitar-channel").disabled = busy;
    $("export-tracks").hidden = !project?.tracks.length;
    $("cancel").hidden = !(job && (operation==="separate" || operation==="transcribe"));
    $("tracks").querySelectorAll("button").forEach(button=>button.disabled=busy);
    $("separate").disabled = busy || !project;
    $("youtube-url").disabled = busy;
    $("youtube-form").querySelector("button").disabled = busy;
    $("remove-video").disabled = busy;
    const kind = sourceKind();
    $("play").disabled = busy || (kind === "youtube" ? !video?.player
        : !project || (kind === "tracks" && !project.selectedTracks.length));
    $("seek").disabled = busy || !duration();
    $("speed").disabled = busy || !duration();
    $("source").disabled = busy || !project || (!project.tracks.length && !video);
}
function render() {
    updateTransport();
    $("project-title").textContent = project?.title || "음원 분리와 타브";
    $("project-info").textContent = project ? format(project.duration) + " · " + (project.tracks.length
        ? "분리 트랙 " + project.tracks.length + "개" : "원본 음원") : "최대 8분 · 음원은 이 기기에서 처리";
    const tracks = $("tracks");
    tracks.replaceChildren();
    const trackCount = project?.tracks.length ?? 0;
    $("tracks-empty").hidden = trackCount > 0;
    $("track-count").hidden = trackCount === 0;
    $("track-count").textContent = String(trackCount);
    for (const id of project?.tracks ?? []) {
        const row = document.createElement("div");
        row.className = "track";
        const label = document.createElement("label");
        const check = document.createElement("input");
        check.type = "checkbox"; check.checked = project.selectedTracks.includes(id);
        check.onchange = () => {
            const wasPlaying = moving;
            if (sourceKind() === "tracks") pause();
            project.selectedTracks = project.selectedTracks.filter(value => value !== id);
            if (check.checked) project.selectedTracks.push(id);
            buttons();
            if (wasPlaying && sourceKind() === "tracks") play();
        };
        label.append(check, " " + name(id));
        row.append(label);
        if (fretted(id)) {
            const tab = document.createElement("button");
            tab.textContent = project.scores[id] ? "타브 열기" : "타브 만들기";
            tab.dataset.track = id;
            tab.onclick = () => {
                if (!project.scores[id]) request("transcribe",{id});
                else { project.activeTab = id; selected = null; renderScore(); }
            };
            row.append(tab);
        }
        const wav = document.createElement("a");
        wav.href = link(id); wav.download = fileName(project.title, "-" + id + ".wav"); wav.textContent = "WAV";
        row.append(wav);
        tracks.append(row);
    }
    renderScore();
}

function sourceKind() {
    if (video && (!project || video.selected)) return "youtube";
    return project && !project.playOriginal ? "tracks" : "original";
}

function duration() { return project?.duration ?? video?.player?.getDuration() ?? 0; }

function updateTransport() {
    const source = $("source");
    source.options[0].disabled = !project;
    source.options[1].disabled = !project?.tracks.length;
    source.options[2].hidden = !video;
    source.options[2].disabled = !video;
    source.value = sourceKind();
    $("video-sync").hidden = !project || !video;
    $("speed").value = String(sourceKind() === "youtube" ? video?.speed ?? 1 : project?.speed ?? 1);
    $("seek").max = duration() || 1;
    sync();
}
function format(t) { const n = Math.floor(t); return Math.floor(n/60) + ":" + String(n%60).padStart(2,"0"); }
function timing(score) { return 15 / score.bpm; }
function tick() { const score = projectScore(); return score ? Math.max(0, Math.floor((playhead-score.offset)/timing(score))) : 0; }

function setPlaying(value) {
    moving = value;
    $("play").textContent = value ? "일시정지" : "재생";
}

function pause(stopVideo = true) {
    setPlaying(false);
    cancelAnimationFrame(clockFrame);
    players.forEach(audio => { audio.pause(); audio.removeAttribute("src"); audio.load(); });
    players = [];
    if (stopVideo && video?.player?.getPlayerState() === 1) video.player.pauseVideo();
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
    if (!project) return;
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
    if (sourceKind() === "youtube" && video?.player) video.player.seekTo(Math.max(0, playhead + video.offset), true);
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

function openVideo({id, start = 0, offset = 0, selected = true}) {
    closeVideo();
    const entry = {id, offset, selected, speed:1, controller:new AbortController()};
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
            if (start) playhead = Math.max(0, start - offset);
            if (playhead || offset) {
                const position = Math.max(0, playhead + offset);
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
                    const time = entry.player.getCurrentTime() - entry.offset;
                    if (project && time >= project.duration) {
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
                    playhead = Math.max(0, Math.min(duration(), entry.player.getCurrentTime() - entry.offset));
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

function svg(tag, attrs={}, content="") {
    const el = document.createElementNS("http://www.w3.org/2000/svg",tag);
    for (const [key,value] of Object.entries(attrs)) el.setAttribute(key,value);
    if (content) el.textContent = content;
    return el;
}
const measureEnd = 207;
const measureStart = leading => leading ? 32 : 7;
const measuresPerSystem = score => Math.min(printing ? 4 : screenMeasures, score.beatsPerBar > 4 ? 3 : 4);

function staffIndex(instrument, string, fret) {
    const midi = tuning[instrument][string] + fret + 12;
    const diatonic = [0,0,1,1,2,3,3,4,4,5,5,6];
    const bottomLine = instrument === "bass" ? 18 : 30;
    return (Math.floor(midi/12)-1)*7 + diatonic[midi%12] - bottomLine;
}

function measure(score, bar, notes, first, top) {
    const view = svg("svg",{viewBox:`0 ${top} 214 ${138-top}`,"data-bar":bar});
    const start = measureStart(first), ticks = score.beatsPerBar*4;
    const step = (measureEnd-start)/ticks, pos = t=>start+(t+.5)*step;
    const line = (x1,y1,x2,y2,color="#2b2b2b",stroke=".9") =>
        view.append(svg("line",{x1,y1,x2,y2,stroke:color,"stroke-width":stroke}));
    const text = (x,y,content,size=10) =>
        view.append(svg("text",{x,y,"font-size":size,"text-anchor":"middle","font-family":"Georgia, serif"},content));
    const strings = names[score.instrument], bottom = 93+(strings.length-1)*7;
    const cursor = svg("rect",{class:"cursor",x:start,y:top+5,width:2,height:bottom-top+3,visibility:"hidden"});
    view.append(cursor);
    for(let i=0;i<5;i++) line(0,27+i*6,214,27+i*6);
    for(let i=0;i<strings.length;i++) line(0,93+i*7,214,93+i*7);
    line(213,27,213,51); line(213,93,213,bottom);
    if(first) {
        line(0,27,0,bottom);
        text(8,17,String(bar+1),9);
        text(11,49,score.instrument==="bass"?"𝄢":"𝄞",27);
        if(bar===0) { text(23,37,String(score.beatsPerBar),12); text(23,48,"4",12); }
        view.append(svg("rect",{x:4,y:88,width:10,height:24,fill:"white"}));
        ["T","A","B"].forEach((letter,index)=>text(9,95+index*7,letter,8));
    }
    let previous = [];
    for(const note of notes) {
        const local=note.tick%ticks, x=pos(local);
        const target = svg("g",{role:"button",tabindex:"0","aria-label":"마디 "+(bar+1)+" 음표",
                                class:note.id===selected?"selected":""});
        target.append(svg("rect",{x:x-step*.45,y:top,width:step*.9,height:bottom-top+10,fill:"transparent"}));
        const pick = () => { selected = note.id; selectedString = Math.max(0,note.frets.findIndex(f=>f!==null));
            seek(score.offset+note.tick*timing(score)); renderScore(); };
        target.addEventListener("click",pick);
        target.addEventListener("keydown",ev=>{if(ev.key==="Enter"||ev.key===" "){ev.preventDefault();pick();}});
        if(note.chord) text(x,13,note.chord,10);
        const ys = [];
        note.frets.forEach((fret,string)=>{
            if(fret===null)return;
            const row=93+(strings.length-1-string)*7;
            const pc=(tuning[score.instrument][string]+fret)%12;
            const staff=staffIndex(score.instrument,string,fret);
            const y=51-staff*3;
            ys.push(y);
            if(note.slide&&previous[string]) line(previous[string].x+4,row+3,x-4,row-3,"#171717","1.1");
            previous[string]={x,fret};
            target.append(svg("rect",{x:x-5,y:row-4,width:10,height:8,fill:"white"}));
            target.append(svg("text",{x,y:row+2.7,"font-size":9.2,"text-anchor":"middle"},String(fret)));
            for(let i=-2;i>=staff;i-=2) line(x-4,51-i*3,x+4,51-i*3);
            for(let i=10;i<=staff;i+=2) line(x-4,51-i*3,x+4,51-i*3);
            if([1,3,6,8,10].includes(pc)) text(x-6,y+2.5,"♯",8);
            target.append(svg("ellipse",{cx:x,cy:y,rx:3,ry:2,fill:note.length>=8?"white":"black",stroke:"black"}));
            if ([3,6,12].includes(note.length)) target.append(svg("circle",{cx:x+5,cy:y-1,r:1}));
        });
        if(ys.length&&note.length<16) {
            const low=Math.max(...ys), high=Math.min(...ys);
            line(x+2,low,x+2,high-11);
            if(note.length<=3) line(x+2,high-11,x+6,high-7,"black","1.5");
            if(note.length===1) line(x+2,high-8,x+6,high-4,"black","1.4");
        }
        view.append(target);
    }
    if(!notes.length) { line(102,36,111,36,"black","3"); }
    view.addEventListener("click",ev=>{
        if(ev.target.closest('[role="button"]'))return;
        const r=view.getBoundingClientRect(), c=(ev.clientX-r.left)*214/r.width;
        seek(score.offset+(bar*ticks+Math.min(ticks-1,Math.max(0,Math.trunc((c-start)/step))))*timing(score));
    });
    return view;
}
function renderScore() {
    const sheet=$("sheet"), score=projectScore();
    const previousScroll=sheet.scrollTop;
    $("score-controls").hidden=!score;
    const guitar = score?.instrument === "guitar";
    $("regenerate").hidden = !guitar;
    $("guitar-channel-control").hidden = !guitar;
    if (score !== channelSettingsScore) {
        $("guitar-channel").value = score?.guitarChannel ?? "mix";
        channelSettingsScore = score;
    }
    sheet.replaceChildren();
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
    meta.textContent=name(project.activeTab)+" 타브 · "+score.bpm+" BPM · "+score.beatsPerBar+"/4";
    page.append(title,meta);
    sheet.append(page);
    $("tempo").value=score.bpm;
    $("offset").value=score.offset.toFixed(3);
    const ticks=score.beatsPerBar*4, perSystem=measuresPerSystem(score);
    const groups=new Map();
    let end=Math.ceil((score.duration-score.offset)/timing(score));
    score.notes.sort((a,b)=>a.tick-b.tick);
    for(const note of score.notes){
        const index=Math.floor(note.tick/ticks);
        if(!groups.has(index))groups.set(index,[]);
        groups.get(index).push(note);
        end=Math.max(end,note.tick+note.length);
    }
    const bars=Math.max(1,Math.ceil(end/ticks));
    for(let bar=0;bar<bars;bar+=perSystem) {
        const system=document.createElement("div"); system.className="system";
        let top = 0;
        for (let index=bar; index<Math.min(bars,bar+perSystem); index++) {
            for (const note of groups.get(index) ?? []) {
                note.frets.forEach((fret,string) => {
                    if (fret !== null) top = Math.min(top, 31-staffIndex(score.instrument,string,fret)*3);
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
    sheet.scrollTop=previousScroll;
    lastSystem=-1;
    sync();
}
function sync(jump=false) {
    const total = duration();
    $("seek").value=Math.min(total, playhead);
    $("clock").value=format(playhead)+" / "+format(total);
    const score=projectScore();
    if(!score)return;
    const ticks=score.beatsPerBar*4, measured=tick(), bar=Math.floor(measured/ticks);
    const old=$("sheet").querySelector('.cursor[visibility="visible"]');
    if(old)old.setAttribute("visibility","hidden");
    const current=$("sheet").querySelector('[data-bar="'+bar+'"]');
    if(!current)return;
    const perSystem=measuresPerSystem(score);
    const start=measureStart(bar%perSystem===0);
    const cursor=current.querySelector(".cursor");
    cursor.setAttribute("x",start+(measured%ticks)*(measureEnd-start)/ticks);
    cursor.setAttribute("visibility","visible");
    const system=Math.floor(bar/perSystem);
    if(system!==lastSystem&&(jump||moving&&$("follow").checked)){
        const owner=$("sheet"), row=current.parentElement;
        owner.scrollTop+=row.getBoundingClientRect().top-owner.getBoundingClientRect().top-14;
    }
    lastSystem=system;
}
function updateEditor(){
    const score=projectScore(), note=score?.notes.find(n=>n.id===selected);
    $("note-controls").hidden=!note;
    if(!note)return;
    const options=names[score.instrument].map((n,i)=>new Option(n,i));
    $("string").replaceChildren(...options);
    $("string").value=String(selectedString);
    $("length").replaceChildren(...lengths.map((n,i)=>new Option(rhythms[i],n)));
    $("length").value=String(note.length);
    $("fret").value=note.frets[selectedString]??0;
    $("slide").checked=Boolean(note.slide);
}
function edit(action) {
    const score=projectScore(), note=score?.notes.find(n=>n.id===selected);
    if(note){action(note,score);renderScore();}
}
$("open-audio").onclick=()=>$("audio-file").click();
$("open-project").onclick=()=>$("project-file").click();
$("audio-file").onchange=e=>{const f=e.target.files[0];if(f)request("audio",f);e.target.value="";};
$("project-file").onchange=e=>{const f=e.target.files[0];if(f)request("project",f);e.target.value="";};
$("separate").onclick=()=>request("separate");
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
$("print").onclick=()=>window.print();
$("regenerate").onclick=()=>{
    const score=projectScore();
    if (!score || !window.confirm("선택한 트랙의 타브를 다시 만들까요? 현재 편집한 음표는 새 결과로 바뀝니다.")) return;
    const settings = score.tempoDetected ? undefined : {bpm:score.bpm, offset:score.offset, tempoDetected:false};
    request("transcribe",{id:project.activeTab,settings,channel:$("guitar-channel").value});
};
$("add").onclick=()=>{
    const score=projectScore(), frets=Array(names[score.instrument].length).fill(null);
    frets[0]=0;selected=crypto.randomUUID();selectedString=0;
    score.notes.push({id:selected,tick:tick(),length:4,frets,slide:false});renderScore();
};
$("delete").onclick=()=>{const score=projectScore();score.notes=score.notes.filter(n=>n.id!==selected);selected=null;renderScore();};
$("prev").onclick=()=>edit(n=>n.tick=Math.max(0,n.tick-1));
$("next").onclick=()=>edit(n=>n.tick=Math.min(16000,n.tick+1));
$("slide").onchange=e=>edit(n=>n.slide=e.target.checked);
$("length").onchange=e=>edit(n=>n.length=Number(e.target.value));
$("string").onchange=e=>{ selectedString=Number(e.target.value);updateEditor(); };
$("fret").onchange=e=>edit(n=>{n.chord=null;n.frets[selectedString]=Math.max(0,Math.min(24,Math.trunc(Number(e.target.value))));});
$("offset").onchange=e=>{
    const score=projectScore();
    score.offset=Math.max(-3,Math.min(3,Number(e.target.value)));
    renderScore();
};
$("tempo").onchange=e=>{
    const score=projectScore(), bpm=Math.max(35,Math.min(300,Number(e.target.value))), ratio=bpm/score.bpm;
    for(const note of score.notes){
        note.tick=Math.round(note.tick*ratio);
        note.length=lengths.reduce((a,b)=>Math.abs(a-note.length*ratio)<Math.abs(b-note.length*ratio)?a:b);
    }
    score.bpm=bpm;score.tempoDetected=false;renderScore();
};
$("version").textContent="웹 v"+FRET_FLOW_VERSION;
const dropZone=$("drop-zone");
dropZone.addEventListener("dragover",event=>event.preventDefault());
dropZone.addEventListener("drop",event=>{
    event.preventDefault();
    const file=event.dataTransfer.files[0];
    if(file)request(file.name.toLowerCase().endsWith(".fretflow")?"project":"audio",file);
});
new ResizeObserver(([{contentRect}]) => {
    const perRow = Math.max(1, Math.min(4, Math.floor(contentRect.width / 155)));
    if (perRow !== screenMeasures) {
        screenMeasures = perRow;
        if (projectScore()) renderScore();
    }
}).observe($("sheet"));
addEventListener("beforeprint", () => {
    printing = true;
    if (projectScore()) renderScore();
});
addEventListener("afterprint", () => {
    printing = false;
    if (projectScore()) renderScore();
});
render();
buttons();
