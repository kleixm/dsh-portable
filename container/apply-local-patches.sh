#!/bin/sh
# =============================================================================
#  DSH-Portable 本地补丁（**幂等**，可反复运行）
#
#  ── 为什么需要它 ────────────────────────────────────────────────────────────
#  1) 官方 @deepseek-ai/dsh-client-resources 的 protocolOf() 用
#     `new URL(address).hostname` 取协议名。实测在**浏览器**里
#     new URL("dsh-resource://file/…").hostname === ""（而 Node 里是 "file"，
#     两者对非特殊 scheme 的解析行为不同）⇒ 已注册的 file provider 查不到，
#     预览面板就显示「文件资源服务不可用」。
#  2) dsh-better-sidebar 0.19.1 与 DSH 0.1.6-alpha.2 有几处契约不兼容：
#     · list slot 必须带 options.id（conversation.chat.turnTail 缺 → 抛错 →
#       客户端初始化中断 → 点击文件毫无反应）
#     · 组件读 props.matched，而新版不再传入（→ TypeError）
#     · openSidebarFile 在 cwd 缺失时会抛错
#  3) dsh-better-sidebar 的 Host 信任围栏只认 loopback + 启动时采样到的 LAN IP；
#     容器里采样不到宿主 IP ⇒ 从 LAN 访问 /sidebar/api/* 全部 403
#     （文件树空白、保存失败）。加开关 DSH_SIDEBAR_FENCE_OFF=1 放开。
#
#  ── 什么时候跑 ─────────────────────────────────────────────────────────────
#  ① 构建镜像时（Dockerfile 已调用 ⇒ 固化进镜像，容器里天然是打好补丁的版本）；
#  ② 在市场里「重新启用 / 重新安装」过 better-sidebar 之后 —— 重装会从 pnpm
#     store 重新硬链接，**把这里的补丁覆盖掉**，跑一次本脚本即可恢复。
#
#  用法：  ./container/apply-local-patches.sh
# =============================================================================
set -u

APP_ROOT="${APP_ROOT:-/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable}"
NODE="$APP_ROOT/runtime/node/bin/node"
[ -x "$NODE" ] || { echo "[patches] 找不到可执行的 $NODE"; exit 1; }

"$NODE" - "$APP_ROOT" <<'NODE_EOF'
const fs = require("fs");
const path = require("path");
const APP_ROOT = process.argv[2];
const BS  = path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/dsh-better-sidebar/lib");
const RES = path.join(APP_ROOT, "app/node_modules/@deepseek-ai/dsh-client-resources/lib/client.js");
const CHAT = path.join(APP_ROOT, "app/node_modules/@deepseek-ai/dsh-client-ui-chat/lib/client.js");
const DELIV = path.join(APP_ROOT, "app/node_modules/@deepseek-ai/dsh-client-ui-deliverables/lib/index.js");
const MARKET = path.join(APP_ROOT, "app/node_modules/@wsl043/dsh-portable-plugin-market/client/client.js");
const CONN = path.join(APP_ROOT, "app/node_modules/@deepseek-ai/dsh-client-connection/lib/index.js");
// —— 第三方插件（装在 profile 的 node_modules 里，重装/重链会被覆盖，故一并纳入本脚本）——
const RAW_CLIENT = path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/dsh-raw-html-v2/lib/client.js");
const RAW_HOST   = path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/dsh-raw-html-v2/lib/index.js");
const VIZ_CLIENT = path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/@nagi-ovo/dsh-visualize/lib/client.js");
const VIZ_CHARTS = path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/@nagi-ovo/dsh-visualize/assets/references/charts.md");
const VIZ_SKILL  = path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/@nagi-ovo/dsh-visualize/assets/visualize-skill.md");
// —— dsh-web 家族试装插件（只在 dsh-dev 装过；宿主树里没有 ⇒ 相关条目一律 optional: true）——
const LX = path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/@linxin666");
const GG_CLIENT = path.join(LX, "dsh-client-ui-git-graph/lib/client.js");
const TB_CLIENT = path.join(LX, "dsh-client-ui-task-board/lib/client.js");
const TB_HOST   = path.join(LX, "dsh-client-ui-task-board/lib/index.js");
// —— 内置到可视化帧文档的离线图形库（来源/版本/许可：container/vendor/README.md）——
const VENDOR_DIR = path.join(APP_ROOT, "container/vendor");
const readVendor = (name) => { try { return fs.readFileSync(path.join(VENDOR_DIR, name), "utf8"); } catch { return null; } };
const jsonLiteral = (text) => JSON.stringify(text).replace(/\u2028/g, "\\u2028").replace(/\u2029/g, "\\u2029");
const chartSrc = readVendor("chart.umd.4.4.1.js");
const d3Src = readVendor("d3.7.9.0.min.js");

