import { createServer } from "node:http";
const i = process.argv.indexOf("--port");
createServer((_, res) => { res.writeHead(200, { "content-type": "text/plain", "content-length": "5" }); res.end("hello"); })
  .listen(Number(process.argv[i + 1]), "127.0.0.1");
