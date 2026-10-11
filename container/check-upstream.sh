#!/bin/sh
# =============================================================================
#  查上游 DSH 内核版本 —— 「我们这套现在能升到哪」的一条命令
#
#  需要联网（在开发机上跑；目标机离线时本脚本会优雅降级并说明）。
#  用包内自带的 node 直接打 npm registry，不依赖 curl/npm/git。
#
#  用法：  ./container/check-upstream.sh
#  退出码：0 = 查到了（无论是否有新版本）；1 = 环境问题
# =============================================================================
set -eu

APP_ROOT="${APP_ROOT:-/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable}"
NODE="$APP_ROOT/runtime/node/bin/node"
[ -x "$NODE" ] || { echo "[upstream] 找不到可执行的 $NODE"; exit 1; }

LOCAL=$("$NODE" -e "process.stdout.write(require('$APP_ROOT/app/node_modules/@deepseek-ai/dsh/package.json').version)")
echo "[upstream] 本地内核：$LOCAL"
[ -f "$APP_ROOT/VERSION.json" ] && echo "[upstream] VERSION.json 记录：$("$NODE" -e "process.stdout.write(String(require('$APP_ROOT/VERSION.json').dshVersion))")"

"$NODE" - "$LOCAL" <<'NODE_EOF'
(async () => {
  const local = process.argv[2];
  let j;
  try {
    const ctl = AbortSignal.timeout ? AbortSignal.timeout(15000) : undefined;
    const r = await fetch("https://registry.npmjs.org/@deepseek-ai%2Fdsh", { signal: ctl });
    if (!r.ok) throw new Error("HTTP " + r.status);
    j = await r.json();
  } catch (e) {
    console.log(`[upstream] 取不到上游版本（${e.message}）—— 这台机器可能连不上 npm registry；`);
    console.log("[upstream] 请在能上网的开发机上跑本脚本，再把结论写进 PORTABLE-NOTES。");
    process.exit(0);
  }
  const latest = (j["dist-tags"] || {}).latest || "?";
  const times = j.time || {};
  const localTime = times[local] || "";
  const newer = Object.keys(j.versions || {})
    .filter((v) => v !== local && times[v] && (!localTime || String(times[v]) > String(localTime)))
    .sort((a, b) => String(times[a]).localeCompare(String(times[b])));

  console.log(`[upstream] npm latest ：${latest}`);
  if (!newer.length) { console.log("[upstream] 没有比本地更新的版本（本地已是最新）✓"); return; }
  console.log(`[upstream] 比本地新的版本共 ${newer.length} 个（按发布时间，最多列 15 个）：`);
  for (const v of newer.slice(0, 15)) {
    const kind = /alpha/.test(v) ? "alpha" : /rc/.test(v) ? "rc   " : "正式 ";
    console.log(`    ${v.padEnd(16)} ${String(times[v]).slice(0, 10)}  ${kind}`);
  }
  console.log("");
  console.log("[upstream] 升级提醒（务必先读）：");
  console.log("  · 0.1.7-alpha.1 起 Session 日志为 V4 —— 升级前必须备份 dsh-home，");
  console.log("    且**旧版本读不了已迁移的数据**（降级只能靠升级前的快照，用 container/snapshot.sh）。");
  console.log("  · 建议顺序：快照 → 隔离副本试升（不动在用实例）→ 复验插件 → 再正式重打整包。");
  console.log("  · 迁移项细节见官方 Release 页；离线环境请在本脚本输出后手工记录。");
})();
NODE_EOF
