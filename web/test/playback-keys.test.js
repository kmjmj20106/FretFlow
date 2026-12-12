import test from "node:test";
import assert from "node:assert/strict";
import { playbackKey } from "../src/playback-keys.js";

function space(localName, type, changes = {}) {
    return {key:" ", code:"Space", target:{localName, type, closest:()=>null}, ...changes};
}

test("타브 음표·버튼·재생 위치에서 Space는 한 번만 재생을 전환한다", () => {
    for (const event of [space("g"),space("button"),space("input","range"),space("body")]) {
        assert.equal(playbackKey(event),"toggle");
        assert.equal(playbackKey({...event,repeat:true}),"consume");
    }
});

test("입력란, 조합 중인 글자, 시스템 단축키와 대화상자의 키를 가로채지 않는다", () => {
    for (const type of ["url","number","text","file"]) assert.equal(playbackKey(space("input",type)),null);
    assert.equal(playbackKey(space("textarea")),null);
    for (const flag of ["isComposing","ctrlKey","metaKey","altKey","shiftKey","defaultPrevented"]) {
        assert.equal(playbackKey(space("body",null,{[flag]:true})),null);
    }
    const event=space("button");
    event.target.closest=()=>({});
    assert.equal(playbackKey(event),null);
});

test("마우스 선택 뒤에는 재생하고 Tab으로 접근한 선택 컨트롤은 기본 키를 쓴다", () => {
    for (const event of [space("input","checkbox"), space("select"), space("summary")]) {
        assert.equal(playbackKey(event,true),"toggle");
        assert.equal(playbackKey(event,false),null);
    }
});

test("좌우 이동은 슬라이더의 기본 방향 키를 방해하지 않는다", () => {
    for (const [key,expected] of [["ArrowLeft","back"],["ArrowRight","forward"]]) {
        assert.equal(playbackKey(space("button",null,{key,code:key})),expected);
        assert.equal(playbackKey(space("input","range",{key,code:key})),null);
    }
});
