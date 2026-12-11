const WATCH_HOSTS = new Set(["youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com"]);
const SHORT_HOSTS = new Set(["youtu.be", "www.youtu.be"]);
export const VIDEO_OFFSET_LIMIT = 600;
export const isVideoId = value => typeof value === "string" && /^[\w-]{11}$/.test(value);
export const watchURL = id => "https://www.youtube.com/watch?v=" + id;

export function parseVideoURL(value) {
  let url;
  try { url = new URL(value.trim()); } catch { return null; }
  if (!["https:", "http:"].includes(url.protocol) || url.username || url.password || url.port) return null;
  const [, kind, segment] = url.pathname.split("/");
  let id;
  if (SHORT_HOSTS.has(url.hostname)) id = kind;
  else if (WATCH_HOSTS.has(url.hostname)) {
    if (url.pathname === "/watch") id = url.searchParams.get("v");
    else if (["shorts", "live", "embed"].includes(kind)) id = segment;
  } else if (url.hostname === "www.youtube-nocookie.com" && kind === "embed") id = segment;
  if (!isVideoId(id)) return null;
  const time = url.searchParams.get("t") ?? url.searchParams.get("start") ?? "";
  const units = /^(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s)?$/.exec(time);
  const seconds = units ? Number(units[1] || 0) * 3600 + Number(units[2] || 0) * 60 + Number(units[3] || 0) : Number(time);
  return { id, start: Number.isSafeInteger(seconds) && seconds > 0 ? seconds : 0 };
}

let api;
function playerAPI() {
  if (globalThis.YT?.Player) return Promise.resolve(YT);
  if (api) return api;
  api = new Promise((resolve, reject) => {
    const script = document.createElement("script");
    const timer = setTimeout(fail, 12000);
    function fail() {
      clearTimeout(timer);
      script.remove();
      reject(new Error("YouTube 플레이어를 불러오지 못했어요."));
    }
    globalThis.onYouTubeIframeAPIReady = () => {
      clearTimeout(timer);
      resolve(YT);
    };
    script.src = "https://www.youtube.com/iframe_api";
    script.async = true;
    script.onerror = fail;
    document.head.append(script);
  }).catch(error => {
    api = null;
    throw error;
  });
  return api;
}

export async function mountVideo(host, id, handlers, signal) {
  const yt = await playerAPI();
  if (signal.aborted) return;
  const frame = document.createElement("iframe");
  const query = new URLSearchParams({enablejsapi: "1", origin: location.origin, playsinline: "1"});
  frame.title = "YouTube 동영상 플레이어";
  frame.referrerPolicy = "strict-origin-when-cross-origin";
  frame.allow = "autoplay; encrypted-media; picture-in-picture";
  frame.allowFullscreen = true;
  if (crossOriginIsolated) frame.credentialless = true;
  frame.src = "https://www.youtube.com/embed/" + id + "?" + query;
  host.replaceChildren(frame);
  let didReady = false;
  const timer = setTimeout(() => handlers.error("YouTube 플레이어가 응답하지 않아요."), 15000);
  const player = new yt.Player(frame, {
    events: {
      onReady(event) {
        didReady = true;
        clearTimeout(timer);
        handlers.ready(event.target);
      },
      onStateChange(event) { if (didReady) handlers.state(event.data); },
      onAutoplayBlocked() { handlers.blocked(); },
      onError(event) {
        clearTimeout(timer);
        handlers.error([100, 101, 150].includes(event.data)
          ? "이 영상은 이 화면에서 재생할 수 없어요."
          : "YouTube 재생에 문제가 생겼어요. YouTube에서 열어 확인할 수 있어요.");
      },
    },
  });
  signal.addEventListener("abort", () => {
    clearTimeout(timer);
    player.destroy();
  }, {once:true});
}
