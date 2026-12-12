import { copyFile, cp, mkdir, readFile } from "node:fs/promises";
import { build } from "esbuild";

const target = process.env.FRETFLOW_WEB_BUILD_DIR || "dist";
await Promise.all(["vendor/ort", "vendor/pdf", "licenses", "models"].map(path => mkdir(target + "/" + path, {recursive:true})));
await Promise.all([
  copyFile("src/index.html", target + "/index.html"),
  copyFile("src/style.css", target + "/style.css"),
  copyFile("node_modules/@fontsource/noto-music/files/noto-music-music-400-normal.woff2", target + "/music.woff2"),
  copyFile("node_modules/@fontsource/noto-music/LICENSE", target + "/licenses/noto-music.txt"),
  copyFile("node_modules/lucide/LICENSE", target + "/licenses/lucide.txt"),
  copyFile("models/basic-pitch.onnx", target + "/models/basic-pitch.onnx"),
  cp("licenses", target + "/licenses", {recursive: true}),
  copyFile("node_modules/@coderline/alphatab/LICENSE", target + "/licenses/alphatab.txt"),
  copyFile("node_modules/pdfjs-dist/LICENSE", target + "/licenses/pdfjs.txt"),
  ...["pdf.min.mjs","pdf.worker.min.mjs"].map(name =>
    copyFile("node_modules/pdfjs-dist/build/" + name,target + "/vendor/pdf/" + name)),
  ...["cmaps","standard_fonts","wasm"].map(name =>
    cp("node_modules/pdfjs-dist/" + name,target + "/vendor/pdf/" + name,{
      recursive:true, filter: source=>!/ \d+\.[^/]+$/.test(source)
    })),
  copyFile("node_modules/@zip.js/zip.js/LICENSE", target + "/licenses/zip.js.txt"),
  ...["ort.wasm.min.mjs", "ort-wasm-simd-threaded.mjs", "ort-wasm-simd-threaded.wasm"].map(name =>
    copyFile("node_modules/onnxruntime-web/dist/" + name, target + "/vendor/ort/" + name)
  )
]);
await build({
  entryPoints: ["src/app.js", "src/audio-worker.js"],
  outdir: target,
  bundle: true,
  splitting: true,
  format: "esm",
  target: ["es2022"],
  external: ["./vendor/ort/ort.wasm.min.mjs","/vendor/pdf/pdf.min.mjs"],
  minify: true,
  define: { FRET_FLOW_VERSION: JSON.stringify(JSON.parse(await readFile("package.json", "utf8")).version) }
});

if (process.argv.includes("--desktop")) {
  await build({
    entryPoints:["transcribe-local.mjs"], outfile:target+"/transcribe-local.mjs",
    bundle:true, format:"esm", platform:"node", target:"node22",
    external:["./vendor/ort/ort.wasm.min.mjs"],
  });
}
