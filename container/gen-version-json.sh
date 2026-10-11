#!/bin/sh
# =============================================================================
#  生成 VERSION.json —— 本交付物的「单一真相源」
#
#  ── 为什么需要它 ───────────────────────────────────────────────────────────
#  版本号与条数（内核版本 / 补丁条数 / 插件数 / 字体数 / pnpm 版本）此前散落在
#  Dockerfile、README-OFFLINE.txt、PORTABLE-NOTES.md 三处，全靠手工同步 ——
#  已经因此反复订正过三次（56→70→73→76）。这里把它们收敛成一份**自动生成**的
#  VERSION.json，再由 container/check-version-consistency.sh 强制文档与之核对，
#  并在 build-image.sh / pack-tree.sh 里作为硬门槛执行。
#
#  用法：  ./container/gen-version-json.sh
#  产物：  <APP_ROOT>/VERSION.json
# =============================================================================
set -eu

APP_ROOT="${APP_ROOT:-/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable}"
NODE="$APP_ROOT/runtime/node/bin/node"
[ -x "$NODE" ] || { echo "[version] 找不到可执行的 $NODE"; exit 1; }

# 补丁条数：跑一次**幂等**的本地补丁脚本，把它自报的四个计数（新打 / 已存在 / 失败 / 跳过）求和。
# （不解析脚本源码里数条目：那里有 optional 与条件 push，静态数不准。）
PATCHES=$(sh "$APP_ROOT/container/apply-local-patches.sh" 2>/dev/null \
  | tail -1 | sed -n 's/.*共 \([0-9][0-9]*\) 条.*/\1/p')
[ -n "${PATCHES:-}" ] || { echo "[version] 取补丁条数失败（apply-local-patches.sh 没报计数）"; exit 1; }

"$NODE" - "$APP_ROOT" "$PATCHES" <<'NODE_EOF'
const fs = require("fs"), path = require("path");
const APP_ROOT = process.argv[2];
const patches = Number(process.argv[3]);
const rd = (p) => JSON.parse(fs.readFileSync(p, "utf8"));

const prof = rd(path.join(APP_ROOT, "data/dsh-home/profiles/web/package.json"));
const dsh = rd(path.join(APP_ROOT, "app/node_modules/@deepseek-ai/dsh/package.json"));
const df = fs.readFileSync(path.join(APP_ROOT, "container/Dockerfile"), "utf8");

let fonts = 0;
try {
  const dir = path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/dsh-raw-html-v2/assets/fonts");
  fonts = fs.readdirSync(dir).filter((f) => f.endsWith(".woff2")).length;
} catch {}

const pnpm = (df.match(/pnpm@([0-9][0-9.]*)/) || [])[1] || "";
const base = (df.match(/^FROM (\S+)/m) || [])[1] || "";

const out = {
  product: "DSH-Portable",
  generatedAt: new Date().toISOString(),
  generatedAtLocal: new Date().toLocaleString("sv-SE"),
  dshVersion: dsh.version,
  nodeVersion: process.version,
  pnpmVersion: pnpm,
  baseImage: base,
  profile: "web",
  dependencies: Object.keys(prof.dependencies || {}).length,
  bundles: (((prof.dsh || {}).profile || {}).bundles || []).length,
  patches: patches,
  fonts: fonts,
  appRoot: APP_ROOT,
};

fs.writeFileSync(path.join(APP_ROOT, "VERSION.json"), JSON.stringify(out, null, 2) + "\n");
console.log("[version] 已写入 VERSION.json：");
for (const [k, v] of Object.entries(out)) console.log(`  ${k}: ${v}`);
NODE_EOF
