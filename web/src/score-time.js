export function scoreSeconds(score, tick) {
  let time=score.offset, last=0, bpm=score.bpm;
  for (const entry of score.tempoMap??[]) {
    if (entry.tick>tick) break;
    time+=(entry.tick-last)*15/bpm;
    last=entry.tick;
    bpm=entry.bpm;
  }
  return time+(tick-last)*15/bpm;
}

export function scoreTick(score, seconds) {
  let time=score.offset, last=0, bpm=score.bpm;
  for (const entry of score.tempoMap??[]) {
    const nextTime=time+(entry.tick-last)*15/bpm;
    if (nextTime>seconds) break;
    time=nextTime;
    last=entry.tick;
    bpm=entry.bpm;
  }
  return Math.max(0,Math.floor(last+(seconds-time)*bpm/15+1e-8));
}

export function scoreMeasures(score) {
  // 마디 경계에 걸친 작은 싱크 오차만 반올림하고 실제 음표나 붙임줄은 끝까지 보인다.
  const tick=scoreTick(score,score.duration);
  const midpoint=(scoreSeconds(score,tick)+scoreSeconds(score,tick+1))/2;
  const audioEnd=tick+Number(score.duration>=midpoint);
  const end=score.notes.reduce((last,n)=>Math.max(last,n.tick+n.length),audioEnd);
  return Math.max(1,Math.ceil(end/(score.beatsPerBar*4)));
}

export function alignTime(anchors, time, inverse=false, offset=0) {
  const source=inverse?"video":"score", target=inverse?"score":"video";
  if (!anchors.length) return time+(inverse?-offset:offset);
  let before=anchors[0];
  for (const after of anchors) {
    if (time<=after[source]) {
      if (before===after) return time+before[target]-before[source];
      const fraction=(time-before[source])/(after[source]-before[source]);
      return before[target]+fraction*(after[target]-before[target]);
    }
    before=after;
  }
  return time+before[target]-before[source];
}

export function addAnchor(anchors, point) {
  if (!Number.isFinite(point.score)||!Number.isFinite(point.video)||point.score<0||point.score>480||point.video<0||point.video>7200) return null;
  const next=[...anchors.filter(anchor=>Math.abs(anchor.score-point.score)>.001),point].sort((a,b)=>a.score-b.score);
  return next.length<=200&&next.every((anchor,i)=>!i||anchor.video>next[i-1].video) ? next : null;
}
