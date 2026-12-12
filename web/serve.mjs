import { createReadStream } from "node:fs";
import { stat } from "node:fs/promises";
import { createServer } from "node:http";
import { resolve } from "node:path";

const types={html:"text/html; charset=utf-8",css:"text/css",js:"text/javascript",mjs:"text/javascript",wasm:"application/wasm",woff2:"font/woff2"};
const root=resolve("dist");
const server=createServer(async (req,res)=>{
  const path=new URL(req.url,"http://localhost").pathname;
  if(!/^\/[a-zA-Z0-9_./-]*$/.test(path)||path.split("/").includes("..")) return res.writeHead(404).end();
  const filename=resolve(root,"."+ (path==="/"||path==="/watch" ? "/index.html" : path));
  try {
    const info=await stat(filename);
    if(!info.isFile())return res.writeHead(404).end();
    const mime=types[filename.split(".").at(-1)];
    const isolation=path==="/watch"?{}:{"Cross-Origin-Opener-Policy":"same-origin","Cross-Origin-Embedder-Policy":"require-corp"};
    res.writeHead(200,{"Content-Type":mime??"application/octet-stream","Content-Length":info.size,...isolation});
    createReadStream(filename).pipe(res);
  } catch { res.writeHead(404).end(); }
});
server.listen(Number(process.env.FRETFLOW_WEB_PORT||4178),"127.0.0.1",()=>console.log(JSON.stringify(server.address())));
