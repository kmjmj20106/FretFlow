import { copyFile, cp, mkdir, readFile } from "node:fs/promises";
import { build } from "esbuild";

const target = "dist";
await Promise.all(["vendor/ort", "licenses", "models"].map(path => mkdir(target + "/" + path, {recursive:true})));
await Promise.all([
  copyFile("src/index.html", target + "/index.html"),
  copyFile("src/style.css", target + "/style.css"),
  copyFile("models/basic-pitch.onnx", target + "/models/basic-pitch.onnx"),
  cp("licenses", target + "/licenses", {recursive: true}),
  copyFile("node_modules/@zip.js/zip.js/LICENSE", target + "/licenses/zip.js.txt"),
  ...["ort.wasm.min.mjs", "ort-wasm-simd-threaded.mjs", "ort-wasm-simd-threaded.wasm"].map(name =>
    copyFile("node_modules/onnxruntime-web/dist/" + name, target + "/vendor/ort/" + name)
  )
]);
await build({
  entryPoints: ["src/app.js", "src/audio-worker.js"],
  outdir: target,
  bundle: true,
  format: "esm",
  target: ["es2022"],
  external: ["./vendor/ort/ort.wasm.min.mjs"],
  minify: true,
  define: { FRET_FLOW_VERSION: JSON.stringify(JSON.parse(await readFile("package.json", "utf8")).version) }
});
