export const lengths = [1,2,3,4,6,8,12,16];

// 원본의 편집 단위는 유지하고 마디를 넘는 음만 표시용 음표와 붙임줄로 나눈다.
export function groupMeasures(notes, ticks) {
  const measures=new Map();
  for (const note of notes) {
    let remaining=note.length;
    while (remaining>0) {
      const tick=note.tick+note.length-remaining;
      const bar=Math.floor(tick/ticks);
      const limit=Math.min(remaining,ticks-tick%ticks);
      const length=lengths.findLast(value=>value<=limit);
      if (!measures.has(bar)) measures.set(bar,[]);
      const continued=tick!==note.tick;
      const tied=remaining>length;
      measures.get(bar).push(continued||tied ? {
        ...note,tick,length,continued,tied,
        chord:continued?null:note.chord,slide:!continued&&note.slide,
      } : note);
      remaining-=length;
    }
  }
  return measures;
}

// 템포를 낮춰도 연속된 두 어택을 같은 위치에 덮어쓰지 않는다.
export function rescaleNotes(notes, ratio) {
  const sorted=[...notes].sort((a,b)=>a.tick-b.tick);
  let previous=-1;
  let previousTick=-1;
  const adjusted=sorted.map(note=>{
    const tick=note.tick===previousTick ? previous : Math.max(previous+1,Math.round(note.tick*ratio));
    previous=tick;
    previousTick=note.tick;
    return {...note,tick};
  });
  for (let i=adjusted.length-1;i>=0;i--) {
    const note=adjusted[i];
    const next=adjusted[i+1];
    const gap=next && next.tick>note.tick ? next.tick-note.tick : 16;
    const target=note.length*ratio;
    note.length=lengths.reduce((best,value)=>value<=gap && Math.abs(value-target)<Math.abs(best-target)?value:best);
  }
  return adjusted;
}