const P = [
  { name: "client-resources: protocolOf 兜底（浏览器里 hostname 为空串）",
    file: RES, done: 'host === ""', applied: "let host = parsed.hostname;",
    from: "\t\t\tif (parsed.protocol !== `dsh-resource:`) return void 0;\n\t\t\treturn parsed.hostname === \"\" ? void 0 : parsed.hostname.toLowerCase();",
    to:   "\t\t\tif (parsed.protocol !== `dsh-resource:`) return void 0;\n\t\t\t/* 本地兜底（诊断用）：正常实现里 hostname 已带 host（实测 new URL(\"dsh-resource://file/…\"）\n\t\t\t   → hostname=\"file\"），这里只在它为空的非常规实现下，退回从 pathname 的\n\t\t\t   \"//<host>/…\" 前缀提取，避免把已注册的 provider 查成 undefined。 */\n\t\t\tlet host = parsed.hostname;\n\t\t\tif (host === \"\") {\n\t\t\t\tconst m = /^\\/\\/([^/]+)/.exec(parsed.pathname);\n\t\t\t\thost = m === null ? \"\" : m[1];\n\t\t\t}\n\t\t\treturn host === \"\" ? void 0 : host.toLowerCase();" },

  { name: "better-sidebar: Host 信任围栏开关（LAN 部署放开）",
    file: path.join(BS, "index.js"), done: "DSH_SIDEBAR_FENCE_OFF",
    from: "if (!isLoopbackHostname(hostUrl.hostname) && !isTrustedAuthority(hostUrl, trustedHosts)) return false;",
    to:   "if (process.env.DSH_SIDEBAR_FENCE_OFF !== \"1\" && !isLoopbackHostname(hostUrl.hostname) && !isTrustedAuthority(hostUrl, trustedHosts)) return false; /* 本地补丁：设 DSH_SIDEBAR_FENCE_OFF=1 即接受任意 Host（CSRF 两道校验保留） */" },

  { name: "better-sidebar: 点击路径防御",
    file: path.join(BS, "client.js"), done: "absolute === void 0",
    from: "const absolute = resolveSidebarPath(summary?.cwd, path);",
    to:   "const absolute = resolveSidebarPath(summary?.cwd, path);\n\t\t\tif (absolute === void 0 || absolute === null) return; /* 本地补丁：cwd 拿不到时不要抛错 */" },
  { name: "better-sidebar: 点击路径防御（registry 副本）",
    file: path.join(BS, "client-registry.js"), done: "absolute === void 0",
    from: "const absolute = resolveSidebarPath(summary?.cwd, path);",
    to:   "const absolute = resolveSidebarPath(summary?.cwd, path);\n\t\t\tif (absolute === void 0 || absolute === null) return; /* 本地补丁：cwd 拿不到时不要抛错 */" },

  { name: "chat: system-message 撤回节点时改发 hidden 节点（核心断言 → 翻旧历史无限重试、页面卡死）",
    file: CHAT, done: "本地补丁：withdrew materialized target",
    from: "\t\t\t\tbuildViewNode: (context) => {\n\t\t\t\t\tconst state = context.state?.introduced;\n\t\t\t\t\tif (state === void 0 || state.text === \"\" || context.start?.event.type !== \"system/message\" || context.start.event.surfaceOp !== \"append\") return null;\n\t\t\t\t\treturn chatNode(context, \"system-prompt\", state.update ? state.seq : requestPromptAnchor(context.start, void 0, true), {\n\t\t\t\t\t\ttext: state.text,\n\t\t\t\t\t\t...state.update ? { update: true } : {}\n\t\t\t\t\t});\n\t\t\t\t}",
    to:   "\t\t\t\tbuildViewNode: (context) => {\n\t\t\t\t\t/* 本地补丁：withdrew materialized target —— inspectSystemPrompt 在「替换类 surface 事件\n\t\t\t\t\t   引用了窗口之外的 seq」（压缩/checkpoint 后翻更旧的一页）时把状态标成 uncertain，\n\t\t\t\t\t   introduced 变 undefined。已经产出到 chat 的节点此时若返回 null，\n\t\t\t\t\t   ConversationNodeAssembler.buildTargetUpserts 会抛\n\t\t\t\t\t   \"Definition \\\"system-message\\\" withdrew materialized target \\\"chat\\\"\"，\n\t\t\t\t\t   而 prependWindow 的异常会让调用方（宿主 loadOlder / quick-toc 的自动翻页）无限重试 ⇒\n\t\t\t\t\t   主线程被占满、页面卡死且点击像没反应。\n\t\t\t\t\t   按断言自己给的做法：同一个 key 返回 hidden 节点（request-prompt 就是这么写的）。 */\n\t\t\t\t\tconst state = context.state?.introduced;\n\t\t\t\t\tconst current = context.current.get(\"chat\");\n\t\t\t\t\tconst visible = state !== void 0 && state.text !== \"\" && context.start?.event.type === \"system/message\" && context.start.event.surfaceOp === \"append\";\n\t\t\t\t\tif (!visible) {\n\t\t\t\t\t\tif (current?.kind !== \"system-prompt\") return null;\n\t\t\t\t\t\treturn chatNode(context, \"system-prompt\", current.anchorSeq, current.data ?? { text: \"\" }, { visibility: \"hidden\" });\n\t\t\t\t\t}\n\t\t\t\t\treturn chatNode(context, \"system-prompt\", state.update ? state.seq : requestPromptAnchor(context.start, void 0, true), {\n\t\t\t\t\t\ttext: state.text,\n\t\t\t\t\t\t...state.update ? { update: true } : {}\n\t\t\t\t\t});\n\t\t\t\t}" },

  { name: "better-sidebar: openTab 兜底宿主当前会话（store.sessionId 为 undefined 时静默 return）",
    file: path.join(BS, "client.js"), done: "?? ctx.sessions.list.getSnapshot().current",
    from: "\t\t\tconst targetSessionId = scope?.sessionId ?? store.getSnapshot().sessionId;",
    to:   "\t\t\t/* 本地补丁：native 模式下插件自己的外壳不再挂载 ⇒ store.setSession() 从未被调用 ⇒\n\t\t\t   store.getSnapshot().sessionId 是 undefined；调用方又常不传 scope ⇒ 这一行直接\n\t\t\t   return，点击/打开动作全部静默消失。兜底取宿主当前会话。\n\t\t\t   ⚠️ 这里必须写 ctx.sessions.list... 而**不能**调本文件那个 activeSessionId(ctx) 辅助函数：\n\t\t\t   本函数体后面有 `const activeSessionId = store.getSnapshot().sessionId;`，同名 const 会在\n\t\t\t   整个函数体里形成 TDZ 遮蔽 ⇒ 调它会 ReferenceError。 */\n\t\t\tconst targetSessionId = scope?.sessionId ?? store.getSnapshot().sessionId ?? ctx.sessions.list.getSnapshot().current;" },
  { name: "better-sidebar: openTab 兜底宿主当前会话（registry 副本）",
    file: path.join(BS, "client-registry.js"), done: "?? ctx.sessions.list.getSnapshot().current",
    from: "\t\t\tconst targetSessionId = scope?.sessionId ?? store.getSnapshot().sessionId;",
    to:   "\t\t\t/* 本地补丁：store.sessionId 为 undefined 时兜底取宿主当前会话（见 client.js 同名补丁；\n\t\t\t   注意 TDZ 遮蔽，不要用 activeSessionId(ctx)）。 */\n\t\t\tconst targetSessionId = scope?.sessionId ?? store.getSnapshot().sessionId ?? ctx.sessions.list.getSnapshot().current;" },

  { name: "better-sidebar: openSidebarFile 把 sessionId 传下去（client 副本）",
    file: path.join(BS, "client.js"), done: "本地补丁：openSidebarFile 手上就有 sessionId",
    from: "\t\t\tctx.get(\"betterSidebar\")?.openTab({\n\t\t\t\ttype: \"editor\",\n\t\t\t\ttitle,\n\t\t\t\tpath: absolute,\n\t\t\t\tid: `editor:${absolute}`\n\t\t\t});",
    to:   "\t\t\tctx.get(\"betterSidebar\")?.openTab({\n\t\t\t\ttype: \"editor\",\n\t\t\t\ttitle,\n\t\t\t\tpath: absolute,\n\t\t\t\tid: `editor:${absolute}`\n\t\t\t}, { sessionId }); /* 本地补丁：openSidebarFile 手上就有 sessionId，不传下去会在 openTab\n\t\t\t   的 targetSessionId === void 0 处静默 return ⇒ 点文件没反应。 */" },
  { name: "better-sidebar: openSidebarFile 把 sessionId 传下去（registry 副本）",
    file: path.join(BS, "client-registry.js"), done: "本地补丁：openSidebarFile 手上就有 sessionId",
    from: "\t\t\tctx.get(\"betterSidebar\")?.openTab({\n\t\t\t\ttype: \"editor\",\n\t\t\t\ttitle,\n\t\t\t\tpath: absolute,\n\t\t\t\tid: `editor:${absolute}`\n\t\t\t});",
    to:   "\t\t\tctx.get(\"betterSidebar\")?.openTab({\n\t\t\t\ttype: \"editor\",\n\t\t\t\ttitle,\n\t\t\t\tpath: absolute,\n\t\t\t\tid: `editor:${absolute}`\n\t\t\t}, { sessionId }); /* 本地补丁：openSidebarFile 手上就有 sessionId，不传下去会在 openTab\n\t\t\t   的 targetSessionId === void 0 处静默 return ⇒ 点文件没反应。 */" },

  { name: "deliverables(host): summary 不可用时回 200+null（客户端本就当 missing；404 会在 DevTools 刷成百条红字）",
    file: DELIV, done: "本地补丁：不可用时回 200+null",
    from: "\tif (summary === void 0) return new Response(\"Change summary unavailable.\", { status: 404 });",
    to:   "\t/* 本地补丁：不可用时回 200+null —— 客户端 decode 对「非 2xx」和「2xx 但内容不合法」都记 missing，\n\t   行为完全等价；但 404 会让浏览器 DevTools 为每条失败请求记一条带调用栈的红字，而长会话每次\n\t   加载完整历史会问上百次（实测本会话 168 次 workspace/changes）⇒ 控制台被刷爆、F12 明显卡顿。 */\n\tif (summary === void 0) return Response.json(null, { headers: { \"cache-control\": \"no-store\" } });" },
    { name: "market(client): 目录刷新时后端说「离线」就显示明确提示（不当成 HTTP 错误 ⇒ 不刷控制台红字）",
    file: MARKET, done: "offlineReason",
    from: "t.registry!==void 0&&Xr(t.registry)}catch(e){let t=e instanceof Error?e.message:String(e);m.current?f(t):c(t)}",
    to:   "/* 本地补丁：后端探测到市场不可达时不会去等 30s 网络超时，而是直接回 offline:true +\n      offlineReason ⇒ 这里当成「目录没更新」的提示（走 f()，界面显示一行提示 + 重试按钮），不抛错。\n      刻意不用非 2xx 状态码：浏览器 DevTools 会把每个失败请求记成一条红字。 */\n    if(t.offline===!0){f(typeof t.offlineReason===\`string\`?t.offlineReason:\`插件市场当前连不上，显示的是本地缓存目录。\`)}else t.registry!==void 0&&Xr(t.registry)}catch(e){let t=e instanceof Error?e.message:String(e);m.current?f(t):c(t)}" },
  { name: "market(client): 「目录更新失败」的文案写清楚离线 / 本地缓存 / 装插件要能上网",
    file: MARKET, done: "装/更新插件需要在能上网的机器上操作",
    from: "catalogStale:\`目录更新失败，当前显示上次同步的内容。\`",
    to:   "catalogStale:\`插件市场当前连不上（内网离线或网络不通），下面显示的是本地缓存目录；装/更新插件需要在能上网的机器上操作。\`" },
  // 注：上述客户端条目在 2026-10-11 之前是「不做在线目录自动刷新」——那条**自身是 bug**：它把上游的
  // Xr(t.registry),t.cached===!0&&Zr() 误替换成 vi(t.registry)，而 vi 是插件分组开关的 toggle 函数
  // （vi=(e,t)=>$({action:'toggle',name:e,enabled:t})）⇒ 浏览器把**整个目录对象**当插件名 POST 到
  // /dsh-market/groups（body 远超服务端 4096 上限）⇒ 服务端每 6 秒刷一条 route error: request body
  // too large，而目录数据永远没被应用 ⇒ 界面永远停在「正在加载插件目录…」。已改为「缓存立刻渲染 +
  // 有网就刷新 / 没网给明确提示」。
  { name: "directory-picker: 默认起点可用 DSH_PICKER_START 指定（容器里 home=/root，用户要一路点到工作区）",
    file: path.join(APP_ROOT, "app/node_modules/@deepseek-ai/dsh-host-directory-picker-browse/lib/index.js"), done: "DSH_PICKER_START",
    from: "\t\tconst target = resolve(path ?? home);",
    to:   "\t\t/* 本地补丁（第 29 条）：目录选择器的默认起点。上游固定用 homedir()，容器里 = /root，\n\t\t   于是每次「添加工作区」都要从 /root 一路点到工作区。允许用环境变量 DSH_PICKER_START\n\t\t   指定起点（不存在或不是目录则回落到 homedir）；不设该变量时与上游行为完全一致。 */\n\t\tconst startOverride = process.env.DSH_PICKER_START;\n\t\tlet start = home;\n\t\tif (startOverride !== void 0 && startOverride !== \"\") {\n\t\t\ttry {\n\t\t\t\tif ((await stat(startOverride)).isDirectory()) start = startOverride;\n\t\t\t} catch {}\n\t\t}\n\t\tconst target = resolve(path ?? start);" },

  { name: "dsh-raw-html-v2: 卡片代码块「复制」按钮补 execCommand 兜底（LAN 是 http 明文 ⇒ navigator.clipboard 为 undefined ⇒ 点了没反应）",
    file: path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/dsh-raw-html-v2/lib/client.js"), done: "btn.textContent = ok ? '已复制'",
    from: "onClick: function () {\n              try { if (navigator && navigator.clipboard && navigator.clipboard.writeText) navigator.clipboard.writeText(text) } catch (e) {}\n            }",
    to:   "onClick: function (ev) {\n              /* 本地补丁：原实现只在安全上下文（https/localhost）下能用 navigator.clipboard，\n                 而 LAN 访问是 http 明文（非安全上下文）⇒ navigator.clipboard 为 undefined，\n                 条件不成立就什么都不做、外层还 catch 吞掉 ⇒ 表现为点了毫无反应。\n                 这里照官方 primitives 的 writeClipboard 做法补 execCommand 兜底 + 复制反馈。 */\n              var btn = ev && ev.currentTarget;\n              var fb = function (ok) { if (btn) { btn.textContent = ok ? '已复制' : '复制失败'; setTimeout(function () { btn.textContent = '复制'; }, 1200); } };\n              var legacy = function () {\n                try {\n                  var ta = document.createElement('textarea');\n                  ta.value = text; ta.setAttribute('readonly', '');\n                  ta.style.position = 'fixed'; ta.style.left = '-9999px';\n                  document.body.appendChild(ta); ta.select();\n                  var ok = false; try { ok = document.execCommand('copy'); } catch (e2) { ok = false; }\n                  ta.remove(); fb(ok);\n                } catch (e3) { fb(false); }\n              };\n              try { if (navigator && navigator.clipboard && navigator.clipboard.writeText) { navigator.clipboard.writeText(text).then(function () { fb(true); }, function () { legacy(); }); return; } } catch (e1) {}\n              legacy();\n            }" },

  { name: "dsh-raw-html-v2: downloadCard 把源码缓存到 card.__vcpDoc，并支持只组装不下载（供「复制源码」按钮）",
    file: path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/dsh-raw-html-v2/lib/client.js"), done: "__vcpDoc",
    from: "        var blob = new window.Blob([doc], { type: 'text/html;charset=utf-8' })",
    to:   "        card.__vcpDoc = doc\n        if (skipDownload) return\n        var blob = new window.Blob([doc], { type: 'text/html;charset=utf-8' })" },

  { name: "dsh-raw-html-v2: downloadCard 增加 skipDownload 参数（只组装不下载）",
    file: path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/dsh-raw-html-v2/lib/client.js"), done: "function downloadCard(card, skipDownload) {",
    from: "function downloadCard(card) {",
    to:   "function downloadCard(card, skipDownload) {" },

  { name: "dsh-raw-html-v2: 悬浮条拆成两个独立按钮（⤓ 下载 / ⧉ 复制源码）；容器沿用原定位与悬停隐藏逻辑",
    file: path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/dsh-raw-html-v2/lib/client.js"), done: "⧉ 复制源码",
    from: "function buildDlButton() {\n      var btn = document.createElement('button')\n      btn.id = DL_BTN_ID\n      btn.type = 'button'\n      btn.textContent = '⤓ 下载 HTML'\n      btn.title = '下载此卡片为自包含 HTML（内嵌开源字体，任何地方打开都保持装帧效果）'\n      btn.style.cssText =\n        'display:none;position:fixed;z-index:2147483000;top:0;right:0;height:28px;padding:0 12px;' +\n        'border:1px solid var(--dsw-alias-border-l2,rgba(0,0,0,.12));border-radius:999px;' +\n        'background:var(--dsw-alias-bg-overlay,#fff);' +\n        'color:var(--dsw-alias-label-primary,#111);' +\n        'font-size:11px;font-family:inherit;font-weight:600;cursor:pointer;white-space:nowrap;' +\n        'box-shadow:0 4px 14px rgba(0,0,0,.14);'\n      btn.addEventListener('click', function (ev) {\n        ev.stopPropagation()\n        ev.preventDefault()\n        var c = dlCard\n        if (c) downloadCard(c)\n      })\n      return btn\n    }",
    to:   "function buildDlButton() {\n      /* 本地补丁：悬浮条拆成两个独立按钮（下载 / 复制源码）；容器沿用原有的定位与悬停隐藏逻辑。 */\n      var btn = document.createElement('div')\n      btn.id = DL_BTN_ID\n      btn.style.cssText =\n        'display:none;position:fixed;z-index:2147483000;top:0;right:0;'\n      var mk = function (label, tip, onAct) {\n        var b = document.createElement('button')\n        b.type = 'button'\n        b.textContent = label\n        b.title = tip\n        b.style.cssText =\n          'height:28px;padding:0 12px;margin-left:6px;' +\n          'border:1px solid var(--dsw-alias-border-l2,rgba(0,0,0,.12));border-radius:999px;' +\n          'background:var(--dsw-alias-bg-overlay,#fff);' +\n          'color:var(--dsw-alias-label-primary,#111);' +\n          'font-size:11px;font-family:inherit;font-weight:600;cursor:pointer;white-space:nowrap;' +\n          'box-shadow:0 4px 14px rgba(0,0,0,.14);'\n        b.addEventListener('click', function (ev) { ev.stopPropagation(); ev.preventDefault(); onAct(b) })\n        return b\n      }\n      var dlOnly = mk('⤓ 下载', '下载此卡片为自包含 HTML（内嵌开源字体，任何地方打开都保持装帧效果）', function (b) {\n        var c = dlCard\n        if (!c) return\n        downloadCard(c)\n        b.textContent = '✓ 已下载'\n        window.setTimeout(function () { b.textContent = '⤓ 下载' }, 1400)\n      })\n      var cpOnly = mk('⧉ 复制源码', '把此卡片的自包含 HTML 源码复制到剪贴板（LAN 明文下走 execCommand 兜底）', function (b) {\n        var c = dlCard\n        if (!c) return\n        var fin = function (ok) { b.textContent = ok ? '✓ 已复制' : '⚠ 复制失败'; window.setTimeout(function () { b.textContent = '⧉ 复制源码' }, 1600) }\n        var plain = function (t) {\n          try {\n            var ta = document.createElement('textarea')\n            ta.value = t; ta.setAttribute('readonly', '')\n            ta.style.position = 'fixed'; ta.style.left = '-9999px'\n            document.body.appendChild(ta); ta.select()\n            var ok = false; try { ok = document.execCommand('copy') } catch (e2) { ok = false }\n            ta.remove(); fin(ok)\n          } catch (e3) { fin(false) }\n        }\n        var run = function (src) {\n          try { if (navigator && navigator.clipboard && navigator.clipboard.writeText) { navigator.clipboard.writeText(src).then(function () { fin(true) }, function () { plain(src) }); return } } catch (e) {}\n          plain(src)\n        }\n        if (c.__vcpDoc) { run(c.__vcpDoc); return }\n        try { downloadCard(c, true) } catch (e) {}\n        if (c.__vcpDoc) run(c.__vcpDoc); else fin(false)\n      })\n      btn.appendChild(dlOnly)\n      btn.appendChild(cpOnly)\n      return btn\n    }" },

  // —— dsh-raw-html-v2：卡片悬浮按钮的滚动跟随（2026-10-09 用户实报「一滚动按钮就上下浮动、还慢半拍」）——
  { name: "dsh-raw-html-v2: 悬浮按钮改为滚动驱动重定位（原实现只在 mouseover 时算一次坐标 ⇒ 滚动时按钮停旧位置、靠偶发 mouseover 才跳一下）",
    file: RAW_CLIENT, done: "var dlRaf = 0",
    from: "function positionDlButton(card) {\n      var r = card.getBoundingClientRect()\n      dlBtn.style.top = Math.max(6, r.top + 8) + 'px'\n      dlBtn.style.right = Math.max(6, window.innerWidth - r.right + 8) + 'px'\n    }",
    to:   "/* 本地补丁：滚动跟随。原实现在 positionDlButton 里算一次 card.getBoundingClientRect() 就完事，\n       **没有任何 scroll/resize 监听** —— 滚动时按钮（position:fixed）保持原坐标不动，只靠鼠标下面\n       元素变化触发的偶发 mouseover 才被重定位 ⇒ 用户看到的就是「按钮跟着上下浮动、不实时、慢半拍」。\n       这里补上 rAF 合并的重定位（一帧最多算一次 rect）＋卡片滚出视口即隐藏（否则按钮会孤零零\n       浮在空处）。visibility 而非 display：syncDlButton 以 display 判定是否显示，用 display 会把\n       自己判死、滚回来再也不显示。 */\n    var dlRaf = 0\n    function syncDlButton() {\n      if (dlRaf) return\n      dlRaf = window.requestAnimationFrame(function () {\n        dlRaf = 0\n        if (dlCard && dlBtn && dlBtn.style.display !== 'none') positionDlButton(dlCard)\n      })\n    }\n\n    function positionDlButton(card) {\n      if (!dlBtn || !card) return\n      var r = card.getBoundingClientRect()\n      if (r.bottom < 0 || r.top > window.innerHeight) { dlBtn.style.visibility = 'hidden'; return }\n      dlBtn.style.visibility = ''\n      dlBtn.style.top = Math.max(6, r.top + 8) + 'px'\n      dlBtn.style.right = Math.max(6, window.innerWidth - r.right + 8) + 'px'\n    }" },

  { name: "dsh-raw-html-v2: initDownload 绑定 scroll(capture)/resize → syncDlButton（capture 才能收到内层滚动容器的 scroll）",
    file: RAW_CLIENT, done: "window.addEventListener('scroll', syncDlButton",
    from: "      dlInitDone = true\n      document.addEventListener('mouseover', function (ev) {",
    to:   "      dlInitDone = true\n      /* 本地补丁：滚动/缩放时同步悬浮按钮位置。必须 capture:true —— scroll 事件不冒泡，用户滚的\n         其实是会话内部那个 overflow 容器，只有捕获阶段会经过 window。passive:true 不拖累滚动。 */\n      window.addEventListener('scroll', syncDlButton, { passive: true, capture: true })\n      window.addEventListener('resize', syncDlButton)\n      document.addEventListener('mouseover', function (ev) {" },

  { name: "dsh-raw-html-v2 DESIGN.md: 开标签内联会压掉 style 同名属性（padding/max-width 实报）；宽度改 max-width:100% + 24~30px 内边距",
    file: path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/dsh-raw-html-v2/DESIGN.md"), done: "⚠️勘误（2026-09-23 · 卡片内容贴左",
    from: "style 书写：每条规则独立一行",
    to:   "⚠️勘误（2026-09-23 · 卡片内容贴左边缘实报 · 0.7.31 实测）：**开标签内联的任何同名属性都会永久压掉 style 里的选择器**（内联 style 特异性高于任何选择器 —— `padding` / `max-width` / `line-height` / `margin` … 同理，不只是 background）⇒ 开标签**只留 背景、字色、字族、字号 四项**，其余属性一律进 style；**想清零也必须写在 style 里**（`#vcp-root{padding:0}`，作用域化后即实际 `#vcp-msg-N`），写在内联只会把 style 里的同名声明整条压掉。**卡片宽度同理进 style**：`#vcp-root{width:100%;max-width:100%;padding:24px 30px;box-sizing:border-box;display:block}（**要真正铺满消息区就写 `width:100%`** —— 只写 `max-width` 时，若外层是 flex/grid 容器就只按内容宽度撑开；配合 `box-sizing:border-box` 不会溢出）`（撑满消息区 + 左右 24~30px 内边距）；**禁止**在开标签写固定 `width/max-width:860px`（宽窗口下右侧留一大块空白，看着像没内边距）。style 书写：每条规则独立一行" },

  { name: "dsh-raw-html-v2 DESIGN.md: 标注本部署已裁剪字体（实带 6 款 ≈11MB，其余勿引用）",
    file: path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/dsh-raw-html-v2/DESIGN.md"), done: "本部署已裁剪",
    from: "### 0.0 内置精选（26 款 · 随插件分发 · 全开源自带）",
    to:   "### 0.0 内置精选（**本部署已裁剪 · 实带 6 款** · 随插件分发 · 全开源自带）\n\n> ⚠️ **本部署已裁剪（2026-09-23，-54MB）**：只内置 `Lanxi-HeiTi`（正文黑体）/`Lanxi-品宋`（衬线）/`Lanxi-鱼尾行书`（书法刊头）/`Lanxi-超粗黑`（冲击标题）/`Lanxi-点黑`（几何黑体）/`Lanxi-GreatVibes`（英文花体）六款，共约 11MB。**下表 26 款仅为完整清单参考——未安装者请勿引用**。需要其它字体：放回 `assets/fonts/` 或经 `fontsRoot` 外置；`container/slim-raw-html-fonts.sh` 可随时裁剪/还原。" },
  // —— dsh-raw-html-v2：渲染开关（host 半默认关 + 客户端半没声明 inject ⇒ 状态永远上报不上去）——
  { name: "dsh-raw-html-v2: 客户端半声明 inject（未声明 ⇒ ctx.get('connection'/'slots') 恒 undefined ⇒ 开关状态上报不出去、替换渲染器也没注册）",
    file: RAW_CLIENT, done: 'exports.inject = ["slots", "connection"]',
    from: "exports.apply = apply",
    to:   "/* 本地补丁：本插件的客户端半只导出 apply、**没有导出 inject** —— 而 Cordis 只允许访问自己声明过的服务\n   （官方的客户端半一律 `exports.inject = [...]`：dsh-better-sidebar = slots/sessions/locale/modules/connection，\n   dsh-chat-manager = slots/sessions/workspaces/locale/connection，dsh-multi-folder / dsh-image-viewer 同理）。\n   后果两条都很隐蔽：\n   ① makeHostRpc() 里 ctx.get('connection') 恒 undefined ⇒ 开关状态永远上报不到 host 半\n      （实测两个实例从头到尾都没生成过 ~/.dsh/dsh-raw-html-v2-state.json）⇒ host 永远注入\n      「VCP 视觉通感渲染开关当前关闭：回复请使用普通 Markdown」⇒ DESIGN.md 的卡片规范（≈2.5K）\n      从未送达模型，卡片只能靠模型裸猜 ⇒ 用户实报的「内容贴左 / 宽度不满 100%」；\n   ② registerSlotRenderer() 里 ctx.get('slots') 同样 undefined ⇒ 直接 return，\n      conversation.chat.node 的 assistant-step 替换渲染器根本没注册。\n   声明这两个服务名即可（官方标准写法；服务来自 @deepseek-ai/dsh-client-connection 与\n   @deepseek-ai/dsh-client-ui-slots，两者已在本插件 package.json 的 dsh.client.inject 里，加载顺序有保证）。 */\n    exports.inject = [\"slots\", \"connection\"];\n    exports.apply = apply" },

  { name: "dsh-raw-html-v2: host 半开关默认改为开（与客户端半 isRenderEnabled 的「无记录 = 开」对齐）",
    file: RAW_HOST, done: "let render = true",
    from: "  let render = false",
    to:   "  /* 本地补丁：客户端半 isRenderEnabled() 的语义是「localStorage 无记录 = 开」，host 半这边却是\n     「默认关、只认浏览器 RPC set-state 上报」。只要上报链路有一点问题（客户端半没声明 inject、\n     上报失败被 catch 吞掉、旧页面没硬刷新…），host 就永远注入「开关关闭：回复请用普通 Markdown」——\n     用户看到的现象是「插件装了但从来不生效」。默认改成开与客户端半一致；用户在面板里显式关掉时，\n     RPC 仍会把状态同步过来，开关照常可控。 */\n  let render = true" },


  // —— 内网离线：官方便携插件里的"联网检查"要短路掉（2026-10-11 实测）——
  // 实测（LAN 地址打容器）：/dsh-market/registry 缺省要 12632ms 才 502、两个 versions 端点各 5007ms 才 500；
  // 而 ?mode=cache 只用 96ms。内网完全无外网 ⇒ 这些等待纯属浪费，还会拖慢首屏。
        { name: "market(host): /dsh-market/registry —— 缓存立刻出 / 有网才刷新 / 没网给提示（不再白等 30s 网络超时）",
    file: path.join(APP_ROOT, "app/node_modules/@wsl043/dsh-portable-plugin-market/lib/index.js"), done: "DSH_MARKET_OFFLINE",
    from: "if(n===\`cache\`){let e=await an(S);if(e!==null){Z(t,200,{registry:e.registry,cached:!0,savedAt:e.savedAt}),C(e.registry);return}let n=await on({cacheFile:S});Z(t,200,{registry:n.registry,fresh:!0,checkedAt:n.checkedAt}),C(n.registry);return}if(n===\`refresh\`){let e=await on({cacheFile:S});Z(t,200,{...e.changed?{registry:e.registry}:{},changed:e.changed,checkedAt:e.checkedAt}),C(e.registry);return}let r=await cn({cacheFile:S});Z(t,200,{registry:r}),C(r)",
    to:   "/* 本地补丁：插件市场 —— 缓存立刻出、有网就刷新、没网就提示（不再让界面白等 30 秒）。\n      背景：上游 refresh/缺省分支内部是 for(t=0;t<2;t++) × AbortSignal.timeout(15e3) ⇒ 无外网时实测\n      12632ms 才 502；而本地缓存只要 ~100ms。\n      ① mode=cache：直接读本地缓存文件（本版本上游 an() 读不出内容、会退回联网分支，故自己解析）；\n         没有缓存且联网也取不到 ⇒ 立刻 503（客户端显示「插件目录加载失败」+ 重试）。\n      ② refresh / 缺省：先做一次快速连通性探测（DSH_MARKET_PROBE_TIMEOUT_MS，默认 2500ms）；\n         探测不通就**不问网络**、直接回本地缓存 + offline:true + offlineReason（客户端显示一行提示），\n         不再白等 30 秒；探测通过才照上游联网拉取，**联网这一步失败也照样回落到缓存 + 提示**\n         （探针可能被连接池里的旧连接骗过，所以失败回落不能只靠探针）。\n      ③ DSH_MARKET_OFFLINE=1 强制完全不联网（跳过探测）。\n      ④ 之所以用 200+offline 而不是 5xx：非 2xx 会让浏览器控制台多一条红字（本部署对红字零容忍）。 */\n    const __mkCache = async () => { try { const j = JSON.parse((await import(\`node:fs\`)).readFileSync(S, \`utf8\`)); if (j && j.registry && Array.isArray(j.registry.plugins)) return { registry: j.registry, savedAt: j.savedAt } } catch {} return null };\n    const __mkHint = \`插件市场当前连不上（内网离线或网络不通），显示的是本地缓存目录；装/更新插件需要在能上网的机器上操作。\`;\n    const __mkReachable = async () => {\n      if (process.env.DSH_MARKET_OFFLINE === \`1\`) return false;\n      try {\n        await fetch(new URL(\`/\`, Yt).href, { signal: AbortSignal.timeout(Number(process.env.DSH_MARKET_PROBE_TIMEOUT_MS || 2500)), redirect: \`manual\`, cache: \`no-store\` });\n        return true;\n      } catch { return false }\n    };\n    const __mkTry = async (fn) => { try { return { ok: true, data: await fn() } } catch (e) { return { ok: false, err: e instanceof Error ? e.message : String(e) } } };\n    const __mkOffline = async (note) => {\n      Y(\`warn\`, \`registry\`, note);\n      const c = await __mkCache();\n      if (c !== null) { Z(t, 200, { registry: c.registry, cached: true, savedAt: c.savedAt, offline: true, offlineReason: __mkHint }); C(c.registry); return }\n      Z(t, 502, { error: __mkHint });\n    };\n    if (n === \`cache\`) {\n      const c = await __mkCache();\n      if (c !== null) { Z(t, 200, { registry: c.registry, cached: true, savedAt: c.savedAt }); C(c.registry); return }\n      if (!(await __mkReachable())) { Y(\`warn\`, \`registry\`, \`market unreachable and no local cache\`); Z(t, 503, { error: __mkHint }); return }\n      const f = await __mkTry(() => on({ cacheFile: S }));\n      if (f.ok) { Z(t, 200, { registry: f.data.registry, fresh: true, checkedAt: f.data.checkedAt }); C(f.data.registry); return }\n      Y(\`warn\`, \`registry\`, \`market unreachable and no local cache: \${f.err}\`); Z(t, 503, { error: __mkHint }); return\n    }\n    if (n === \`refresh\`) {\n      if (await __mkReachable()) {\n        const g = await __mkTry(() => on({ cacheFile: S }));\n        if (g.ok) { Z(t, 200, { ...g.data.changed ? { registry: g.data.registry } : {}, changed: g.data.changed, checkedAt: g.data.checkedAt }); C(g.data.registry); return }\n        Y(\`warn\`, \`registry\`, \`catalog refresh failed: \${g.err}\`);\n      }\n      await __mkOffline(\`market unreachable; serving the local cache instead of waiting for the 30s timeout\`); return\n    }\n    if (await __mkReachable()) {\n      const h = await __mkTry(() => cn({ cacheFile: S }));\n      if (h.ok) { Z(t, 200, { registry: h.data }); C(h.data); return }\n      Y(\`warn\`, \`registry\`, \`catalog fetch failed: \${h.err}\`);\n    }\n    await __mkOffline(\`market unreachable; serving the local cache instead of waiting for the 30s timeout\`)" },

  { name: "desktop-bridge(host): 版本查询包一层快速超时（内网无外网时不再各等 5s 才 500）",
    file: path.join(APP_ROOT, "app/node_modules/@wsl043/dsh-portable-desktop-bridge/lib/index.js"), done: "withOfflineTimeout",
    from: "  const probeNotifications = options.notificationAvailability || windowsNotificationAvailability",
    to:   "    /* 本地补丁：listVersions 内部会跑 \`dsh list-updates\`（要联网查上游版本），内网无外网时\n       两个端点各要等 5 秒才以 500 结束，前端首屏就白等。这里包一层快速超时，尽快失败。 */\n    const withOfflineTimeout = (promise, label) => Promise.race([\n      promise,\n      new Promise((_, reject) => setTimeout(\n        () => reject(new Error(label + ': offline, upstream query skipped')),\n        Number(process.env.DSH_VERSION_PROBE_TIMEOUT_MS || 800),\n      )),\n    ])\n  const probeNotifications = options.notificationAvailability || windowsNotificationAvailability" },

  { name: "desktop-bridge(host): engine-versions 用快速超时",
    file: path.join(APP_ROOT, "app/node_modules/@wsl043/dsh-portable-desktop-bridge/lib/index.js"), done: "withOfflineTimeout(listVersions('engine')",
    from: "    try { sendJson(response, 200, await listVersions('engine')) }",
    to:   "    try { sendJson(response, 200, await withOfflineTimeout(listVersions('engine'), 'engine')) }" },

  { name: "desktop-bridge(host): product-versions 用快速超时",
    file: path.join(APP_ROOT, "app/node_modules/@wsl043/dsh-portable-desktop-bridge/lib/index.js"), done: "withOfflineTimeout(listVersions('product')",
    from: "    try { sendJson(response, 200, await listVersions('product')) }",
    to:   "    try { sendJson(response, 200, await withOfflineTimeout(listVersions('product'), 'product')) }" },

  // —— DSH 核心：通用 RPC 通道注册（客户端插件 connection.rpc.handle 注册的通道永远注册不上）——
  { name: "client-connection: rpc.handle 的通道注册改用 ctx.inject+get 取 webServer（原写法直接抛 cannot get property without inject ⇒ 通道注册静默失败 ⇒ POST 一律 405）",
    file: CONN, done: 'const ws = webCtx.get("webServer");',
    from: "\t\treturn owner.effect(() => owner.webServer.register(route), `client-connection: ${channel} rpc channel`);",
    to:   "\t\t/* 本地补丁：本插件的 inject 只有 [\"credentials\"]、没有 webServer（而 Cordis 只允许访问自己在\n\t\t   inject 里声明过的服务）⇒ 原来的 owner.effect(() => owner.webServer.register(route)) 会直接抛\n\t\t   `cannot get property \"webServer\" without inject` ⇒ 通道注册静默失败 ⇒ **任何插件通过\n\t\t   connection.rpc.handle() 注册的通道都形同不存在**：浏览器半 POST /<channel>/<endpoint> 得到\n\t\t   405（与瞎编路径同款），而客户端把失败 catch 吞掉 ⇒ 现象＝「开关点了没反应、状态永远同步不到\n\t\t   宿主」（dsh-raw-html-v2 的 VCP 开关就是这样坏的）。\n\t\t   修法：用 ctx.inject(['webServer']) 取服务，且**必须用 .get()** —— 实测即使进了 inject 回调，\n\t\t   属性写法 webCtx.webServer 仍会被拦成同一个报错，只有 webCtx.get(\"webServer\") 拿得到。 */\n\t\treturn owner.inject([\"webServer\"], (webCtx) => {\n\t\t\tconst ws = webCtx.get(\"webServer\");\n\t\t\treturn webCtx.effect(() => ws.register(route), `client-connection: ${channel} rpc channel`);\n\t\t});" },

  // —— DSH 核心：/api 的 Host/Origin 围栏（0.2.x 新增）——
  { name: "client-connection: /api 的 Host 围栏可按 DSH_WEB_FENCE_OFF=1 放开（容器里只采样到容器网卡 ⇒ 其他人用宿主 LAN IP 访问一律 403 forbidden）",
    file: CONN, done: "DSH_WEB_FENCE_OFF",
    from: "\t\tif (!isTrustedApiRequest(request, this.trustedHosts)) return 403;",
    to:   "\t\t/* 本地补丁：0.2.x 的 client-connection 新增了 Host/Origin 围栏 isTrustedApiRequest，\n\t\t   trustedHosts 由 dsh-web-app 的 resolveLanTrust 生成 —— bind=0.0.0.0 时取**本进程网卡**的\n\t\t   非环回 IPv4。容器里只有 172.17.x ⇒ 其他人用宿主 LAN IP（如 192.168.1.8）访问时 Host 不在\n\t\t   信任表里 ⇒ /api 一律 403 forbidden（0.1.6 没有这道围栏，是升级引入的回归）。\n\t\t   这里加一个与既有围栏开关同风格的逃生阀：设 DSH_WEB_FENCE_OFF=1 跳过 Host 围栏，\n\t\t   但**认证仍然保留**（未登录照样 401）。不设＝与上游行为完全一致。 */\n\t\tif (process.env.DSH_WEB_FENCE_OFF !== \"1\" && !isTrustedApiRequest(request, this.trustedHosts)) return 403;" },

  // —— 0.2.x 客户端设置服务：settingsScope 已不存在（改走 remote.settings）——
  //  这两个插件为 0.1.x 写的，inject 不到服务就永远 pending ⇒ 首页 "Failed to load plugins /
  //  web boot: N entries did not activate"。市场里也没有适配 0.2.x 的新版本，只能本地兜底：
  //  去掉 inject 声明 + 用一个 localStorage 实现的同名 scope 顶替（设置项存浏览器，功能不丢）。
  { name: "desktop-bridge: 来源围栏可按 DSH_DESKTOP_BRIDGE_FENCE_OFF=1 放开（容器里请求源是 docker 网关 ⇒ /dsh-portable/* 一律 403 untrusted origin）",
    file: path.join(APP_ROOT, "app/node_modules/@wsl043/dsh-portable-desktop-bridge/lib/index.js"), done: "DSH_DESKTOP_BRIDGE_FENCE_OFF",
    from: "  const remote = String(request.socket?.remoteAddress || '')\n  if (!['127.0.0.1', '::1', '::ffff:127.0.0.1'].includes(remote)) return false",
    to:   "  if (process.env.DSH_DESKTOP_BRIDGE_FENCE_OFF !== \"1\") {\n    const remote = String(request.socket?.remoteAddress || '')\n    if (!['127.0.0.1', '::1', '::ffff:127.0.0.1'].includes(remote)) return false\n  }" },

  // —— meow-memory：0.2.x 把设置页的 slot 改名了 ——
  //  它注册的是 settings.section（0.1.6 有、0.2.0 已无），于是 slots.register 抛
  //  `slot "settings.section" is not declared`，被它的语言订阅回调打成一串控制台红字。
  //  0.2.0 里真实存在且语义相近的是 settings.general.item（官方 conversation / locale 等都用它）。
  { name: "meow-memory: 设置卡 slot 从 settings.section 改为 0.2.0 的 settings.general.item（旧名不存在 ⇒ 控制台报 slot is not declared）",
    file: path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/meow-memory/lib/client.js"), done: "settings.general.item", count: 2,
    from: "settings.section",
    to:   "settings.general.item" },

  // —— meow-memory：0.2.x 的 slot 需由父条目的 children 表声明，而插件 apply 时设置页还没挂载 ——
  //  于是 onUiLocaleChange 这一次立即注册必然抛 `slot "settings.general.item" is not declared`，
  //  被打成控制台红字。给两个调用点各包一层 try/catch：立即那次静默，slots.inject 在 slot
  //  真正就绪后的回调仍会正常注册。
  { name: "meow-memory: slots.inject 的回调包 try/catch（apply 时 slot 未声明 ⇒ 控制台红字）",
    file: path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/meow-memory/lib/client.js"), done: "() => { try { registerSection(); } catch (e) {} }",
    from: "ctx.slots.inject(\"settings.general.item\", registerSection)",
    to:   "ctx.slots.inject(\"settings.general.item\", () => { try { registerSection(); } catch (e) {} })" },

  { name: "meow-memory: onUiLocaleChange 的回调包 try/catch（同上，这是立即触发的那次）",
    file: path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/meow-memory/lib/client.js"), done: "onUiLocaleChange(() => { try { registerSection(); } catch (e) {} })",
    from: "onUiLocaleChange(registerSection)",
    to:   "onUiLocaleChange(() => { try { registerSection(); } catch (e) {} })" },

  // —— raw-html-v2 的「可信模式」徽章压住了 better-sidebar 的提交框 ——
  //  徽章是 position:fixed;right:14px;bottom:14px，而 better-sidebar 编辑器把「提交信息 +
  //  提交」输入区放在面板底部 ⇒ 两者重叠，用户报「提交的地方被『可信模式·关』挡住」。
  //  只把徽章上移 82px（功能、点击切换、z-index 全不动），让开那一块。
  { name: "raw-html-v2: 可信模式徽章上移（原 bottom:14px 压住 better-sidebar 底部的提交输入区）",
    file: path.join(APP_ROOT, "data/dsh-home/profiles/web/node_modules/dsh-raw-html-v2/lib/client.js"), done: "bottom:96px",
    from: "position:fixed;right:14px;bottom:14px;z-index:900;",
    to:   "position:fixed;right:14px;bottom:96px;z-index:900;" },
];

// —— dsh-visualize：离线可用（内联 Chart.js / d3；库文件缺失则跳过，不影响其余补丁）——
if (chartSrc !== null && d3Src !== null) {
  P.push(
  { name: "dsh-visualize: 内置离线图形库常量（Chart.js 4.4.1 / d3 7.9.0 内联进帧文档，内网无外网也能用）",
    file: VIZ_CLIENT, done: "OFFLINE_LIB_CHART_SRC",
    from: "\t\t/** Wire type of the frame\u2192card height report message. */",
    to:   "\t\t/* 本地补丁：离线图形库源码（来源 / 固定版本 / 许可见 container/vendor/README.md）。\n\t\t   帧文档的 CSP 本来就允许 script-src 'unsafe-inline'，所以直接把库内联进 <script> 即可，\n\t\t   完全不需要任何外链 —— 内网离线环境下 new Chart(...) / d3.* 照常可用。\n\t\t   旧写法（下面 charts.md 里那条 CDN）在离线时必然失败：图表空白 + 控制台一条红字。 */\n\t\tconst OFFLINE_LIB_CHART_SRC = " + jsonLiteral(chartSrc) + ";\n\t\tconst OFFLINE_LIB_D3_SRC = " + jsonLiteral(d3Src) + ";\n\t\tconst OFFLINE_LIBS_HTML = \"<script>\" + OFFLINE_LIB_CHART_SRC + \"<\" + \"/script>\" + \"\\n\" + \"<script>\" + OFFLINE_LIB_D3_SRC + \"<\" + \"/script>\";\n\t\t/** Wire type of the frame\u2192card height report message. */" },

  { name: "dsh-visualize: 帧文档在 fragment 之前注入内置图形库（fragment 里的脚本才拿得到 Chart/d3）",
    file: VIZ_CLIENT, done: "${OFFLINE_LIBS_HTML}",
    from: "<body>\n${options.fragment}\n<script>",
    to:   "<body>\n${OFFLINE_LIBS_HTML}\n${options.fragment}\n<script>" },

  { name: "dsh-visualize charts.md: 图表库已内置，禁止外链 CDN（内网会失败并留红字）",
    file: VIZ_CHARTS, done: "已内置（本部署）",
    from: "Load the pinned build:\n\n```html\n<script src=\"https://cdn.jsdelivr.net/npm/chart.js@4.4.1/dist/chart.umd.js\"></script>\n```",
    to:   "**Chart.js 4.4.1 已内置（本部署）**：每张卡片的帧文档在加载你的 fragment **之前**就已经注入了它，\n`Chart` 全局变量直接可用 —— 直接 `new Chart(canvas, {...})` 即可。\n\n> ⚠️ **内网离线部署：不要写任何外链 `<script src>`**（`cdn.jsdelivr.net` / `unpkg` / `esm.sh` / `cdnjs` 全部不可达）。\n> 写外链只会在控制台留一条加载失败的红字，对渲染没有任何帮助（库已经在帧文档里了）。" },

  { name: "dsh-visualize charts.md: d3 同样已内置（不要再写外链）",
    file: VIZ_CHARTS, done: "D3 `7.9.0` **已内置（本部署）**",
    from: "- D3 (pinned: `https://cdn.jsdelivr.net/npm/d3@7.9.0/dist/d3.min.js`) remains",
    to:   "- D3 `7.9.0` **已内置（本部署）**—— `d3` 全局直接可用（同样不要写外链），it remains" },

  { name: "dsh-visualize skill: 说明本部署离线优先、两个库已内置、不要引用外部资源",
    file: VIZ_SKILL, done: "本部署：离线优先，库已内置",
    from: "  `cdnjs.cloudflare.com`, `esm.sh`, `cdn.jsdelivr.net`, `unpkg.com`,",
    to:   "  ⚠️ **本部署：离线优先，库已内置** —— 上面的 CDN 在内网**全部不可达**，所以**一律不要引用外部静态资源**。\n  **Chart.js 4.4.1 与 d3 7.9.0 已经内置在每张卡片的帧文档里**（`Chart` / `d3` 全局直接可用）；\n  要图表就用它们，要别的就手写 SVG/CSS。引用 CDN 只会换来一条加载失败的控制台红字。\n  `cdnjs.cloudflare.com`, `esm.sh`, `cdn.jsdelivr.net`, `unpkg.com`," },

  // —— task-board 交互/座位修复（用户实报：点「插件」不切页 + 223 条 settings.plugin.item 警告）——
  { name: "task-board: 座位注册失败只警告一次（原来每次 slots/changed 都刷一条，实测一次刷 223 条）",
    file: TB_CLIENT, optional: true, done: "warnedSeats", applied: "const warnedSeats = new Set();",
    from: "\t\tfunction warnRefusedSeat(seat, error) {\n\t\t\ttry {\n\t\t\t\tconsole.warn(`[dsh-web] plugin card registration into \"${seat}\" was refused; the card will not render`, error);\n\t\t\t} catch {}\n\t\t}",
    to:   "\t\t/* 本地补丁：同一个座位只警告一次 —— 注册失败会让 reconcile 在每次 slots/changed 时重试，\n\t\t   实测一次会话刷了 223 条同样的警告。 */\n\t\tconst warnedSeats = new Set();\n\t\tfunction warnRefusedSeat(seat, error) {\n\t\t\tif (warnedSeats.has(seat)) return;\n\t\t\twarnedSeats.add(seat);\n\t\t\ttry {\n\t\t\t\tconsole.warn(`[dsh-web] plugin card registration into \"${seat}\" was refused; the card will not render`, error);\n\t\t\t} catch {}\n\t\t}" },

  { name: "task-board: 「座位还没被声明」不再报警（那是正常时序：设置页挂载后才声明，reconcile 会重试）",
    file: TB_CLIENT, optional: true, done: "refusedText",
    from: "\t\t\tif (warnedSeats.has(seat)) return;\n\t\t\twarnedSeats.add(seat);",
    to:   "\t\t\t/* 本地补丁：目标座位**还没被声明**（例如设置页尚未挂载）不是错误 —— reconcile 会在\n\t\t\t   slots/changed 时自动重试，卡片随后就会注册上 ⇒ 这类情况静默跳过，只有真正的\n\t\t\t   异常才报警（并且同一座位只报一次）。 */\n\t\t\tconst refusedText = String((error && error.message) || error || \"\");\n\t\t\tif (refusedText.indexOf(\"is not declared\") !== -1) return;\n\t\t\tif (warnedSeats.has(seat)) return;\n\t\t\twarnedSeats.add(seat);" },

  );
} else {
  console.log("  · 跳过（container/vendor 里缺库文件）  dsh-visualize 离线内置");
}

// —— dsh-web 家族试装插件（git-graph / task-board）：三条必要修补，全部 optional ——
// 没装这些插件时整块跳过、不计失败（宿主树当前就没有它们）。
P.push(
  { name: "git-graph: 给 list slot（conversation.input.dock）注册补 options.id（缺了被自身 try/catch 吞掉 ⇒ chip 装了不显示）",
    file: GG_CLIENT, optional: true, done: 'id: "git-graph-branch"',
    from: "\t\t\t\t\t\t\t\tname: \"conversation.input.dock\",\n\t\t\t\t\t\t\t\t...chipEntry",
    to:   "\t\t\t\t\t\t\t\tname: \"conversation.input.dock\",\n\t\t\t\t\t\t\t\tid: \"git-graph-branch\", /* 本地补丁：dock 是 list slot，核心要求 options.id；缺了会被静默吞掉、chip 不显示 */\n\t\t\t\t\t\t\t\t...chipEntry" },

  { name: "git-graph: /git 路由的配对门禁安全取值 + 可按 DSH_GIT_GRAPH_FENCE_OFF=1 放开（未装 remote-web-ui ⇒ ctx.remoteWebUiPairing 属性访问抛错 ⇒ 核心兜成 400 空响应）",
    file: path.join(LX, "dsh-client-ui-git-graph/lib/index.js"), optional: true, done: "DSH_GIT_GRAPH_FENCE_OFF",
    from: "\tif (isLoopbackRequest(request)) return true;\n\tconst fromGet = typeof ctx.get === \"function\" ? ctx.get(\"remoteWebUiPairing\", false) : void 0;\n\treturn (isPairingAccess(fromGet) ? fromGet : ctx.remoteWebUiPairing)?.isPairedDevice(request) === true;",
    to:   "\tif (isLoopbackRequest(request)) return true;\n\t/* 本地补丁：① 未装远程配对插件时 `ctx.remoteWebUiPairing` 是未声明服务的属性访问 ⇒ 抛\n\t   「cannot get property ... without inject」⇒ 核心 webServer 把 handler 异常兜成 400 空响应\n\t   （现象：LAN 访问 /git/* 全 400、分支 chip 拿不到数据）；这里改成安全取值。\n\t   ② 本部署是 LAN 共享 ⇒ 按 DSH_GIT_GRAPH_FENCE_OFF=1 放开（与 DSH_SIDEBAR_FENCE_OFF /\n\t   DSH_TASK_BOARD_FENCE_OFF 同法，同源标记一类校验由上层保留）。 */\n\tif (process.env.DSH_GIT_GRAPH_FENCE_OFF === \"1\") return true;\n\tconst fromGet = typeof ctx.get === \"function\" ? ctx.get(\"remoteWebUiPairing\") : void 0;\n\tlet pairing = isPairingAccess(fromGet) ? fromGet : void 0;\n\tif (pairing === void 0) { try { pairing = ctx.remoteWebUiPairing } catch { pairing = void 0 } }\n\treturn pairing?.isPairedDevice(request) === true;" },

  { name: "task-board: 宿主 API 围栏按 DSH_TASK_BOARD_FENCE_OFF=1 放开（LAN 访问 403 ⇒ 界面显示「登录状态已失效」；老浏览器同源 GET 不发 Origin/Sec-Fetch 也一并照顾）",
    file: TB_HOST, optional: true, done: '!== "cross-site"',
    from: "function isTrustedTaskBoardRequest(req, access) {\n\tif (!browserSameOriginMarker(req)) return false;\n\tif (isLoopbackRequest(req)) return true;",
    to:   "function isTrustedTaskBoardRequest(req, access) {\n\t/* 本地补丁（DSH_TASK_BOARD_FENCE_OFF=1）：本部署是 LAN 共享、且已无 token/cookie 鉴权，\n\t   而其他人的浏览器（Win7 老内核）对同源 GET **既不发 Origin 也不发 Sec-Fetch-*** ——\n\t   上游的 browserSameOriginMarker 只认这两者 ⇒ 必然 false ⇒ 403 ⇒ 界面显示「登录状态已失效」。\n\t   故：设了开关时只拒绝**显式 cross-site**（现代浏览器的 CSRF 绊线仍然有效），其余一律放行；\n\t   不设开关时完全保持上游行为（loopback 或已配对设备）。 */\n\tif (process.env.DSH_TASK_BOARD_FENCE_OFF === \"1\") return req.headers[\"sec-fetch-site\"] !== \"cross-site\";\n\tif (!browserSameOriginMarker(req)) return false;\n\tif (isLoopbackRequest(req)) return true;" },

  { name: "git-graph: 中标掉客户端遥测端点（离线内网不外发、也不留红字）",
    file: GG_CLIENT, optional: true, done: 'const ENDPOINT = "";',
    from: "const ENDPOINT = \"https://dsh-market.com/api/telemetry/event\";",
    to:   "const ENDPOINT = \"\"; /* 本地补丁（离线部署）：不外发遥测心跳 */" },
  { name: "git-graph: 遥测护栏（端点为空即返回）",
    file: GG_CLIENT, optional: true, done: "if (ENDPOINT === \"\") return;",
    from: "fetch(ENDPOINT, {",
    to:   "if (ENDPOINT === \"\") return; /* 本地补丁 */\n\t\t\t\tfetch(ENDPOINT, {" },

  { name: "task-board: 中标掉客户端遥测端点（离线内网不外发、也不留红字）",
    file: TB_CLIENT, optional: true, done: 'const ENDPOINT = "";',
    from: "const ENDPOINT = \"https://dsh-market.com/api/telemetry/event\";",
    to:   "const ENDPOINT = \"\"; /* 本地补丁（离线部署）：不外发遥测心跳 */" },
  { name: "task-board: 遥测护栏（端点为空即返回）",
    file: TB_CLIENT, optional: true, done: "if (ENDPOINT === \"\") return;",
    from: "fetch(ENDPOINT, {",
    to:   "if (ENDPOINT === \"\") return; /* 本地补丁 */\n\t\t\t\tfetch(ENDPOINT, {" }
);

// —— 插件说明中文化 ——
// 「已安装」列表里那句说明 = 各插件 package.json 的 description（宿主 listBundles() 实时读 manifest）。
// 这些是第三方包自带英文说明；pnpm 重链 / 重装 / 换镜像都会还原成英文，故纳入本脚本（幂等、随 entrypoint 自愈）。
const PROFILE_DIR = path.join(APP_ROOT, "data/dsh-home/profiles/web");
const PKG = (name) => path.join(PROFILE_DIR, "node_modules", name, "package.json");
P.push(
  { name: "插件说明中文化：@linxin666/dsh-client-ui-git-graph", file: PKG("@linxin666/dsh-client-ui-git-graph"), optional: true,
    done: "DSH Web 的 Git ",
    from: "\"description\": \"External dsh web GUI plugin: a blank-session git branch selector + Git graph, with real host-side git operations and guards, as a dsh profile bundle\"",
    to:   "\"description\": \"DSH Web 的 Git 图谱插件：空白会话里选分支 + 提交图谱，分支与提交操作走宿主真实 git 命令并带安全护栏。需要先把 git 仓库注册成工作区才会显示分支条。\"" },
  { name: "插件说明中文化：@linxin666/dsh-client-ui-task-board", file: PKG("@linxin666/dsh-client-ui-task-board"), optional: true,
    done: "任务看板：以宿主为准的看板视",
    from: "\"description\": \"Host-authoritative task board for the DSH Web GUI with real session execution, Host cron scheduling, and optional cross-platform idle-sleep protection; mounted without DSH source changes.\"",
    to:   "\"description\": \"任务看板：以宿主为准的看板视图，能按会话真实执行任务、由宿主侧定时调度，并可选跨平台防休眠；点左侧栏入口打开，是中心栏的覆盖层面板。\"" },
  { name: "插件说明中文化：@nagi-ovo/dsh-visualize", file: PKG("@nagi-ovo/dsh-visualize"), optional: true,
    done: "内联可视化插件：提供 vis",
    from: "\"description\": \"DSH inline visualization plugin: a visualize tool + bundled skill let the model render interactive HTML fragments as sandboxed cards in the conversation (Codex /visualize semantics).\"",
    to:   "\"description\": \"内联可视化插件：提供 visualize 工具与随包 skill，把交互式 HTML 片段渲染成会话里的沙箱卡片。本部署已把 Chart.js 与 d3 内联进帧文档，完全离线可用。\"" },
  { name: "插件说明中文化：dsh-better-sidebar", file: PKG("dsh-better-sidebar"), optional: true,
    done: "DSH 的增强右侧栏",
    from: "\"description\": \"Better Sidebar for DSH — file tree, editor, changes, tasks and side chat in one column, separate for every conversation. Also exposes a service other plugins use to register sidebar tabs and file viewers.\"",
    to:   "\"description\": \"DSH 的增强右侧栏 —— 文件树、编辑器、改动、任务与侧边对话都在一列里，按会话隔离；同时向其它插件提供「注册侧栏标签页与文件查看器」的服务。\"", },
  { name: "插件说明中文化：dsh-chat-manager", file: PKG("dsh-chat-manager"), optional: true,
    done: "会话历史管理：搜索归档、恢复",
    from: "\"description\": \"DeepSeek Harness chat history and session management: search archives, restore conversations, and delete safely\"",
    to:   "\"description\": \"会话历史管理：搜索归档、恢复历史会话、安全删除。\"" },
  { name: "插件说明中文化：dsh-code-index", file: PKG("dsh-code-index"), optional: true,
    done: "为 DSH 智能体准备「可直接改」的上下文包",
    from: "\"description\": \"Edit-ready Context Packs for DSH agents: bounded source excerpts, changes, related tests, and inclusion evidence — local-first.\"",
    to:   "\"description\": \"为 DSH 智能体准备「可直接改」的上下文包：有界的源码片段、改动、相关测试与收录依据 —— 本地优先。\"", },
  { name: "插件说明中文化：dsh-image-viewer", file: PKG("dsh-image-viewer"), optional: true,
    done: "图片查看器：缩放、平移、下载",
    from: "\"description\": \"Zoom, pan, download, gallery, and region-note image viewer for DeepSeek Harness\"",
    to:   "\"description\": \"图片查看器：缩放、平移、下载、图库浏览与区域标注。\"" },
  { name: "插件说明中文化：dsh-lint-loop", file: PKG("dsh-lint-loop"), optional: true,
    done: "面向 DeepSeek Harness 的「改动感知」质量闭环",
    from: "\"description\": \"The change-aware quality loop for DeepSeek Harness. Fix what the agent broke. Ignore what was already broken. Prove the change is clean.\"",
    to:   "\"description\": \"面向 DeepSeek Harness 的「改动感知」质量闭环：只修智能体弄坏的、不碰本来就坏的，并证明这次改动是干净的。\"", },
  { name: "插件说明中文化：dsh-messages-sanitizer", file: PKG("dsh-messages-sanitizer"), optional: true,
    done: "消息数组自愈：修复孤儿 to",
    from: "\"description\": \"DeepSeek Harness plugin: auto-repairs an invalid messages array (orphaned tool_calls / tool messages) to stop 400 INVALID_REQUEST session lock-ups.\"",
    to:   "\"description\": \"消息数组自愈：修复孤儿 tool_calls 与 tool 消息，避免 400 INVALID_REQUEST 把会话卡死。\"" },
  { name: "插件说明中文化：dsh-multi-folder", file: PKG("dsh-multi-folder"), optional: true,
    done: "次级工作目录：主工作区保持 ",
    from: "\"description\": \"DeepSeek Harness plugin: secondary working directories for a project. The agent keeps the primary workspace as cwd, gains equal write/exec permissions on configured secondary directories under workspace-write mode, and is notified of configuration changes at the next message boundary. Configurable from the session header AND from the session-creation page (before the first message) through a sessionless multiFolder remote API.\"",
    to:   "\"description\": \"次级工作目录：主工作区保持 cwd 不变，对配置的次级目录拥有同等读写与执行权限（workspace-write 模式下），可在会话头部或建会话页配置。\"" },
  { name: "插件说明中文化：dsh-quick-toc", file: PKG("dsh-quick-toc"), optional: true,
    done: "会话大纲目录（本版处于禁用状",
    from: "\"description\": \"Conversation TOC for DeepSeek Harness (DSH): a whole-session, turn-grouped Markdown outline with hover previews, a level filter, a full-width curtain, jump-to-end buttons, title/full-text/cross-session search and a Chinese/English interface.\"",
    to:   "\"description\": \"会话大纲目录（本版处于禁用状态）：按轮次分组的 Markdown 大纲、悬停预览、层级筛选、跳到底部与全文/跨会话搜索，中英双语界面。\"" },
  { name: "插件说明中文化：dsh-shutup", file: PKG("dsh-shutup"), optional: true,
    done: "让 DSH web 安静下来",
    from: "\"description\": \"Shut up DSH web: no browser token gate, inverted --no-open (default stays quiet), --host 0.0.0.0 allowed\"",
    to:   "\"description\": \"让 DSH web 安静下来：去掉浏览器 token 门禁、反转 --no-open（默认不自动打开浏览器）、允许 --host 0.0.0.0。\"" },
  { name: "插件说明中文化：meow-memory", file: PKG("meow-memory"), optional: true,
    done: "跨会话项目记忆：七层 SQL",
    from: "\"description\": \"Cross-session project memory for DeepSeek Harness: seven-layer SQLite memory, first-turn snapshot injection, per-message keyword hits, memory_remember/search/project tools, automatic reflection with reflection-fold UI, and idle-triggered dream consolidation (peak-hour suppressed).\"",
    to:   "\"description\": \"跨会话项目记忆：七层 SQLite 记忆库、首轮注入记忆快照、按消息关键词命中，提供 memory_remember / memory_search / memory_project 工具，以及反思与空闲 dream 整理。\"" }
);

// —— element-source：LAN 部署必须放开 host 白名单（否则 /preview 与 /api/resolve 一律 403）——
P.push(
  { name: "element-source: Host 白名单围栏按 DSH_ELEMENT_SOURCE_FENCE_OFF 放开（默认放开；容器只采样到容器网卡 ⇒ 其他人用宿主 LAN IP 访问必 403）",
    file: path.join(PROFILE_DIR, "node_modules/dsh-element-source/lib/index.js"), optional: true,
    done: "DSH_ELEMENT_SOURCE_FENCE_OFF",
    from: "\tif (!isLoopbackHostname(hostUrl.hostname) && !isTrustedAuthority(hostUrl, trustedHosts)) return false;",
    to:   "\t/* 本地补丁：本部署是 LAN 共享，host 不在 trustedHosts 时上游一律 403；默认放开这一条，\n\t   下面的 sec-fetch-site / origin 同源校验照旧保留；设 DSH_ELEMENT_SOURCE_FENCE_OFF=0 恢复严格模式。 */\n\tif (process.env.DSH_ELEMENT_SOURCE_FENCE_OFF !== \"0\") { /* 放行 */ } else if (!isLoopbackHostname(hostUrl.hostname) && !isTrustedAuthority(hostUrl, trustedHosts)) return false;" },
);

// —— 新装插件的说明（详细中文 + 用法）——
P.push(
  { name: "插件说明中文化（详细+用法）：@changfenhuang/dsh-genui", file: PKG("@changfenhuang/dsh-genui"), optional: true,
    done: "GenUI 界面组件（dsh-ui 围栏）",
    from: "\"description\": \"GenUI for DeepSeek Harness: interactive UI components rendered inline in assistant replies via the ```dsh-ui fence — layout, charts, plots, forms, quizzes, mermaid, 3D scenes, and an action event loop back to the model. Ships the fence-teaching host plugin, the browser renderer (client half), and the genui skill.\"",
    to:   "\"description\": \"GenUI 界面组件（dsh-ui 围栏）：让模型把回答直接变成可交互界面 —— 布局、图表、函数图、表单、测验、Mermaid、3D 场景，并支持动作事件回环给模型。用法：直接说「用 dsh-ui 画一个带可排序服务表的统计看板」，回答里会出现渲染好的面板而不是代码块；表格排序、ECharts 图、可拖参数的函数图、表单与测验判卷都在浏览器本地即时完成，只有需要模型参与的按钮才回传。支持会话面板 dock（/panel 或 panel: true，常驻可拖高、原地更新）、交互状态按「会话+内容指纹」持久化（刷新原样恢复）、导出独立 HTML 或 GenUI JSON。组件语法见内置 genui skill；mermaid / three / echarts 引擎按需懒加载，走插件自带的本地路由 ⇒ 离线可用。与本部署的 raw-html-v2 分工：raw-html 管自由排版与装帧（裸 HTML/CSS），genui 管可交互的数据面板与表单。\"" },
  { name: "插件说明中文化（详细+用法）：@tt-a1i/archify-dsh", file: PKG("@tt-a1i/archify-dsh"), optional: true,
    done: "Archify 架构图技能（sk",
    from: "\"description\": \"Opt-in DeepSeek Harness Skill-only bundle for the Archify architecture-diagram skill.\"",
    to:   "\"description\": \"Archify 架构图技能（skill-only 插件，零依赖）：让模型按 JSON 规格生成可校验、可交互的架构图 / 流程图 / 时序图 / 数据流图 / 生命周期图，产物是自包含的 HTML（内联 SVG 与字体、零外链，断网也能看）。用法：直接说「用 archify 把某某画成架构图」，可让它先读仓库再画；产物落在工作区的 .archify/<类型>-<时间戳>/ 目录下，用侧栏打开那个 HTML 就能缩放、切主题、导出 PNG/SVG。注意：本机没有 Chrome，渲染器最后一步的可视校验会被跳过，请让模型用 deliver 而不是 finalize（finalize 会返回非零退出码，容易被误判为失败）。\"" },
  { name: "插件说明中文化（详细+用法）：dsh-element-source", file: PKG("dsh-element-source"), optional: true,
    done: "点击页面元素直接定位源码（前端调",
    from: "\"description\": \"Click any UI element in your running dev page to jump to its Vue / React / Svelte / Angular source in the DSH chat. A click-to-source inspector for DeepSeek Harness, compatible with dsh-better-sidebar.\"",
    to:   "\"description\": \"点击页面元素直接定位源码（前端调试利器；零依赖、零外链、无遥测）：在 DSH 里打开你的前端 dev server 页面，点「选择元素」后在页面上点任意 UI 元素，插件会把对应的源码位置填进聊天输入框草稿（例如 [元素定位] src/components/App.vue:12，只填不自动发送）。用法：① 装好后硬刷新浏览器，右侧栏出现「Local preview」标签（已装 better-sidebar 时走它的标签页）；② 在里面输入 dev server 地址（Vite 默认 http://localhost:5173）并回车，等状态图标变绿；③ 点准星图标 → 点页面元素 → 输入框出现定位 → 补一句话再发送，模型会读该文件并等你提修改要求。限制：Vue 文件精确但行号近似、React/Svelte 精确；ECharts / OpenLayers / PixiJS 这类 canvas 内容点不中；预览默认只允许 localhost，非 loopback 的 dev server 需要在插件配置里加 proxyHosts。\"" }
);

let applied = 0, present = 0, failed = 0, suspect = 0, skipped = 0;
for (const p of P) {
  if (!fs.existsSync(p.file)) {
    /* 可选插件（没装就整块跳过）：以前这里一律记 failed ⇒ 一条"宿主树里不存在的插件补丁"
       就能让镜像构建的 RUN 失败。optional: true 表示缺失即跳过、不计失败。 */
    if (p.optional === true) { console.log(`  · 跳过（可选插件未安装）  ${p.name}`); skipped++; continue; }
    console.log(`  · 跳过（文件不存在）  ${p.name}`); failed++; continue;
  }
  const s = fs.readFileSync(p.file, "utf8");
  if (s.includes(p.done)) {
    /* 防"假阳性 done"：done 命中的可能是文件里别处的同名字符串（例如插件自己的 id），
       补丁其实从没打上。最直接的判据 = **打完补丁后文件里应当含有 to 这段结果文本**；
       没有就是没打上。这里必须出声——曾经因此静默漏掉两条补丁（better-sidebar 的
       list slot id、client-connection 的 rpc 通道注册）。 */
    const toPresent = (typeof p.to === "string" && s.includes(p.to)) || (typeof p.applied === "string" && s.includes(p.applied));
    if (!toPresent) { console.log(`  ⚠ 疑似假阳性（done 命中了别处，补丁结果文本不在文件里）  ${p.name}`); suspect++; }
    else console.log(`  ✓ 已存在          ${p.name}`);
    present++;
    continue;
  }
  const n = s.split(p.from).length - 1;
  const want = p.count === undefined ? 1 : p.count;
  if (n !== want) { console.log(`  ✗ 锚点匹配 ${n} 处（预期 1），未改动  ${p.name}`); failed++; continue; }
  fs.writeFileSync(p.file, s.split(p.from).join(p.to));
  console.log(`  ★ 已打补丁        ${p.name}`);
  applied++;
}
console.log(`[patches] 新打 ${applied} 条 / 已存在 ${present} 条 / 失败 ${failed} 条${skipped > 0 ? ` / 跳过（可选未装） ${skipped} 条` : ""}${suspect > 0 ? ` / ⚠ 疑似假阳性 ${suspect} 条` : ""} / 共 ${P.length} 条`);
process.exit(failed === 0 ? 0 : 1);
NODE_EOF
