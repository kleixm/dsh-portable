#!/bin/sh
# =============================================================================
#  LAN 冒烟 —— 从**局域网地址**（不是环回）实测关键端点，模拟其他人的真实访问路径
#
#  ── 为什么需要它 ───────────────────────────────────────────────────────────
#  本项目踩过的坑几乎都在"LAN 访问"这条路径上（Host 信任围栏 403、loopback-only 门禁、
#  离线时联网端点等超时…），而环回测试**恰好都能通过**。所以验收必须走真实地址。
#
#  用法：  ./container/lan-smoke.sh [HOST] [PORT]
#          HOST 省略时自动取本机第一个非环回 IPv4；PORT 默认取 DSH_PORT 或 3080
#  退出码：0 = 全部通过；1 = 有 FAIL；2 = 用法/环境问题
# =============================================================================
set -eu

APP_ROOT="${APP_ROOT:-/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable}"
NODE="$APP_ROOT/runtime/node/bin/node"
[ -x "$NODE" ] || { echo "找不到 $NODE"; exit 2; }

HOST="${1:-}"
PORT="${2:-${DSH_PORT:-3080}}"
if [ -z "$HOST" ]; then
  HOST=$(ip -4 -o addr show scope global 2>/dev/null | awk 'NR==1{split($4,a,"/"); print a[1]}')
fi
[ -n "$HOST" ] || { echo "无法自动判定 LAN IP，请显式传：$0 192.168.1.8 $PORT"; exit 2; }

echo "[lan-smoke] 目标：http://$HOST:$PORT/（模拟其他人从 LAN 访问）"
"$NODE" - "http://$HOST:$PORT" <<'NODE_EOF'
const base = process.argv[2];
let fail = 0, warn = 0;
const ok   = (m) => console.log('  [ OK ] ' + m);
const bad  = (m) => { console.log('  [FAIL] ' + m); fail++; };
const warnf= (m) => { console.log('  [WARN] ' + m); warn++; };

const timed = async (url, opts = {}) => {
  const t = Date.now();
  const r = await fetch(url, { signal: AbortSignal.timeout(opts.timeoutMs || 15000), ...opts });
  const buf = Buffer.from(await r.arrayBuffer());
  return { ms: Date.now() - t, status: r.status, len: buf.length, headers: r.headers, text: () => buf.toString('utf8') };
};

(async () => {
  // ① 首页
  try {
    const r = await timed(base + '/');
    if (r.status === 200 && r.len > 10000) ok(`首页 200 / ${r.len} 字节 / ${r.ms}ms`);
    else bad(`首页异常：HTTP ${r.status} / ${r.len} 字节`);
    if (r.ms > 3000) warnf(`首页耗时 ${r.ms}ms（>3s）`);

    // ② 客户端 bundle（浏览器渲染必需）
    const refs = [...r.text().matchAll(/(?:src|href)="([^"]+)"/g)]
      .map((m) => m[1].replace(/&amp;/g, '&')).filter((u) => /plugins/.test(u));
    let total = 0, ms = 0;
    for (const u of refs) {
      const b = await timed(new URL(u, base + '/').href);
      total += b.len; ms += b.ms;
      if (b.status !== 200) bad(`bundle ${b.status}：${u.slice(0, 60)}`);
    }
    if (refs.length) ok(`客户端 bundle ${refs.length} 组 / ${(total / 1048576).toFixed(2)}MB / ${ms}ms`);

    // ③ 普通 API（宿主半补丁的探针：应 200 "null"）
    const api = await timed(base + '/api/changes.summary?sessionId=x&seq=1', { timeoutMs: 5000 });
    if (api.status === 200) ok(`/api/changes.summary → 200 ${api.text().slice(0, 12)}`);
    else bad(`/api/changes.summary → HTTP ${api.status}（应 200；404 说明宿主半补丁没生效）`);

    // ④ 离线短路（内网关键：不该再等 30s；>3s 视为回归）
    const reg = await timed(base + '/dsh-market/registry', { timeoutMs: 35000 });
    if (reg.ms > 3000) bad(`/dsh-market/registry 用 ${reg.ms}ms（离线短路应 <1s，检查补丁）`);
    else ok(`/dsh-market/registry → ${reg.status} / ${(reg.len / 1048576).toFixed(2)}MB / ${reg.ms}ms`);

    for (const p of ['/dsh-portable/engine-versions', '/dsh-portable/product-versions']) {
      const v = await timed(base + p, { timeoutMs: 10000 });
      if (v.ms > 3000) bad(`${p} 用 ${v.ms}ms（应 <1s 快速失败）`);
      else ok(`${p} → ${v.status} / ${v.ms}ms`);
    }

    // ⑤ SSE（首屏事件流：应立刻有响应头与首块）
    try {
      const t = Date.now();
      const res = await fetch(base + '/plugins/events', {
        headers: { Accept: 'text/event-stream' }, signal: AbortSignal.timeout(6000),
      });
      const reader = res.body.getReader();
      const { value } = await reader.read();
      reader.cancel().catch(() => {});
      if (res.status === 200 && value) ok(`SSE /plugins/events → 200，首块 ${value.length} 字节 / ${Date.now() - t}ms`);
      else bad(`SSE 异常：HTTP ${res.status}，首块 ${value ? value.length : 0} 字节`);
    } catch (e) { bad('SSE 读取失败：' + (e.name || e.message)); }

    // ⑥ VCP（raw-html）状态端点：装了才测
    try {
      const r2 = await fetch(base + '/dsh-raw-html-v2/get-state', { method: 'POST', signal: AbortSignal.timeout(5000) });
      if (r2.status === 405) warnf('/dsh-raw-html-v2/get-state → 405（通道没注册，检查补丁 #43）');
      else ok(`/dsh-raw-html-v2/get-state → ${r2.status}（通道已注册；400/415 = 缺少请求体，非故障）`);
    } catch { warnf('/dsh-raw-html-v2/get-state 探测失败（可能未装 raw-html）'); }

    console.log(`  ---- 结论：${fail ? fail + ' 项 FAIL' : '无 FAIL'}${warn ? ' / ' + warn + ' 项 WARN' : ''} ----`);
    process.exit(fail ? 1 : 0);
  } catch (e) {
    console.log('  [FAIL] 冒烟中断：' + (e.name || '') + ' ' + e.message);
    process.exit(1);
  }
})();
NODE_EOF
