// Build bản web (GitHub Pages): chép nguyên thư mục public/ sang dist/.
// Game Đấu Trường Quả Cầu Anime là 1 file HTML tự chứa (public/dau-truong/index.html); trang gốc chỉ chuyển hướng tới đó.
// Sau bước này, scripts/build-dau-truong.mjs nạp thư viện supabase-js + cấu hình online vào dist/dau-truong.
import { cpSync, existsSync, rmSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const app = join(dirname(fileURLToPath(import.meta.url)), "../apps/game-client");
const out = join(app, "dist");
rmSync(out, { recursive: true, force: true });
cpSync(join(app, "public"), out, { recursive: true });
if (!existsSync(join(out, "dau-truong/index.html"))) throw new Error("Thiếu dist/dau-truong/index.html");
console.log("Đã build vào apps/game-client/dist");
