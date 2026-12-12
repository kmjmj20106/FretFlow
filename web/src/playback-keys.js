// 브라우저가 먼저 처리해야 하는 입력과 재생 키를 구분한다.
export function playbackKey(event, pointerControl = false) {
    if (event.defaultPrevented || event.isComposing || event.keyCode === 229 ||
        event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return null;
    const target = event.target;
    const input = target.localName === "input";
    const choice = target.localName === "select" || target.localName === "summary" ||
        (input && target.type === "checkbox");
    if (target.isContentEditable || target.closest('dialog,[role="textbox"]') ||
        target.localName === "textarea" || (input && !choice && target.type !== "range")) return null;
    const space = event.code === "Space" || event.key === " ";
    // Tab으로 접근한 폼 컨트롤은 기본 조작을 보존한다.
    if (choice && !pointerControl) return null;
    if (space) return event.repeat ? "consume" : "toggle";
    if (choice || input) return null;
    if (event.key === "ArrowLeft") return "back";
    if (event.key === "ArrowRight") return "forward";
    return null;
}

export function bindPlaybackKeys(controls) {
    let pointed = null;
    document.addEventListener("pointerdown", event => {
        pointed = event.target.closest("label")?.control ?? event.target.closest("input,select,summary");
    }, true);
    document.addEventListener("focusout", event => {
        if (event.target === pointed) pointed = null;
    });
    document.addEventListener("keydown", event => {
        if (event.key === "Tab") pointed = null;
        const command = playbackKey(event, pointed === event.target);
        if (!command) return;
        const button = controls[command === "consume" ? "toggle" : command];
        if (!button || button.disabled) return;
        event.preventDefault();
        if (command !== "consume") button.click();
    }, true);
}
