// Chạy thử tại máy: node scripts/dev-server.mjs → http://localhost:5173/dau-truong/
// Thêm ?mockroom vào địa chỉ để thử chơi với bạn giữa 2 tab (không cần máy chủ).
/* global process, URL */
import { createReadStream, existsSync, statSync } from "node:fs";
import { createServer } from "node:http";
import { dirname, extname, join, normalize } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "../apps/game-client/public");
const types = { ".html": "text/html; charset=utf-8", ".js": "text/javascript", ".json": "application/json", ".webmanifest": "application/manifest+json", ".svg": "image/svg+xml", ".png": "image/png" };
const port = Number(process.env.PORT) || 5173;
createServer((req, res) => {
  let p = normalize(decodeURIComponent(new URL(req.url, "http://x").pathname)).replace(/^(\.\.[/\\])+/, "");
  let f = join(root, p);
  if (existsSync(f) && statSync(f).isDirectory()) f = join(f, "index.html");
  // chạy tại máy không có cấu hình online → chỉ chơi với máy (bản Pages tự sinh file này khi build)
  if (p.endsWith("online-config.js") && !existsSync(f)) { res.writeHead(200, { "Content-Type": "text/javascript" }); res.end("window.ORB_ONLINE = null;\n"); return; }
  if (!f.startsWith(root) || !existsSync(f)) { res.writeHead(404); res.end("Không tìm thấy"); return; }
  res.writeHead(200, { "Content-Type": types[extname(f)] || "application/octet-stream" });
  createReadStream(f).pipe(res);
}).listen(port, () => console.log(`Đấu Trường: http://localhost:${port}/dau-truong/`));
