# dsh-shutup @ DSH-Portable 本地适配说明

本目录是 <https://github.com/link-fgfgui/dsh-shutup> 的克隆，已作为 `web`
profile 的 bundle 安装到本便携版中。为了让它在这个便携版里可用、并对局域网
完全开放，一共做了**九处本地适配**：

| # | 位置 | 内容 |
|---|---|---|
| 1 | `dsh-shutup/cordis.patch.yml` | 去掉 `!!js`（Portable 预检的 js-yaml 默认 schema 会拒绝） |
| 2 | `dsh-shutup/startup.js` | `--no-open` 反转改为在 JS 里做（配合上一处） |
| 3 | `launcher/portable-cli.mjs` | 桌面启动器 `--host 127.0.0.1` → `0.0.0.0` |
| 4 | `launcher/dsh-cli.mjs` | CLI 启动（`dsh web`）补上 `--patch <desktop-bridge>` 与 `--host 0.0.0.0` |
| 5 | `app/node_modules/@deepseek-ai/dsh-client-ui-settings{,-general}/lib/client.js` | 去掉非 loopback 页面的设置门禁 |
| 6 | `app/node_modules/@wsl043/dsh-portable-{desktop-bridge,plugin-market}/lib/index.js` | 去掉维护路由的 loopback 限制（LAN 可操作 更新/桌面与数据/备份） |
| 7 | `app/node_modules/@deepseek-ai/dsh-client-connection/lib/index.js` | 去掉 `/api` 的 Host 白名单（任意 IP / 主机名 / IPv6 都能用） |
| 8 | `app/node_modules/@deepseek-ai/dsh-host-webserver/lib/index.js` | host schema 增加 `::`（IPv6 / 双栈绑定） |
| 9 | `app/node_modules/@wsl043/dsh-portable-plugin-market/lib/index.js` | 去掉反代头检查（经反向代理访问不再 403） |
| 10 | `app/node_modules/@wsl043/dsh-portable-plugin-market/lib/import-preflight-D7NED426.js` | **修 Portable 预检 bug**：bundle patch 改用 js-aware schema 解析（`!!js` 不再被误拒） |

> ⚠️ 这份部署是**内网离线服务器**，按使用者要求对局域网完全开放：
> 无 token、绑 `0.0.0.0`、LAN 可读写设置与执行维护操作。
> 它等同于把整台 harness（含 shell 执行能力）交给内网任意设备。
> 不要放到有不可信设备的网络里。

下面按顺序说明原因、改动和实测结果。

## 为什么要改

DSH-Portable 在 `dsh plugin add` 之后会跑一次「插件导入预检」
（`app/node_modules/@wsl043/dsh-portable-plugin-market/lib/import-preflight.js`）。
该预检用 **js-yaml 的默认 schema** 解析插件的 bundle patch
（`st()` 里的 `b(text)` 没有传 schema），于是任何 `!!js` 标签都会抛：

```
YAMLException: unknown tag !<tag:yaml.org,2002:js>
```

预检失败 → Portable 回滚 `package.json`/`pnpm-lock.yaml` → 安装失败。
（讽刺的是预检自己定义了 `!!js` 的 Type，只是那处调用没带上。）

## 改了什么

| 文件 | 上游 | 本地 |
|---|---|---|
| `cordis.patch.yml` | 用 `openBrowser: !!js "!ctx.webStartup.openBrowser"` 覆盖 `web-runtime` 整段 config | 删掉该覆盖，不再出现 `!!js` |
| `startup.js` | `openBrowser: options.open` | `openBrowser: !options.open` |

反转逻辑从 patch 挪进了提供 `webStartup` 服务的 `startup.js`，
上游 `web-runtime` 的 `!!js ctx.webStartup.openBrowser` 会读到已取反的值。

**语义完全等价**：裸启动安静、`--no-open` 反而开浏览器；
`--host 0.0.0.0` 依旧放行；token 门禁的绕过仍在 `index.js`，未改动。

## 验证结果

```
bare (no flags)        -> {"openBrowser":false,"trustedHosts":[]}
--no-open              -> {"openBrowser":true,"trustedHosts":[]}
--host 0.0.0.0         -> {"openBrowser":false,"host":"0.0.0.0","trustedHosts":[]}
```

`dsh --profile web --dump-config` 也确认：`web-startup` 已 `disabled: true`，
并插入了 `web-startup-shutup` 与 `shutup` 两行。

## 离线内网部署要点

1. **整体复制整个 `DSH-Portable` 文件夹**（插件源码在根目录 `dsh-shutup/`，
   它自带的 `node_modules/` 是自包含的，无需联网）。
2. **不要用 `dsh portable backup` / restore 来搬这个插件**：该迁移包只收
   `data/dsh-home/profiles/` 下的「插件配置」，不含 `dsh-shutup/` 源码目录，
   恢复后会留下悬空依赖。
3. profile 里的依赖已写成**相对路径** `link:../../../../dsh-shutup`，
   换机器换路径都能解析；打包时请保留 `profiles/web/node_modules/dsh-shutup`
   这个符号链接（`tar`/`rsync` 默认保留；`zip` 需加 `-y`）。
4. `data/pnpm-store/` 也一起拷：Portable 每次执行 `dsh plugin ...` 都会误判
   「profile moved」并重建依赖，重建要从这个本地 store 取包。
   普通启动（`./DeepSeek-Harness`、`dsh web`）不走这条路径，不联网也能跑。
   （拼写注记：上游打包时把产品名少打了一个 a（写成 Herness），启动器文件名与 ELF
   内部字符串都带着它；而 `licenses/` 里用的是正确的 DeepSeek-Harness-LICENSE.txt。
   本部署已把 Linux 启动器改名为 `./DeepSeek-Harness`，不影响任何功能。）

### 从市场装的第三方插件（实测：dsh-memento 0.5.14）

**结论：同样开箱即用**，而且连 `dsh plugin ...` 的离线重建都测通了。

`dsh-memento` 在清单里是**注册表版本** `^0.5.14`（不是 `link:`），但：
- 包体已经实体落在 `profiles/web/node_modules/dsh-memento`（756K），随文件夹走；
- **运行时依赖为零**（只有 peerDependencies，由宿主提供），无构建脚本
  （`pendingBuilds: []`），SQLite 用的是 Node 内置 `node:sqlite`，**没有原生二进制**；
- 自带客户端（`dsh.client`），启动时会进 boot 载荷。

**离线重建实测**（新路径 + 副本 store，并把 registry 指向 `http://127.0.0.1:1/`
彻底断网）：

```
$ DSH_PORTABLE_STATE_ROOT=<new> npm_config_registry=http://127.0.0.1:1/ \
    ./dsh plugin --profile web install --force
DSH plugin profile moved; rebuilding its portable dependency links: web
A newly published package already present in this profile blocked portable link
rebuilding; retrying once for this rebuild only.
✓ Lockfile passes supply-chain policies ... reused 4, downloaded 0, done   ← 零下载
exit 0
```

过程中暴露一个坑：Portable 的 pnpm 有**供应链策略 `minimumReleaseAge`**，
刚发布的包会被拒（`ERR_PNPM_MINIMUM_RELEASE_AGE_VIOLATION`）。好在
`launcher/dsh-cli.mjs` 的两处自动重试会带 `--config.minimumReleaseAge=0`
再来一次，所以最终仍然成功 —— 上面的日志就是它生效的证据。**不要手工去跑
裸 `pnpm install`**，那条路没有重试，会直接失败。

另外，`data/pnpm-store/metadata` 里存着各包的发布时间，策略校验离线也算得出来，
所以这一整套不需要网络。

### ⚠️ 市场的安装/开关会重写 `dsh.profile.bundles`

实测：在插件页安装 `dsh-memento` 时，市场把 `dsh.profile.bundles` 重建成了
「模板 bundle + dependencies」，把不作为 profile 依赖的
`@deepseek-ai/dsh-experimental-agent-team-profile` /
`-web-profile` 静默丢掉了 —— Agent Team 页面随之报 `agentTeams/view` 404。

所以 Agent Teams 的两行现在放在 **`profiles/web/cordis.patch.yml`**（用户补丁
层，市场明确不会改写它），而不是 `bundles`。两处不能同时配，否则 loader 条目
id 重复。

## 局域网访问：必须改启动器（第三处本地适配，在 launcher/ 里）

插件只**允许** `--host 0.0.0.0`，它改不了启动器传进来的值。而 DSH-Portable 的
桌面启动器把 host 写死了（`launcher/portable-cli.mjs`）：

```js
'--profile', 'web',
'--no-open',
'--host', '127.0.0.1', '--port', String(port),   // ← 上游写死
```

所以桌面版永远只监听 `127.0.0.1`，局域网必然「拒绝连接」。
本地已改为 `'--host', '0.0.0.0'`（旁边有注释，Portable 更新覆盖后按注释重新应用）。

改完实测（临时 DSH_HOME + 3180 端口，未触碰正在使用的会话数据）：

```
LISTEN  0.0.0.0:3180                    # 绑定所有网卡
dsh web: http://127.0.0.1:3180/ (LAN: http://192.168.1.7:3180/)
[shutup] token auth disabled: open the printed URL directly, no ?token= needed

loopback /                   -> HTTP 200
LAN /                        -> HTTP 200
LAN /api (trusted Origin)    -> HTTP 404   # 只是没有该路由，总之不是 403/401
LAN /api (evil Origin)       -> HTTP 403   # Host 信任墙仍然生效
```

桌面窗口仍走 `127.0.0.1`，不受影响：`client-connection` 的 Host 信任墙对
loopback 无条件放行（第 206 行 `isLoopbackHostname` 短路），而 LAN IP 只在绑
`0.0.0.0` 时由 `dsh-web-app` 的 `resolveLanTrust()` 自动加入 `trustedHosts`。

⚠️ `0.0.0.0` + 无 token = 局域网里任何设备都能直接操作这个 harness
（等同远程代码执行）。只在可信内网用。

## `dsh web` 与桌面双击的差异（第四处适配）

双击 `DeepSeek-Harness` 与 `./dsh web` 走的不是同一条路径，桌面启动器额外
做了两件事，CLI 一件都没做：

| | 桌面双击 | `./dsh web` |
|---|---|---|
| 启动路径 | `launcher/portable-cli.mjs` | `launcher/dsh-cli.mjs` → 上游 `dsh` bin |
| `--patch <desktop-bridge>` | 有 | **没有** |
| `--host` | `0.0.0.0`（#3） | **没有** |

两个后果：

1. **绑定地址**：`webserver` 行的 host 是
   `!!js ctx.webStartup.host ?? '127.0.0.1'`，没有 `--host` 就只绑回环。
2. **插件缺失**：`--patch` 指向
   `app/node_modules/@wsl043/dsh-portable-desktop-bridge/cordis.patch.yml`，
   它插入 `dsh-portable-desktop-bridge` 与 `dsh-portable-plugin-market`。
   少了它，LAN 页面就没有**插件市场按钮**，设置里也没有**更新 / 桌面与数据**
   等菜单（两者的 client 半边都不会进 `window.__DSH_BOOT__`）。

这两个插件本身都支持 CLI 模式，不依赖原生窗口：`dsh-portable-plugin-market`
的 `apply` 在 `desktopProfiles` 未定义时走 CLI 分支（profile 取自 patch 的
`config.profile`）；`dsh-portable-desktop-bridge` 只有 `inject = ['webServer']`，
自己调 `launcher/portable-cli.mjs`，不依赖控制管道。两者的 HTTP 路由都用
`sameOrigin()` 限定 loopback（`request.socket.remoteAddress`），所以从局域网
发起的动作会 403 —— **桌面启动时也一样**，不是这次改动引入的。

修复：在 `launcher/dsh-cli.mjs` 里把桌面版的这两个参数补上。

```js
export function prepareWebBootArgv(argv, layout, exists = existsSync) {
  if (argv[0] === 'plugin' || argv[0] === 'portable' || argv.includes('plugin')) return argv
  const profileIndex = argv.indexOf('--profile')
  const targetsWeb = argv[0] === 'web'
    || (profileIndex >= 0 && argv[profileIndex + 1] === 'web')
  if (!targetsWeb) return argv
  if (argv.some((a) => ['--help', '-h', '--dump-config'].includes(a))) return argv
  const prepared = [...argv]
  const bridgePatch = layout?.desktopBridgePatch
  if (!prepared.includes('--patch') && typeof bridgePatch === 'string' && exists(bridgePatch)) {
    if (prepared[0] === 'web') prepared.splice(1, 0, '--patch', bridgePatch)
    else prepared.unshift('--patch', bridgePatch)
  }
  if (!prepared.includes('--host')) prepared.push('--host', '0.0.0.0')
  return prepared
}
```

### ⚠️ `--patch` 的插入位置有讲究

`app/node_modules/@deepseek-ai/dsh/lib/bin.js:119` 只有在**第一个参数是裸词**
时才把 `dsh <name>` 展开成 `dsh --profile <name>`：

```js
const expanded = first !== void 0 && !first.startsWith('-') && first !== 'plugin'
  ? ['--profile', ...argv] : argv
```

所以 `dsh --patch X web` **会失效**（报 `--profile <name> is required`），
必须写成 `dsh web --patch X`；而 `--profile web` 形式（第一个参数是 flag）
则沿用桌面版的 `dsh --patch X --profile web` 顺序。上面的 splice/unshift 分支
就是为这两种形式分别处理。

排除的情况：`plugin` / `portable` 子命令、已显式指定的 `--patch` 或 `--host`
（回退只绑回环用 `./dsh web --host 127.0.0.1`）、以及 `--help` /
`--dump-config` 这类不启动服务的调用。

### 实测（隔离 `DSH_PORTABLE_STATE_ROOT` + 3199 端口，不碰在用数据）

```
修复前: LISTEN 127.0.0.1:3199
        boot 含 desktop-bridge client: false    boot 含 plugin-market client: false
        /dsh-portable/settings -> 404            /dsh-market/install -> 404
        http://192.168.1.7:3199/ -> 连接被拒

修复后: LISTEN 0.0.0.0:3199
        boot 含 desktop-bridge client: true     boot 含 plugin-market client: true
        /dsh-portable/settings -> 200            /dsh-portable/environments -> 200
        /dsh-market/install -> 500（路由已注册，只是请求体不合法）
        dsh web: http://127.0.0.1:3199/ (LAN: http://192.168.1.7:3199/)
        http://192.168.1.7:3199/ -> 200
```

## 局域网页面可写设置（第五处适配，在 app/ 内）

用 LAN 地址打开页面时，设置里的模型菜单报
`加载提供方目录失败: settings are unavailable in this browser`。
这不是故障，是 DSH 上游的**安全设计**：非 loopback 页面被禁掉设置读写。

```js
// dsh-client-ui-settings/lib/client.js:1345
const persistence = ctx.remote.$host.isLoopback ? "host" : "memory";
```

`$host.isLoopback` 由客户端按页面 hostname 判断（`dsh-client-connection`），
只认 `127.0.0.1` / `localhost` / `::1`。LAN 页面 → `"memory"` → 该 mirror
初始状态就是 `unavailable` 且 `load()/ensure()` 直接 return，永远不请求 →
`dsh-client-ui-settings-models` 拿到 `view === undefined, error === null`，
就用兜底文案报错。

全项目共两处这样的门禁，均已改为无条件启用（并留了
`dsh-portable-lan-settings-v1` 注释便于还原）：

| 文件 | 行 | 原值 |
|---|---|---|
| `app/node_modules/@deepseek-ai/dsh-client-ui-settings/lib/client.js` | 1346 | `const persistence = ctx.remote.$host.isLoopback ? "host" : "memory";` |
| `app/node_modules/@deepseek-ai/dsh-client-ui-settings-general/lib/client.js` | 867 | `const documentController = ctx.remote.$host.isLoopback ? new SettingsDocumentStore(...) : void 0;` |

host 侧不需要改：`dsh-api-settings-controller` 没有任何 origin 门禁，`/api`
信任墙也放行 LAN IP。实测从 LAN 来源 POST `/api/settings/describe` 返回
HTTP 200（不是 403）。

生效方式：**改完刷新页面即可，不用重启 DSH**。客户端 bundle 的 `rev` 是内容
哈希，boot 载荷里的 combo URL 会随之变化；实测运行中的服务在下一次页面加载
时已经在发带补丁的 bundle。

## 局域网完全开放：去掉维护路由的 loopback 限制（第六处适配）

第 4 处适配把两个插件挂上了，但它们的**动作**仍然只服务本机——三个校验函数
都要求 `socket.remoteAddress` 是 `127.0.0.1 / ::1 / ::ffff:127.0.0.1`：

| 位置 | 函数 | 挡住的路线 |
|---|---|---|
| `dsh-portable-desktop-bridge/lib/index.js` | `sameOrigin()` | 全部 `/dsh-portable/*`：更新检查、桌面与数据、备份导出、修复、支持报告 |
| `dsh-portable-plugin-market/lib/index.js` | `Or()` | `/dsh-market/backup`（导出 profile 配置） |
| `dsh-portable-plugin-market/lib/index.js` | `Dr()` | `/dsh-market/self-uninstall`、`/dsh-market/restart` |

（市场其余路线用的是 `Z()`，只比 `Origin.host === Host`，本来就 LAN 可用。）

本部署是无头内网服务器，按使用者要求全部放开：

```js
// desktop-bridge：只保留同源校验
function sameOrigin(request) {
  const origin = String(request.headers?.origin || '')
  if (!origin) return true
  try { return new URL(origin).host === request.headers.host } catch { return false }
}

// plugin-market：Dr/Or 的前半段 loopback 判定整段删除，保留同源 + 反代头检查
// if(t!==`127.0.0.1`&&t!==`::1`&&t!==`::ffff:127.0.0.1`||e.headers.forwarded!==void 0||
// if(e.headers.forwarded!==void 0||
```

**同源校验仍然生效**，所以别的网站上的页面没法驱动这些接口（CSRF 挡住），
但内网里任何直接访问 `http://<ip>:3080/` 的人都能操作。

### 实测（隔离 state root + 3199，且刻意用 `http://192.168.1.7:3199` 访问，
### 让服务端看到的 `remoteAddress` 就是 `192.168.1.7`，与真实 LAN 客户端一致）

```
GET  /dsh-portable/settings            200   (原 403)
GET  /dsh-portable/environments        200
POST /dsh-portable/settings 同源        200
POST /dsh-portable/settings evil Origin 403   ← 同源校验仍生效
GET  /dsh-market/backup                200   (原 403)
POST /dsh-market/self-uninstall        400   (已过校验，仅缺 confirm)
POST /dsh-market/install evil Origin   403   ← 同源校验仍生效
LAN 首页                                200
```

补充两点：

1. `/dsh-portable/settings` 的 **GET** 分支上游本来就没有 origin 校验（读开放、
   写才校验），所以无论什么 Origin 都返回 200；这是上游设计，不是本次改动
   引入的。跨站页面因缺少 CORS 头也读不到响应体。
2. `/dsh-market/restart` 除了 `Dr()` 还有第二道闸：桌面 patch 里写的
   `allowRestart: false`（`config.allowRestart !== false` 才允许）。要让 UI 上
   的「重启」也能用，把
   `app/node_modules/@wsl043/dsh-portable-desktop-bridge/cordis.patch.yml`
   里 `dsh-portable-plugin-market` 的 `allowRestart` 改成 `true` 即可。

## 任意 IP / 主机名都能访问（第七处适配）

前面的适配解决了「局域网能不能连」，但**只有本机当前网卡上真实存在的
IPv4** 才算数——`/api` 的 Host 白名单是 `resolveLanTrust()` 在**启动时**
枚举网卡算出来的：

```js
// dsh-web-app：只有绑 0.0.0.0 时才枚举，且只取 IPv4
const lanAddresses = bindHost === ALL_INTERFACES_HOST
  ? Object.values(networkInterfaces()).flat().filter(i => i.family === 'IPv4' && !i.internal).map(i => i.address)
  : []
```

于是这些情况一律 403（实测）：

```
Host=192.168.1.7:3080    同源 Origin -> 404    ✅ 本机网卡上有的 IP
Host=10.20.30.40:3080    同源 Origin -> 403    ❌ DHCP 换了地址 / NAT 映射地址
Host=dsh-server.lan:3080 同源 Origin -> 403    ❌ 用主机名
Host=[fd00::1]:3080      同源 Origin -> 403    ❌ IPv6（白名单只收 IPv4）
```

执法点是唯一一处（`dsh-client-connection/lib/index.js`，`requestRejection`
第 554 行调用本文件内的 `isTrustedApiRequest`）。删掉里面的 Host 白名单判定，
只保留跨站标记：

```js
// 删掉的那一行：
// if (!isLoopbackHostname(hostUrl.hostname) && !isTrustedAuthority(hostUrl, trustedHosts)) return false;
if (header$1(request.headers, "sec-fetch-site") === "cross-site") return false
const origin = header$1(request.headers, "origin")
if (origin === void 0) return true
try { return new URL(origin).host === hostUrl.host } catch { return false }
```

`Origin.host === Host` 与 `sec-fetch-site: cross-site` 两条仍然生效，所以
**别的网站上的页面依然驱动不了这个 API**（CSRF 挡住）；而无论操作员用哪个
IP、主机名还是 IPv6 地址访问，浏览器天然满足 `Origin.host === Host`。

### 实测（隔离 state root + 3199，用自定义 `Host` 头模拟任意访问地址）

```
POST /api/settings/describe
  Host=192.168.1.7:3199    同源 -> 200        Host=10.20.30.40:3199  同源 -> 200
  Host=dsh-server.lan:3199 同源 -> 200        Host=[fd00::1]:3199    同源 -> 200
  Host=10.20.30.40:3199    无 Origin -> 200
  Host=10.20.30.40:3199    evil Origin -> 403   ← 仍然拦截
  Host=10.20.30.40:3199    sec-fetch-site:cross-site -> 403  ← 仍然拦截

GET /                              Host=dsh-server.lan -> 200 (32664 B)
GET /dsh-portable/settings         Host=dsh-server.lan -> 200
GET 单包 client.js                 Host=dsh-server.lan -> 200 (51888 B，含设置补丁)
GET 组合 bundle (5.5 MB)           Host=10.20.30.40    -> 200
```

（那些 200 里带 `gateway/bad-request` 是因为探测请求体不是完整 RPC 信封，
只要不是 403 就说明信任墙已放行。）

### 已知的浏览器侧限制：终端侧边栏

`dsh-client-ui-sidebar-terminal` 用到 `crypto.subtle`，而浏览器只在
**安全上下文**（https 或 localhost）提供它。用 `http://<任意IP>:<端口>` 打开时
终端侧边栏可能报 "could not be started"，这是浏览器策略，不改 HTTPS 无法绕过
（Chromium 可给单个源加 `--unsafely-treat-insecure-origin-as-secure` 白名单）。

## 任意网络拓扑：IPv6 双栈与反向代理（第八、九处适配）

「任意网段」除了 IPv4 地址会变，还有两种拓扑会让服务不可用：

### 8. IPv6 / 双栈绑定

`dsh-host-webserver` 的配置 schema 只认两个 IPv4 字面量，`--host ::` 直接
被 schema 拒绝（树加载失败）：

```js
host: z.union([z.const("127.0.0.1"), z.const("0.0.0.0")]).required(),
```

已加上 `::`：

```js
host: z.union([z.const("127.0.0.1"), z.const("0.0.0.0"), z.const("::")]).required(),
```

本机 `net.ipv6.bindv6only = 0`，所以 `::` 是**双栈**。实测：

```
$ ./dsh web --port 3198 --host ::
LISTEN  *:3198          # 双栈通配
http://127.0.0.1:3198/   -> 200
http://[::1]:3198/       -> 200
http://192.168.1.7:3198/ -> 200
```

同时把 `dsh-web-app` 的 `resolveLanTrust()` 判断从
`bindHost === '0.0.0.0'` 放宽到也认 `::`，这样双栈绑定时启动横幅仍会打印
IPv4 的 LAN 提示地址（该值现在只用于显示）。

**默认仍是 `0.0.0.0`**：如果某台服务器完全禁用了 IPv6，`listen('::')` 会
`EAFNOSUPPORT` 起不来，所以不做成默认。需要时显式加 `--host ::` 即可
（`launcher/dsh-cli.mjs` 不会覆盖显式指定的 host）。桌面启动器那条路径仍写死
`0.0.0.0`；无头服务器用 `./dsh web` 即可。

### 9. 反向代理（nginx / 端口转发）

市场插件的 `Or()` / `Dr()` 除了 loopback 判定，还拒绝任何带
`forwarded` / `x-forwarded-for` / `x-real-ip` 的请求——那是给 loopback 判定
防伪造用的，loopback 判定删掉后它只剩副作用：**经反向代理访问会被 403**。
已一并删除（同源与 `sec-fetch-site` 校验保留）。实测：

```
GET  /dsh-market/backup        + XFF (Or)  200   (原 403)
POST /dsh-market/self-uninstall + XFF (Dr) 400   (已过校验，仅缺 confirm)
GET  /dsh-portable/settings    + XFF       200
GET  /dsh-market/backup        evil Origin 403   ← 仍然拦截
```

（小瑕疵：`Or` 的拒绝文案仍写着 "same-origin loopback requests"，只是措辞
过时，判断本身已是纯同源。）

## 修复 Portable 预检的 `!!js` bug（第十处适配，Portable 自身的 bug）

任何 bundle patch 里用 `!!js` 的插件（这是 profile patch 的**官方允许语法**，
示例里就写着 "`!!js` expressions allowed"）都会在安装时报：

```
YAMLException: unknown tag !<tag:yaml.org,2002:js> (49:154)
插件加载检查失败：<plugin>: ...
已撤销本次插件安装
```

原因：`import-preflight-D7NED426.js` 的 `st()` 解析插件的 bundle patch 时，
调用 js-yaml `load` **没传 schema**，走的是默认 schema，不认识 `!!js`。
同文件里它自己定义好了 `qe = JSON_SCHEMA.extend(jsType)`，同文件的 `q()`
也在用，只有 `st()` 漏了。

```js
// 原：
(i(b(r(a,`utf8`))),n)}
// 改：
(i(b(r(a,`utf8`),{schema:qe})),n)}
```

全文件只有这一处漏网；改完为 2 处带 schema、0 处默认 schema。

**实测验证**（用 dsh-better-sidebar 真实 patch 里的那行 `!!js` 造 fixture，
跑真实的导出函数 `preflightPluginImports`）：

```
默认 schema: unknown tag !<tag:yaml.org,2002:js> (4:154)   ← 复现用户报错（同样的第 154 列）
修复后的预检: {"ok":true,"checked":["fake-js-plugin"]}      ← 通过
```

⚠️ 市场的 `index.js` 是**静态 import** 这个文件的，所以改动要**重启 DSH**
才生效（运行中的进程用内存里的旧代码）。

注：dsh-shutup 自己当初是靠第 1 处适配（删掉 `!!js`）绕过的；现在预检修好了，
那处适配仍然保留（已生效且无副作用），不需要回退。

## 第三方插件的构建脚本放行（`allowBuilds` 语义）

装带原生依赖的插件时，Portable 的 pnpm 会拦住依赖的 install/postinstall 脚本，
市场弹出「构建脚本被 pnpm 默认拦截（x, y），请点击上方按钮放行后重试」。
它读写的是 `profiles/web/pnpm-workspace.yaml` 的 `allowBuilds`。

市场会为每个检测到的包写一个占位符 `包名: set this to true or false`，
两个合法取值：

| 值 | 行为 |
|---|---|
| `true` | 执行该包的构建脚本 |
| `false` | **故意跳过**（pnpm 静默、exit 0） |
| 完全不写 | ❌ `ERR_PNPM_IGNORED_BUILDS` → **exit 1 → 市场判定失败并回滚** |

⚠️ 所以「我不想构建它、干脆不写」是行不通的，必须显式写 `false`。
上游 pnpm 的 `ignoredBuiltDependencies` 列表不被 Portable 的 pnpm 识别（实测 exit 1）。

本部署目前只留 `node-pty: true`（`dsh-better-sidebar` 的终端面板要用）；
`cpu-features` / `ssh2` / `cloudflared` 随 `@linxin666/dsh-web-all` 卸载后已一并清掉。

跳过某个包前先确认它的模块**导入期**不依赖构建产物。例：`cloudflared` 的二进制只在
真正开隧道时才 `new Tunnel(...)`，所以 `cloudflared: false` 不影响插件加载，
只是隧道功能不可用。

### node-pty 的 58M 异平台预编译

`node-pty` 的 `prebuilds/` 带着 win32-x64(30M) / win32-arm64(28M) / darwin 两个，
而 Linux 上的加载顺序是 `lib/utils.js`：

```js
var dirs = ['build/Release', 'build/Debug', "prebuilds/" + process.platform + "-" + process.arch];
```

`build/Release` 优先，且根本没有 `prebuilds/linux-x64` —— 整个 `prebuilds/`
在 Linux 上是纯废料，可直接删（实测删后 `node-pty` 仍能正常起 PTY）。
本部署已删，profile `node_modules` 从 328M 降到 273M。
代价：重装 `dsh-better-sidebar` 会把它带回来。

## 第三方插件与 DSH 版本不匹配会「每轮都报错」

实测案例：`@flowingspring/dsh-workspace-memory@0.2.15` 装上后，**每一轮对话**
结束都弹「本轮运行失败 Cannot read properties of undefined (reading 'slice')」。

定位方法（`turn/end` 只存 message、不存堆栈，所以临时加过一段诊断）：
在 `dsh-agent-loop/lib/index.js` 的 turn `catch` 里把 `error.stack` 追加写到
`$DSH_HOME/turn-error-stack.log`，重启 + 跑一轮即可拿到确切位置，找到后撤掉。

真凶：

```js
// @flowingspring/dsh-workspace-memory/lib/index.js:70
for (const event of agent.session.events.slice(-80)) {   // session.events 在 0.1.6 已被移除
```

该插件声明 `@deepseek-ai/dsh-session: ^0.1.1-rc.1`（只支持 0.1.1-rc），
本部署是 **0.1.6-alpha.2**；npm 上最新版就是同一个 0.2.15，peer 范围未变
→ **上游没有可用版本**，已卸载。

**教训**：插件在 `agent/turn-stopping` 这类钩子里**同步**抛错时，即使外面挂了
`.catch()` 也救不了（`conversationMessages(agent)` 在 promise 链之前调用），
异常会直接冲垮整个 turn。装第三方插件前先看它的 `peerDependencies` 是否覆盖
当前 DSH 版本；安装时 pnpm 的 "Issues with peer dependencies found" 警告不是噪音。

## 升级注意

本目录是 git 工作区，`git pull` 会与上面两处改动冲突，或被上游覆盖回
带 `!!js` 的版本——覆盖后 Portable 的预检会再次拒绝安装。升级后请按上表
重新应用这两处适配。

`launcher/` 属于 Portable 程序组件。实测 `launcher/update-core.mjs` 的**原地更新**
只做两件事：备份并把整个 `app/` 换成新版、替换 `licenses/` 里的几个文件。
**`launcher/`、`dsh-shutup/`、`data/`、`workspace/` 都不动**，所以
`--host 0.0.0.0` 那行会保留。

会被更新覆盖的只有 `app/` 里的东西——如果还改过 `app/node_modules/` 下的
客户端 bundle，那些改动会在更新后丢失。

只有「启动器太旧无法原地更新、改用新的小型启动包覆盖整个 Portable 目录」
这种回退路径，才会连同 `launcher/` 和 `dsh-shutup/` 一起被清掉。

## 离线内网打包：开箱即用

把整个 `DSH-Portable` 文件夹拷过去即可。插件本体（`dsh-shutup/` 含自带
`node_modules`）、相对 `link:` 依赖、启动器的 `0.0.0.0` 绑定、以及任何
`app/` 内的改动，都随文件夹一起走，**不需要联网、不需要重新执行任何安装
步骤**。拷贝时保留符号链接（`tar`/`rsync` 默认保留，`zip` 需加 `-y`）。

## 第十一处适配：内置 Node 换成 glibc-217 兼容构建（老系统才能启动）

目标内网服务器的 glibc 是 **2.23**，而 Node 官方 linux-x64 构建从 v22 起要求
glibc ≥ 2.28（内置的 v24.19.0 实测最高依赖 `GLIBC_2.28`）→ 直接启动会报
`version 'GLIBC_2.28' not found`。

做法：整目录替换 `runtime/node/`，用 **Node 官方的 glibc-217 兼容构建**（版本号相同）：

```sh
wget https://unofficial-builds.nodejs.org/download/release/v24.19.0/node-v24.19.0-linux-x64-glibc-217.tar.xz
mkdir runtime/node.new
tar -xJf node-v24.19.0-linux-x64-glibc-217.tar.xz --strip-components=1 -C runtime/node.new
# 目录结构与官方 tar 完全一致（bin/ include/ lib/ share/ LICENSE README.md CHANGELOG.md），可原地替换
```

验证（objdump + 实跑）：

- `objdump -T runtime/node/bin/node | grep -o 'GLIBC_[0-9.]*' | sort -uV | tail -1` → **`GLIBC_2.17`**
- `node -v` → v24.19.0（模块 ABI 137 不变）；`require('node:sqlite')` 可用（meow-memory 依赖它）；ICU 78.3 在（Intl 正常）
- 换入后跑 `./offline-check.sh` → **全部通过**（含 HTTP 200 冒烟）

其余原生模块的 glibc 底线（逐个 objdump 实测）：`system.node` 2.4、`koffi.node` 2.25、
`sharp` 2.17、`app` 的 node-pty prebuild 2.28、`profiles/web` 里重建的 node-pty 1.1.0 **2.34**。
其中 koffi 无人依赖（不会被加载）；node-pty 是 `createLazyRequire("node-pty")`
（见 `@deepseek-ai/dsh-subprocess-local`）**懒加载**——把两个 `pty.node` 移走模拟加载失败后实测：
服务照常启动、HTTP 200、启动日志 **0 次**提及 node-pty、无报错。

**结论**（glibc 2.17~2.33 的机器，含本部署的 2.23）：主程序与全部插件功能正常，
只有侧栏终端不可用（界面会提示 node-pty 加载失败）。桌面启动器 `DeepSeek-Harness`
那个 ELF 需 glibc ≥ 2.34，但 `./dsh web` 链路完全不经过它。

## 第十二处适配（已撤销）：launcher 注入 dsh-agent-frugality 的环境变量

> **状态：已撤销（2026-09-20）**。用户决定不用 dsh-agent-frugality，插件已卸载，
> `launcher/dsh-cli.mjs` 里的 `FRUGALITY_ENV_DEFAULTS` 注入块已删除，README-OFFLINE
> 对应条目也已移除。以下保留作历史记录——其中"`buildDshEnv()` 是 `...source` 透传、
> 不做白名单""改 launcher 只对之后启动的进程生效""agent-frugality 用环境变量配置"
> 这几条技术结论对将来任何需要注入环境变量的插件依然成立。

`dsh-agent-frugality` 用**环境变量**配置（没有 config schema），而它的默认值刻意保守
（"先度量后干预"：`DEDUP` 默认关、`VERIFY` 为空）——不注入就等于白装。做法是在
`launcher/dsh-cli.mjs`（`./dsh` 的入口）里填默认值：

```js
const FRUGALITY_ENV_DEFAULTS = {
  DSH_FRUGALITY_DEDUP: '1',
  DSH_FRUGALITY_GATE: '1',
  DSH_FRUGALITY_GATE_MAX: '2',
}
for (const [name, value] of Object.entries(FRUGALITY_ENV_DEFAULTS)) {
  if (process.env[name] === undefined || process.env[name] === '') process.env[name] = value
}
```

只在未设置时填默认值 → 显式传入的同名变量优先（临时关：
`DSH_FRUGALITY_DEDUP=0 ./dsh web --port 3080`）。注入有效的原因：
`buildDshEnv()`（launcher/portable-core.mjs）是 `...source` 透传，不做白名单过滤。

实测（隔离副本，:3099）：

- `./dsh` 启动后 app 子进程 `/proc/<pid>/environ` 里确有 `DSH_FRUGALITY_DEDUP=1`、`GATE=1`、`GATE_MAX=2`
- `$DSH_HOME/agent-frugality.log` 的 apply 事件由 `"dedup":false` 变为 **`"dedup":true`**
- 同一副本 HTTP 200，`[dsh-code-index] plugin loaded` 仍在（无回归）

三点注意：

1. **改 launcher 只对之后启动的进程生效** —— 正在跑的实例仍是旧环境（要重启才吃到 `DEDUP=1`）
2. `VERIFY` 有意留空：空着时门禁只登记声明；且插件**拒绝带 `&& ; |` 的命令**，只能给
   单条命令（`pytest -q` / `cmake --build build` / `npm test`）。本树同时服务
   Python/C++/前端三类仓库，全局设一条必然错 → 需要时按部署单独 export
3. `REVIEW_MODEL` 待填：留空时插件在 provider catalog 里找
   `flash|chat|mini|turbo|haiku|lite|air|nano`，**内网的 `glm-5.2` 不匹配**
   （调用会返回 `[BLOCKED] 未找到廉价模型`）；拿到 qwen 型号 id 后加进上表即可

## 第十三处适配：加装 dsh-code-index（结构化代码索引）

**动机**：实测目标机会话里 **59% 的工具调用是 bash**（682/1160，多为 `ls/find/cat/node -e`
式探索），21 个 >10KB 的工具结果占了全部结果字符的 22.9%，同一文件被反复 `read`
（`PORTABLE-NOTES.md` 16 次）。每多一次探索往返，整个上下文就被重放一次——所以
"让 agent 一步拿到结构化上下文"是这个部署里最值钱的插件能力。

**选的插件**：`dsh-code-index@0.7.0`（tree-sitter **WASM** 版，零原生依赖，因此与
glibc 2.23 无关；语言覆盖 C/C++、Python、TS/JS、Go、Rust、Java，正好对应
C++/Qt + Python + 前端三条线）。注册 7 个工具：`code_index`、`code_symbols`、
`code_search`、`code_map`、`code_refs`、`code_change_context`、`code_context`
（最后一个是任务感知的统一入口，带字符预算）。

**必须同时做的一步**：profile 补丁层里原有那条裸行

```yaml
- id: code-index
  disabled: true
```

会把 bundle 插进来的同 id 行覆盖成 disabled（表现为"装了没反应"）。已删除，
并在原处留注释说明。新的 `cordis.patch.yml` md5 = `903402ae0eabff01e72b28d6b184e670`。

**⚠️ 按 git 根工作**：每个工具解析会话 cwd 并**向上查找最近的 `.git`**，
没有 `.git` 的目录绝不会被索引，且没有 `root/include` 之类路径限定选项。
本便携树及上层都没有 `.git`，所以默认工作区不索引、不产生开销（autoInject 是空操作）；
要用就先在**新建会话窗口里把带 `.git` 的源码工程目录添加为工作区**。

**实测证据**：

- 隔离副本（rsync 整树 → :3099）启动 3 秒 HTTP 200，日志
  `[dsh-code-index] plugin loaded` + 逐条 `registered tool: code_*`，无 error/warn
- profile 依赖/bundle 一个没丢（现 7 依赖 / 9 bundle），只动 `package.json` 与 `pnpm-lock.yaml`
- 运行中实例**无需重启**即热生效：工具面 43 → 50（+7，另有 frugality 3 个已随卸载消失）
- 安装体积 +56MB（`tree-sitter-wasms` 50MB，纯 .wasm）

**同时评估后否决的**：`dsh-agent-frugality`（装上并完整测过，但 DEDUP 默认关、
门禁无 verify 命令，用户判断"关键功能默认关＝白装"，已卸载）、memsearch（要 Python
运行时，违反"环境必须全进便携目录"红线）、AGI 分类全部 10 个（审查/门禁类每轮加
调用、heartbeat 要联网、engram 依赖 onnxruntime-node 要 glibc≥2.28、dsh-memory 的
记忆引擎 md_cg 是 Python 且被定义为唯一真源）。

## 第十四处适配：加装 dsh-quick-toc（会话大纲）+ 市场安装失败排查

**背景**：实测长会话（900+ 轮、上下文几十万 token）里最大的日常摩擦是"找不到之前
说过的东西"。用户先在**插件市场**勾选安装 `dsh-quick-toc` + `dsh-turn-fold`，两个
都没装上。

**失败原因（值得记住）**：`profiles/web/.plugin-manager/logs/operation-*/pnpm.log` 报

```
[ERR_PNPM_MINIMUM_RELEASE_AGE_VIOLATION] 1 lockfile entries failed verification:
```

即 pnpm 11 的**最小发布年龄**供应链策略：`dsh-quick-toc@0.7.1` 当时只发布了 33 小时。
而且一次勾两个插件时**只要一个被拒就整批回滚**（现场核对：`node_modules` 无残留、
`pnpm-lock.yaml` 无痕迹、`cordis.patch.yml` md5 未变，只有 `package.json`/
`pnpm-lock.yaml` 的 md5 变了）。绕法：改用 CLI

```sh
./dsh plugin --profile web add dsh-quick-toc@0.7.1 --registry=https://registry.npmjs.org/
```

launcher 的 `retryFreshReleaseViolationArgv` 命中该错误会自动追加
`--config.minimumReleaseAge=0` 重试（注意 `normalizeFreshReleaseRemovalArgv` 只对
remove/rm/uninstall 自动加该参数，add 靠重试路径）。选 0.7.1 而不是等满 2 天的 0.7.0，
是因为**已对该版本 tarball 做过拆包尽调**，比"发布时间够久"这个代理指标更硬。

**尽调结论（静态）**：host 半边仅 2.8KB、只注册设置命名空间——不注册工具、不注入
提示词、不调模型，对上下文零增量；它依赖的宿主接口（`turnOutline`、`turn-error`、
`loadThrough`、`useProjection`、`sessions.search`、`installSection`、`settingsScope`）
在 0.1.6-alpha.2 里逐个核对**都存在**；唯一不匹配是设置卡片槽位（见下）。

**实测证据**：

- 隔离副本 `--dump-config` 有 `- id: quick-toc` 行，无 turn-fold 残留
- 启动载荷的客户端组合列出 `dsh-quick-toc/client.js`
- 直接 GET `/plugins/??dsh-quick-toc/client.js&rev=…` → **HTTP 200 / 368,927 字节**
- 启动日志 10 行、**零 error/warn**；在用树 `cordis.patch.yml` md5 仍 `903402ae…`
- 依赖/bundle：8 依赖 / 10 bundle，其余一个没丢

**已知瑕疵（预期内）**：插件按 0.1.5 时代的槽位 `slots.inject("settings.plugin.item", …)`
挂设置卡片，而 0.1.6-alpha.2 的该槽位已改名为 `settings.plugins.tab` + `pluginInventory`
→ 设置卡片可能不显示（槽位缺失只是不渲染，不影响面板与功能）。

**客户端插件的通用运维点**：装完/换机后要**浏览器硬刷新**才出现面板；不需要重启服务。

## 第十五处适配（dsh-context 部分已撤销）：上下文仪表盘 与 dsh-lint-loop（lint 回路）

> **状态（2026-09-20）**：`dsh-context` 装入后**用户试用即判断不需要**——原话
> "我内网离线不需要关注啊"：内网走自己的 GLM 网关、不按 token 计费，"看用量/成本"
> 这个视角对他没有价值。已于同日卸载（依赖/bundle 由 10/12 回到 **9/11**，
> `cordis.patch.yml` md5 未变，客户端载荷随之从 35,157 回落 34,764 字节）。
> 以下保留 dsh-context 的记录仅供将来参考；**`dsh-lint-loop` 保留在用**。

**为什么加这两个**（全量 4012 个插件、23 个分类重新扫过一遍后的结论）：用户的核心
痛点是"142K 窗口下上下文被谁吃掉了"和"多步往返浪费调用"。前者需要**度量**，后者
需要**少往返**——这两个插件正好各补一边，且都不花调用。

**`dsh-context@0.54.0`（0.70MB，仅 zod 依赖）**：上下文仪表盘。当前上下文按
系统提示／工具 schema／用户消息／注入上下文／助手回复／工具结果六色堆叠，各带
≈token 与占比；按轮/步看上下文增长（Total/Delta 两种模式），压缩与裁剪用 ✂ 钉在
发生的那个点上；会话卡片可按上下文大小排序；另有 KPI 带（计费 token、缓存命中率、
估算成本）与 8 周热力图。**关键：全包 0 处 `ctx.llm`/`compact` 调用痕迹——纯观测、
零模型成本**；数字读的是官方 `contextPressure`/`contextBreakdown` 投影，与输入框旁
的环同源（不像某些第三方看板会静默统计不到）。它是客户端插件，硬刷新后出现。

**`dsh-lint-loop@0.4.0`（0.30MB，0 依赖，0 联网）**：把仓库自己的 linter 变成工具
——`lint_diagnostics`、`lint_workspace_errors`、**`lint_fix`**（对单个文件跑该仓库的
autofix，再 lint 一次，返回增删行/剩余 findings/已解决 findings/基线/linter 名）。
"repo 里有什么就用什么"：eslint、biome、ruff、golangci-lint、cargo clippy——**不支持
C/C++（无 clang-tidy）**，所以收益集中在 Python 与前端两条线。仓库没配 linter 时它
保持沉默，调用工具只返回初始化提示。注意 v0.4 带一个机械的 lint 完成门禁。

**实测证据**（隔离副本 :3099）：

- 副本 `--dump-config` 四行齐全：`code-index`、`quick-toc`、`dsh-context`、`lint-loop`
  （注意 lint-loop 的行 **id 是 `lint-loop`**，不是包名 `dsh-lint-loop`）
- 启动日志：`registered tool: lint_diagnostics / lint_fix / lint_workspace_errors`
- 客户端载荷：`GET /plugins/??dsh-context/client.js&rev=…` → **HTTP 200 / 534,242 字节**
- 启动 3 秒 HTTP 200 / 35,269 字节，**无 error/warn**（唯一"error"字样来自
  `lint_workspace_errors` 这个工具名本身）
- 运行中实例**热生效**：工具面 50 → **53**（+3 个 lint_*，实测最后一条 request/header）；
  `cordis.patch.yml` md5 仍 `903402ae…` 未被动
- 依赖/bundle：**10 依赖 / 12 bundle**，其余一个没丢

**两个插件都是最近 1–2 天发布的**，在市场里会被 pnpm 最小发布年龄策略拦下；用
CLI `./dsh plugin --profile web add <包>@<版本>` 时 launcher 的释放年龄恢复路径会
自动带 `--force` 重试（本次日志里确实出现 `[WARN] using --force`，随后安装成功）。

**同时评估但未采用的**：`archify-dsh`（从仓库生成架构图，要调模型，一次性成本，
4.63MB）、`dsh-tool-describe-image`（需内网有视觉模型才成立）、`dsh-unified-agent-memory`
与 `@luisarg/memory-mcp`（都是"零依赖 Python 核心"，内置 CPython 3.11.16 的
glibc-2.17 构建仅 46.6MB —— 可行，但与 meow-memory 功能重叠，要装得二选一）、
灵枢 `dsh-memory`（md_cg 有 304 个 .py 且无 requirements.txt、混着要联网的
bilibili_api，依赖边界不透明）、`better-dsh`（带 puppeteer-core + 原生模块）。

## 第十六处适配：加装 dsh-multi-folder 与 dsh-messages-sanitizer

**为什么这两个**（按"三条技术栈 + 研发日常"分 14 个主题重扫 4012 个插件后的结论）：
一个解**结构性限制**，一个做**故障保险**。

**`dsh-multi-folder@0.2.4`（0.14MB，0 依赖）**：给一个工作区配置**次级工作目录**，在
Workspace Write 模式下 agent 对次级目录获得与主工作区同等的读/写/编辑/执行权限
（实现是**重根部化该会话自己的沙箱策略**，各权限模式的语义不变）。它取代了第十三处
适配里"把工作区设成 git 工程、另一目录用相对路径访问"的临时办法——那个办法在
workspace-write 下**写不了**次级目录。用法：主工作区＝带 `.git` 的源码工程（code-index
才能索引），另一文件夹加成次级；新建会话页有 Multi-folder 入口（sessionless 的
`multiFolder/*` API）。**语义限制（作者写明）**：cwd 留在主工作区的命令无法在次级目录
创建文件（OS 级 Permission denied，`git -C <次级> commit`、`cd <次级>` 后写盘、绝对路径
写都会失败）；被重根到次级目录的命令同一次调用里也不能写主工作区或其他次级。

**`dsh-messages-sanitizer@0.1.1`（0.05MB，0 依赖）**：治"插件/工具调度崩溃 → 会话里留下
孤儿 `tool_calls` → **之后每一轮**都被 `400 INVALID_REQUEST` 拒绝、重试无效、会话彻底
卡死"。实测其作用面：`session/created`、`session/event`、`session/disposed`、
`tool-call`/`tool-result`；**没有挂 `agent/turn-stopping` 那类会拖垮每轮的钩子**，
**不写任何文件**。对"共享、无鉴权、其他人不懂自救"的实例，这是必要的保险——本项目此前
正是被 `@flowingspring/dsh-workspace-memory` 的 turn-stopping 同步异常坑过。

**实测证据**（隔离副本 :3099 + 在用实例）：

- 副本 `--dump-config` 三行：`- id: lint-loop`、`- id: messages-sanitizer`、
  **`- id: dsh-multi-folder`**（multi-folder 的行 id 是**包名本身**，lint-loop 不是）
- 启动 3 秒 HTTP 200 / 35,202 字节；排除正常注册行后**无任何 error**
- 客户端载荷：`GET /plugins/??dsh-multi-folder/client.js&rev=…` → **HTTP 200 / 46,478 字节**
- 在用实例热生效：首页 34,764 → **35,104 字节**；工具数仍 **53**（这两个插件不加工具）
- 市场自身的激活接口 `GET /dsh-market/installed` 报 `dsh-multi-folder` /
  `dsh-messages-sanitizer` / `dsh-lint-loop` / `dsh-quick-toc` / `dsh-code-index`
  全部 **`state: "live"`**（`已热加载(bundle patch)`），`diagnostics` 无 findings
- 依赖/bundle：**11 依赖 / 13 bundle**，`cordis.patch.yml` md5 仍 `903402ae…` 未被动

**顺便查清用户贴出的启动日志里的两类告警**：

1. `[dsh-market] catalog fetch failed: The operation was aborted due to timeout` —— 市场在拉
   `https://awesome-dsh-plugin.com/plugins.json`（源码：`AbortSignal.timeout(15e3)` +
   `for (t=0;t<2;t++)`，即日志里的 "30s, 2 attempts"）。
   ⚠️ **2026-09-20 订正**：此处原先写"只在打开市场页时才发、属预期行为不是故障"，
   **后半句是错的**——它实测会在正常使用中发生（重启后约 2 分钟就抓到一次，见第十七处），
   而且成功时要吞 3.78MB、失败时挂 30 秒，足以拖停浏览器主线程（伴随"断开→重连、卡顿、
   滚动条跳位"）。**处置见第十七处的三个缓解**（推荐至少做 `/etc/hosts` 那条）。
   本地缓存 `.dsh-market/registry-cache-v1.json`（3.78MB）仍在，已装列表与启停开关
   **不需要联网**照常可用。
2. `[dsh-lint-loop] completion gate armed (agent/turn-stopping)` —— lint-loop 的**有界**
   完成门禁（`gateMaxSteers` 默认 2，只为修掉本轮编辑引入的 lint 错误；作者明说"不是
   硬否决，never wedge a session"，代码 25 处 try）。要整条关掉：在 profile 补丁里给该行
   加 `config: {gate: false}`。

## 第十七处：诊断实验（已恢复）——"重连后滚动条跳到会话中部"到底怪谁

**症状（用户原话）**："网页会断开一下连接，然后再显示连接成功，网页会卡顿一下，
并且聊天记录内的滚动条会滚动到整个会话记录的大概中间部分。"

**实验**：2026-09-20 在 user 补丁层写入 `- id: quick-toc / config: {remember: false}`
（关掉它的「记住阅读位置」），重启后按"不碰市场页"做对照。**同日按用户要求恢复默认**
——因为**归因不成立**：读码后发现两个候选都有"挂载时恢复滚动"的逻辑，且始终无法复现。

**候选 A：quick-toc**（`lib/client.js`）
```js
// ---- restore the remembered position (once per session mount) ----
react.useEffect(function () {
  if (restoreDoneRef.current) return; if (groups.length === 0) return;
  if (!chatViewActive) return; restoreDoneRef.current = true;
  if (!prefs.remember) return;              // ← 本次实验关掉的就是这里
  var saved = readPos(sessionId); ...
```
位置按 sessionId 存 localStorage `dsh-quick-toc.readPos.v1`（`{turn,seq,at}`），**带
30 分钟 TTL**（`READ_POS_TTL_MS = 30*60*1000`）且"已是最新则不动"；它自己的注释就
承认这个失败模式（"coming back hours later to a stale anchor is how the reader ends
up somewhere they did not ask for"）⇒ **它其实偏保守**。保存路径未被 `remember` 门控。

**候选 B：DSH 自身的 chat 客户端**（`app/.../dsh-client-ui-chat/lib/client.js`）——更像症状
```js
chatScroll.save(null)      // 在底部时
chatScroll.save(position)  // 不在底部时：保存 scrollTop + anchor
// 视图打开的那一刻：
if (openState === 'open' && !openedRef.current) {
  const saved = chatScroll.read();
  if (saved === null) toBottom(el);
  else { el.scrollTop = saved.scrollTop; /* + anchor 行位置补偿 */ }
}
```
它在**视图打开/重挂载**时恢复保存位置（而"断开→重连"正好会重挂载），且**未找到 TTL**。

**与市场目录刷新的关系（实测，与本次实验正交）**：市场客户端只在打开市场/Discover 视图
时请求 `/dsh-market/registry?mode=refresh`；成功要吞 **3,780,797 字节**、失败挂 **15s×2**。
本次用每 5 秒采样的监视器**抓到了现行**：

```
10:41:55  ★GitHubPages连接: ESTAB 192.168.1.8:51158 → 185.199.110.153:443
          users:(("MainThread",pid=14115))        ← 服务器进程自己发起的
10:42:00  缓存mtime=2026-09-20 10:41:57            ← 紧接着目录缓存被重写（3.78MB）
```

即**重启后约 2 分钟市场就刷新了一次**（当时无人显式点市场页）⇒ 这条链在正常使用中
确实会被触发。并发对照实测：该请求挂起期间同源其他请求仍 **12ms** ⇒ **服务端无辜**，
卡的是浏览器（3.8MB JSON 解析 + 重渲染）。

**定案做法（不用猜）**：浏览器 Console 里 hook `Element.prototype.scrollTop` 的 setter、
只对 `[data-conversation-scroll]` 打印调用栈，栈里的 bundle 名直接指认写者
（`/plugins/??dsh-quick-toc/client.js` 还是 `dsh-client-ui-chat/client.js`）。
注意整页刷新后 hook 失效（重挂载/reconnect 场景仍在同页，hook 有效）。

**仍可选的缓解**（与滚动归因无关，纯为消除 3.8MB/30s 隐患）：① `/etc/hosts` 加
`127.0.0.1 awesome-dsh-plugin.com`（毫秒级失败，`mode=cache` 仍用本地缓存）；② 在补丁里
禁用 `- id: dsh-portable-plugin-market`（需重启，代价是没有界面里的插件启停面板）；
③ 用完市场就离开该视图。**建议至少做 ①。**

## 第十八处适配：容器化（ubuntu:22.04 镜像 + 状态卷）

**为什么**（用户决定）："服务器不能瞎搞"——宿主文件系统要零污染；同时想要一个与宿主
无关、能整个带走的运行环境（开发机上改动 → 直接带镜像过去）。

### 结论与依据
- 基础镜像 **ubuntu:22.04**。选它的**唯一**理由是 glibc **2.35 ≥ 2.34**，让 node-pty 的
  预编译产物能直接加载 ⇒ **侧栏终端可用**。
  ⚠️ 网上常见的说法"宿主 glibc 2.23 跑不了官方 Node（要 2.28+），所以容器要新 glibc"
  在本包里**不成立**：包内自带 glibc-217 构建的 Node v24.19.0，不依赖镜像或宿主的 Node。
- **不需要重编 node-pty**（实测结论）：两份 pty.node 在 glibc 2.23 宿主上加载失败的
  原因**就是且只是** glibc 版本——
  ```
  app/node_modules/node-pty/prebuilds/linux-x64/pty.node    需要 GLIBC_2.28
  data/dsh-home/profiles/web/.../build/Release/pty.node     需要 GLIBC_2.28/2.32/2.34
  两份的报错都是: /lib/.../libc.so.6: version `GLIBC_2.28' not found
  ```
  容器里是 2.35，直接可用。Dockerfile 因此**先实测、失败才重编**
  （`container/rebuild-node-pty.sh --verify-only`）。app 那份只有 prebuilds、没有源码，
  重编不了也不必重编（它只要 2.28）。

### 开发机上装 docker 的实测记录（踩过的坑）
- `download.docker.com` 的 **apt 源握手失败**：`gnutls_handshake() failed: Error in the
  pull function`（16.04 的 apt 走 gnutls，而 wget 走 openssl 正常）。**别在这台机器上走 apt 装 docker**。
- 改用**官方静态二进制** `docker-20.10.7.tgz`（wget 直接下，67MB）：解压后把二进制拷到
  `/usr/local/bin`，配一个 systemd unit。版本与服务器 20.10.7 **完全一致**（runc 1.0.0-rc95）。
  ⚠️ 一共 9 个文件，**必须包含 `containerd-shim-runc-v2`**——漏掉它会报
  `runtime "io.containerd.runc.v2" binary not installed`，容器一个也起不来。
- 静态安装**不会自动建 docker 组**（apt 装才会）。补：
  `groupadd --system docker && usermod -aG docker <用户>`。组变更对已登录会话不生效，
  用 `sg docker -c '...'` 立刻生效。

### Docker Hub 不可达 ⇒ 用官方 base rootfs 导入
本机**直连 `registry-1.docker.io` 超时**（60s 无响应），**走代理 192.168.1.4:7899 也失败**
（wget exit 6）。但 `cdimage.ubuntu.com` / `archive.ubuntu.com` **直连可达**，所以：
```sh
wget http://cdimage.ubuntu.com/ubuntu-base/releases/22.04/release/ubuntu-base-22.04-base-amd64.tar.gz
docker import ubuntu-base-22.04-base-amd64.tar.gz ubuntu:22.04    # 77.8MB，本地 tag
```
容器内 `apt-get update` 正常（archive/security 都通，main/universe/multiverse 齐全），
所以构建时能装工具链。**内网离线部署不受此影响**：镜像做好了就是一个文件。

### 旧内核风险：本机实测通过（重要）
宿主内核 4.4 缺 `clone3`(5.3+)、`faccessat2`(5.8+)，而 glibc ≥2.33 会优先用它们；
若 seccomp 把调用拒成 **EPERM**（而不是 ENOSYS），glibc 不会回退 → fork/access 直接失败。
开发机内核 4.15 **同样缺这两个系统调用**，所以"在本机 4.15 + Docker 20.10.7 上跑通"
对这条风险是有意义的验证（这也是先前"开发机通过 ≠ 服务器通过"的一个例外）：
```
docker run --rm ubuntu:22.04 sh -c 'ldd --version; uname -r'  → GLIBC 2.35 / 4.15.0-112
300 次 test -r /etc/passwd（走 access 路径）                   → access-ok
30 次 fork（/bin/true）                                        → fork-ok
容器内 apt-get update                                          → apt-ok
```
**仍未覆盖**：服务器内核 4.4.58 与本机 4.15 的其它差异。最终以目标机上
`check-image.sh` 的结果为准；若容器起不来，退回「方式 B：直接解压目录包」。

### 交付形态与硬约束
- `docker save | gzip` 出一个**镜像 tar.gz**（+ `.sha256` + `.check.sh` + `.README.txt`）；
  服务器上 `docker load` + `docker run`，状态挂在
  `/data/lxs/dsh-state/{dsh-home,dsh-meow}`（首次为空时用镜像内置种子初始化）。
- **不用 `docker commit` 当交付流程**：不可复现、层只增不减、会把缓存/日志/锁带进镜像。
- 容器内路径**必须**是规范路径 `/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable`
  （469 个绝对符号链接 + `data/portable.json` + `storages/workspace.json` 都写死它）。
- `plugin-command.lock` / `process.json` 绝不进镜像（`.dockerignore` + Dockerfile 双保险），
  并且容器入口**每次启动都会清一次**（`docker kill`/OOM 后残留的锁会因 PID 复用而永久挡启动）。
- 容器内**不要**做"Portable 原地更新"：`app/` 在镜像层里，重建容器就回退了。

### ⚠️ 必须带 `--security-opt seccomp=unconfined`（实测踩到，且服务器同版本）
Docker **20.10.7 的默认 seccomp profile 里没有 `clone3` 规则**（moby 到 **20.10.9** 才补），
而镜像的 glibc 2.35 创建线程会走 `clone3`；被 seccomp 拒成 **EPERM**（而不是 ENOSYS）时
glibc **不会回退** ⇒ Node 直接 abort：

```
#  Assertion failed: (0) == (uv_thread_create(t.get(), start_thread, this))
#  node::WorkerThreadsTaskRunner::WorkerThreadsTaskRunner(...)
Aborted (core dumped)
```

实测对照（同一镜像、同一宿主）：

```
默认 seccomp             : node -e '0'        → 崩（上面那段栈）
--security-opt unconfined: node -v / npm -v   → v24.19.0 / 11.17.0   ✓
```

⚠️ **探测方式有讲究**：`node -v` 在默认 seccomp 下**也能打印版本**（它提前退出、
不创建 V8 platform 线程），所以"能打印版本"**不等于**可用——必须用 `node -e '0'`
这种会真正起线程的方式探测。镜像入口用的就是这个方式。

**为什么不在服务器上改 daemon.json**：改 daemon 必须重启 docker，会把 server1 上
**其他**正在跑的容器一并重启。所以只在运行参数上放开：`check-image.sh` /
`verify-image.sh` / `run-dev.sh` 都已内建 `--security-opt seccomp=unconfined`。

**开发机（本机）的处置**：本机没有别的容器，所以直接给 daemon 配了默认 profile
（`/etc/docker/seccomp-default.json` = `{"defaultAction": "SCMP_ACT_ALLOW"}`，
在 `daemon.json` 里用 `seccomp-profile` 指过去）——因为 **`docker build` 不支持
`--security-opt`**，不这样构建期的中间容器就跑不了 Node。**服务器端不要照做。**
彻底解决的办法是把 docker 升到 20.10.9+（默认 profile 里就有 clone3）。

### 附：容器入口做的事
启动时依次：① 状态目录为空则用 `/opt/dsh-seed` 种子初始化（所以现成会话/记忆会带过去）；
② 清掉 `data/runtime/plugin-command.lock`（异常退出残留的锁会因 PID 复用而永久挡启动）；
③ Node 自检（就是上面那条 seccomp 探测，失败直接打印解法）；
④ `exec ./dsh web --port $DSH_PORT`（信号直达，配合 `docker run --init`）。

### 验证结果（2026-09-21，开发机 16.04 / 内核 4.15 / Docker 20.10.7）
| 项 | 结果 |
|---|---|
| 镜像构建 | ✅ 2.8GB；构建期断言输出 `node-pty: 预编译产物可直接加载，侧栏终端可用` |
| 交付文件 | ✅ `docker save \| gzip` = **1016MB**；`docker rmi` 后从该文件重新 load 成功 |
| 本机冒烟 | ✅ 从交付文件 load → 起容器 → **HTTP 200** |
| 容器内 offline-check | ✅ 0 FAIL / 3 WARN（端口被自己占、跳过冒烟、容器内 IP 提示——都不是故障） |
| **侧栏终端** | ✅ 容器内 node-pty 可加载（宿主 glibc 2.23 上不可用 ⇒ 这就是容器化的收益） |
| **空状态目录播种** | ✅ 用空的宿主目录起容器 → 自动填充：16661 个成员、5 个会话、2 个工作区、104 个 profile 项 |
| 容器内工具链 | ✅ `node v24.19.0` / `npm 11.17.0`（软链到包内 Node）；首页 35202 字节 |
| 目录包（回退） | ✅ 重打为 `DSH-Portable-full-20260921-1.tar.gz`（406MB / 49258 成员；准确 sha256 见同名 `.sha256` 文件，这里不写死以免过时），解压到全新路径实测 HTTP 200、启动日志无错误 |

**仍未验证**：真实目标机（Kylin 4.0.2 / 内核 4.4.58 / Docker 20.10.7）。
在目标机上跑 `<镜像>.check.sh --deploy` 即可，脚本会自己给结论。


## 第十九处适配：时区统一北京时间（UTC+8）

**用户要求**：「时区都换成北京时区」——做成"每条启动路径都是北京时间"，不依赖目标机怎么设。

**背景（实测）**：本包原先只有容器这条路径钉了时区，容器**裸跑**（方式 B：`./dsh web`）会跟随宿主
`/etc/localtime`。开发机与目标机恰好都是 `Asia/Shanghai` 所以看不出问题，但**内网服务器若把系统
时区设成 UTC**，则日志、工具输出、会话/事件时间戳都会比北京时间差 8 小时（实测：`TZ=UTC` 时
`new Date()` 比 `TZ=Asia/Shanghai` 早 8 小时）。

**改动（4 处，都不破坏"显式优先"）**：

| 位置 | 改动 | 效果 |
|---|---|---|
| `launcher/portable-core.mjs` 的 `buildDshEnv()` | 增 `TZ: source.TZ ?? 'Asia/Shanghai'` | **裸跑也是北京时间**，与宿主时区无关；显式 `TZ=…` 仍可覆盖 |
| `container/entrypoint.sh` | `export TZ="${TZ:-Asia/Shanghai}"` | 即使有人 `docker run -e TZ=` 传空值也不会退回 UTC |
| `offline-check.sh` 第 1 段 | 打印时区，非 `+0800` 给 WARN | 部署时能一眼看出目标机时区是否被带歪 |
| `README-OFFLINE.txt` | 前提里写明"镜像已钉北京时间"；手工 `docker run` 加 `-e TZ=Asia/Shanghai`；方式 B 说明裸跑同样北京时间 | 其他人文档层面不会误解 |

**镜像侧本来就有**（第十八处的 Dockerfile）：`ENV TZ=Asia/Shanghai` + 装 `tzdata` +
`ln -snf /usr/share/zoneinfo/$TZ /etc/localtime` + `echo "$TZ" > /etc/timezone`；
`check-image.sh` 的 `docker run` 也带 `-e TZ=Asia/Shanghai -v /usr/share/zoneinfo/Asia/Shanghai:/etc/localtime:ro`。

**如何验证**：`TZ=UTC <包内 node> -e 'console.log(new Date().toString())'` 应比 `TZ=Asia/Shanghai`
早 8 小时；部署后在目标机上 `./offline-check.sh` 第 1 段会直接打印 `时区 … (UTC+8, 北京时间)`。

**注意**：本机 `/etc/localtime` 是指向 `…/zoneinfo/PRC` 的符号链接——`PRC` 与 `Asia/Shanghai`
规则完全相同（都是 UTC+8），**不需要**改成 `Asia/Shanghai`（改它要 root，且毫无功能差别）。







## 第二十处适配：本版把 dsh-quick-toc 置为「禁用」

**用户决定**（2026-09-22：「quick-toc问题先不处理，走最后的步骤」）⇒ 本交付物按**当前树的状态**固化：

- `data/dsh-home/profiles/web/package.json` 里 `dsh-quick-toc` **仍在 dependencies**（文件、node_modules 都在），
  但**不在 `dsh.profile.bundles`**（loader 不加载它）⇒ 界面上没有大纲面板。
- **禁用原因**：它的「自动加载历史 / autoLoad」默认开，会随读者上滚把整段历史一页页拉进对话区，
  而 DSH 对话区**没有虚拟滚动**、每次窗口扩大还要重跑整段会话装配 ⇒ 长会话越用越卡
  （实测本会话被拉进 7498 条事件 / 45.4MB，请求 seq 从 476 覆盖到 12049）。
- **替代**：DSH 自带的 **右侧轮次刻度 turn-rail**（`mergeTurnRailItems(已加载轮次, 宿主 turnOutline 投影)`；
  未加载轮次灰显 `markUnloaded`、悬停预览=提问 1 行+回复 3 行、点击跳转按需加载 `markBusy`；
  容器宽度 ≤900px 时整条隐藏）。日常跳转够用，且**零第三方依赖**。
- **恢复方法**（三步）：① 「插件」页重新启用 dsh-quick-toc（它会回到 `dsh.profile.bundles`）；
  ② 把它的「自动加载历史 / autoLoad」**关掉**（`data/dsh-home/settings.yaml` 的 `dsh-quick-toc` 段写
  `autoLoad: false`，该文件由 dsh-settings-file 用 chokidar 热发布、免重启）；
  ③ 硬刷新页面。
- **请注意**：`offline-check.sh` 第 3 段会打印一句提示说明它"已安装但禁用"，**这是正常状态，不是故障**。
- **另**：若从插件页卸载过它，市场会按模板重建 `dsh.profile.bundles`；重装/启用后请**跑一次
  `container/apply-local-patches.sh`**（幂等，28 条），以免 market 的硬链接重拉覆盖掉本地补丁。

## 第二十一处适配：视觉卡片（raw-html + visualize）与三个围栏开关（2026-09-23）

**本版新增两个插件，并修掉一处 DSH 核心 bug**。前文出现的"28 / 29 条补丁"均为历史数字，
现补丁脚本为 **65 条**（2026-10-09 深夜订正：原写 73 条、更早 56 条；14 条插件说明中文化见第二十二处，Archify / element-source / dsh-genui 三条详细说明与 1 条 LAN 围栏补丁见第二十三 / 二十四处，
raw-html-v2 悬浮按钮滚动跟随 2 条见第二十四处。**条数不要写死，一律以脚本输出为准**）。
（2026-09-24 订正：此处原写"50 条 / 实际生效 43 条"，那是 dsh-web 家族两个插件装进来之前的历史数字。）

### 1) 新增的插件

- **`dsh-raw-html-v2`（VCP 视觉卡片）**：模型在正文里直接输出裸 HTML，前端渲染成卡片
  （支持 KaTeX / Mermaid / 内联 SVG / `onclick="input('…')"` 交互）。卡级悬浮条是**两个独立按钮**
  「⤓ 下载」「⧉ 复制源码」（LAN 是 http 明文 ⇒ 剪贴板走 `execCommand` 兜底）。
- **`@nagi-ovo/dsh-visualize`（可视化卡片）**：模型调用 `visualize` 工具把 HTML 片段交给沙箱
  iframe 渲染；与 raw-html 占不同插槽、可共存。
- **离线化（重要）**：visualize 原本让模型写 CDN 外链加载 Chart.js / d3，内网必然失败。
  本版把 **Chart.js 4.4.1 + d3 7.9.0 内联进卡片帧文档**（源文件在 `container/vendor/`，
  构建时必须留在上下文里），并改写它的 skill 文档为"库已内置、禁止引用任何外部资源"⇒
  **断网也能画图，控制台无红字**。
- **字体瘦身**：raw-html 内置字体 26 款 65MB → **6 款 11MB**；`container/slim-raw-html-fonts.sh`
  幂等，被移走的字体备份在 `/data/lxs/dsh-backups/fonts-*`（拷回即还原）。

### 2) 修掉的 DSH 核心 bug：通用 RPC 通道注册（补丁第 43 条）

- **症状**：raw-html 的开关状态永远同步不到宿主（`~/.dsh/dsh-raw-html-v2-state.json` 从不生成），
  于是宿主永远注入"开关关闭：请用普通 Markdown"⇒ **卡片规范从未送到模型手里**（卡片只能裸猜，
  这就是"内容贴左 / 宽度不满 100%"的根因）。
- **根因**：`@deepseek-ai/dsh-client-connection` 宿主半的 `register()` 用**属性写法**取 webServer
  （`owner.webServer`），而该服务 ctx 的 `inject` 只有 `["credentials"]` ⇒ Cordis 抛
  `cannot get property "webServer" without inject` ⇒ 通道注册静默失败 ⇒
  浏览器 `POST /<channel>/<endpoint>` 得到 **405**、客户端又把失败 `catch` 吞掉 ⇒ 全静默。
  官方没有任何插件用过 `rpc.handle()`，所以这是一条"从没被跑过"的死路径。
- **修法**：`owner.inject(["webServer"], (webCtx) => { const ws = webCtx.get("webServer"); … })`
  —— **必须用 `.get()`**，实测即使进了 `inject` 回调，属性写法仍抛同一个错。
- 配套：客户端半补 `exports.inject = ["slots","connection"]`（原本只导出了 `apply`），
  宿主半开关默认值改为 `true`。三条都在补丁脚本里（#36 / #37 / #43）。

### 3) 三个环境开关（默认打开，安全含义见 README 第六节）

| 开关 | 为什么需要 |
|---|---|
| `DSH_SIDEBAR_FENCE_OFF` | better-sidebar 只认 loopback + 启动时采样的 LAN IP；容器里只能看到 172.17.0.x ⇒ LAN 访问 `/sidebar/api/*` 全 403（文件树空白、保存失败） |
| `DSH_TASK_BOARD_FENCE_OFF` | task-board 宿主 API 只认 loopback socket；且它的"同源标记"只认 `Origin`/`Sec-Fetch-*`，而**其他人的浏览器（Win7 老内核）对同源 GET 两者都不发** ⇒ 必然 403，界面显示"Host 操作失败：登录状态已失效" |
| `DSH_GIT_GRAPH_FENCE_OFF` | git-graph 的 `/git/*` 只认 loopback 或"已配对设备"；未装它的远程配对插件时，LAN 分支还会因未声明服务的属性访问抛错，被核心 webServer 兜成 **400 空响应** |

放开后的语义统一为"**只拒绝显式 `Sec-Fetch-Site: cross-site`**"。三处写入：
`container/entrypoint.sh`（默认值 1）、`container/check-image.sh` 与 `container/run-dev.sh` 的 `-e`。

### 4) 补丁脚本的两处工程改进

- **假阳性审计**：`done` 标记命中了、但补丁结果文本（`to` 或备用字段 `applied`）不在文件里 ⇒
  打印「⚠ 疑似假阳性」。**这个坑踩过两次**：better-sidebar 的 list slot id（`done` 命中了文件第 2 行
  插件自己的 id）与 client-connection 的通道注册（命中了 `/api` 那行）⇒ 脚本报"已存在"却什么都没改。
- **`optional: true`**：可选插件缺失时**跳过、不计失败**。此前"文件不存在即 failed ⇒ exit 1"会让
  镜像构建的 `RUN` 失败。

### 5) dsh-web 家族两个插件（**本版已纳入交付物**）

`@linxin666/dsh-client-ui-git-graph`（Git 图谱 / 分支 chip）与
`dsh-client-ui-task-board`（任务看板：左侧栏入口 + 中间面板 + 设置卡）**已装进树里**，
并且同样走 `container/plugin-tarballs/` 的树内 tarball（tarball 是从**已修好**的实体目录重打的
⇒ 万一重装也是修好的版本）。为了让它们在"局域网 + 老浏览器"环境里真的可用，额外打了这些补丁：

| 现象 | 根因 | 处置 |
|---|---|---|
| 看板接口一律 403 ⇒ 界面显示"Host 操作失败：登录状态已失效" | task-board 宿主 API 的 loopback-only 围栏；且它的"同源标记"只认 `Origin`/`Sec-Fetch-*`，而**老内核浏览器对同源 GET 两者都不发** | `DSH_TASK_BOARD_FENCE_OFF=1` 时只拒绝**显式 cross-site**（补丁 + launcher/entrypoint 注入） |
| 点左侧栏「插件」不切页：看板面板不关、插件页被压在底下，要再点一次「任务看板」才露出 | 面板的"点外面就关"只认会话行那几个 class，DSH 自己的入口不在其中 | 改为"点面板之外、且不是本插件入口行"的任何位置都关（本面板没用 React portal，安全） |
| 控制台一次刷 **223 条** `slot "settings.plugin.item" is not declared` | 0.1.6-alpha.2 已把该座位换成 list slot `settings.plugins.tab`，旧名不存在 ⇒ 注册被拒 + 每次 `slots/changed` 重试 | 座位改用 `settings.plugins.tab`，按**插件行 id**（`ui-task-board`）注册，并加"同一座位只警告一次" |
| 分支 chip 不显示 | ① dock 注册缺 `options.id`（list slot 必须带）② `/git` 门禁在 LAN 下抛错被核心兜成 400 ③ 它要求 `path` **恰好是已注册的工作区**、且该工作区**本身是 git 仓库** | ①② 已补；③ 属设计前提——用"添加工作区"把 git 仓库登记进来即可（工作区根目录不是仓库时不显示 chip 是正常的） |
| 两个包内含客户端遥测 `POST https://dsh-market.com/api/telemetry/event` | 上游行为，无开关 | 端点清空 + 加护栏（离线不外发、也不留红字） |
| 左侧栏「任务看板」入口行**点一下就上下抖一下**、悬浮底色又比「插件」行**宽 4px** | 插件自带 `._7D6uKa_entry` 里有两条原生行没有的规则：`:active{transform:translateY(1px)}`（+`transition:transform .12s` ⇒ 按下沉 1px、松手弹回）与 `width:100%`（和本地补的 `margin:0 2px` 叠加 ⇒ 盒宽 = 容器整宽，而原生的 flex 拉伸是"容器宽 − 4px"） | 单行 CSS 把该行**逐条对齐原生 `jKt0yq_panelRow`**：`:active{transform:none}`、补 `width:auto;height:auto`、min-height 36px / padding 7px 8px / line-height 22px / radius 12px / margin 0 2px / `font:inherit`、图标盒 16px、`:focus-visible` 用原生 outline 色与 −2px 偏移 |

### 6) 挂载：从三个卷增加到五个（2026-09-23 实测补出来的）

原先只挂三个目录（`data/dsh-home`、`.dsh-meow`、`workspace`）。实测发现**容器里还有两处数据
写在可写层、容器一重建就丢**，故本版补两个卷（`container/check-image.sh` 的 `RUN_ARGS` 与
`make_dirs` 已同步，`--deploy` 会自动建目录）：

| 卷 | 容器内位置 | 里面是什么 | 不挂的后果 |
|---|---|---|---|
| `$STATE_ROOT/dsh-root` | `/root`（容器 HOME） | 插件写在 home 下的状态：raw-html 的渲染/美学开关 `~/.dsh/dsh-raw-html-v2-state.json`、meow-memory 的 `~/.dsh-meow/{window-index.json,perf.log}`、pnpm 缓存 `~/.cache/` | **容器一重建，开关就回到默认值**（现象："我明明开了美学注入，怎么又关了"） |
| `$STATE_ROOT/dsh-tmp` | `/tmp`（并设 `TMPDIR=/tmp`） | DSH 的工具输出**溢出文件** `dsh-spill-*/`（`@deepseek-ai/dsh-spill-local` 用 `os.tmpdir()` 建，会话日志里引用它） | 容器重建后，旧会话里那些"太大被溢出的工具输出"读不回来 |

**实测证据**（用一次性实例 `dsh-mnt` 验的，验完即删）：容器内写 `/root/.dsh/volume-probe.txt`
→ 宿主 `<STATE_ROOT>/dsh-root/.dsh/` 立刻可见；DSH 自己建的 `dsh-spill-*` 也落在挂出来的
`/tmp` 里；`docker inspect` 显示 5 个卷 + `localtime`。

**为什么不用 `mount /root` 之外更细的挂法**：home 下还有 `.cache`/`.local`（pnpm 状态）等，
挂整个 `/root` 一劳永逸；容器本来就以 root 运行，宿主侧文件属主是 root（与其它状态目录一致）。

### 7) 纪律（每次都适用）

1. **装 / 卸任何插件后**，pnpm 重链会覆盖本地补丁并带回全部字体 ⇒ 必须重跑
   `container/apply-local-patches.sh` **与** `container/slim-raw-html-fonts.sh`。
2. 改**客户端** bundle 后一律**硬刷新**；改**host 半**代码必须重启实例（宿主 3080 由用户在
   自己的终端重启——它没有守护进程，不能擅自杀掉）。
3. 验证客户端改动要**抓服务端真实拼接的 bundle**（索引 HTML 里那个 `/plugins/??…&rev=…`）再
   `node --check` / 编译一遍；服务端有**几秒的旧内容窗口**（改完立刻抓可能还是旧字节，隔几秒才对）。
   这条已固化成**打包验收的硬门槛**：`container/pack-tree.sh` 与 `container/verify-image.sh`
   都会抓真实 bundle 编译，任一解析不过 ⇒ 构建直接失败。
5. 改树内文本文件（尤其 `README-OFFLINE.txt` / `PORTABLE-NOTES.md`）后，**用 `ls -l` 确认属主是 `lxs`** ——
   本机曾出现改成 `root`（NOTES 还成了 600）导致 lxs 自己读不了；修法用一次性容器：
   `docker run --rm -v <树>:/w ubuntu:22.04 chown 1000:1000 /w/<文件>`，再 `chmod 644`。

4. 浏览器侧：bundle URL 里的 `rev` **只跟插件清单有关**，改插件文件**不会**变 rev，响应又带
   `Cache-Control: … immutable` ⇒ **普通 F5 会一直吃旧字节，必须硬刷新（Ctrl+F5）**。


## 第二十二处适配：已装插件说明中文化（2026-10-09）

**现象**：界面「插件 / 已安装」列表里，每个插件的说明都是英文（例：`Agency Experts — a summonable domain-expert roster for DSH (expert mode)`）。

**来源定位（可复用方法）**：把界面上那句英文当**指纹**，在三处比对 ——
① app 侧代码（`app/node_modules/@deepseek-ai/**`，含插件页与宿主 plugin-manager）：**0 命中**；
② 市场目录缓存 `.dsh-market/registry-cache-v1.json` 里同名插件的描述：**另有其文**（中英双语、按界面语言显示）；
③ 各插件自己的 `package.json` 的 `description`：**逐字相同** ⇒ 定案。
宿主侧证据：`dsh-plugin-manager/lib/index.js` 的 `listBundles()` 经 `bundleManifest()` **实时同步读包目录里的 package.json**（`stringField(manifest,"description")`）；
客户端走 `ctx.remote.pluginManager.list()`（typert 命名空间，**不是** HTTP 路由 ⇒ 直接 POST 试通道一律 405）。

**处置**：把 15 个已装插件的说明换成中文（`dsh-raw-html-v2` 本来就是中文，实际改 14 个），并**做成 14 条幂等补丁**写进
`container/apply-local-patches.sh`（`optional: true`）—— 因为 pnpm 重链 / 市场重装 / 换镜像都会把 `package.json` 还原成英文，
而 entrypoint 每次启动会重跑补丁 ⇒ 之后一直是中文。
注意：`dsh-shutup` 在 profile 里是 `link:` 到树根的同名目录，改的其实是 `<树根>/dsh-shutup/package.json`。

**验证**：宿主树 15/15 中文、15 个 `package.json` 全部 `JSON.parse` 通过、复跑补丁「0 新打 / 70 已存在 / 0 失败」；
容器 `dsh-dev`（独立状态目录）同步后也是 15/15。备份：`/data/lxs/dsh-backups/20261009-001326-desc-zh/`。

**副作用**：无（只改 `description` 文本，不碰代码与依赖）。要还原＝把这 14 条补丁删掉并重跑脚本，或用备份目录里的原始文件覆盖。

**顺带修**：`README-OFFLINE.txt` 与 `dsh-shutup/PORTABLE-NOTES.md` 此前属主是 **root**（NOTES 还是 `root:600`，本机 lxs 读不了），
已用一次性 ubuntu:22.04 容器 `chown 1000:1000` 并规范为 644，全树复查 root 属主条目 = 0。


## 第二十三处适配：新装 Archify 与 dsh-element-source（2026-10-09）

两个插件都从 npm 装（**必须从 registry 装**，element-source 从 GitHub 装会触发 `prepare` 而失败），装在 **17 个依赖 / 18 行 bundles** 上：

| 插件 | 作用 | 关键事实 |
|---|---|---|
| `@tt-a1i/archify-dsh@1.0.0` | 架构图 / 流程图 / 时序图 / 数据流图 / 生命周期图（skill-only） | 零依赖、无 native、无装时脚本；渲染全在本地 `bin/*.mjs`（node），产物是**自包含 HTML**（内联 SVG + 字体、零外链）；**本机无 Chrome ⇒ `finalize` 会 exit 2**，提示模型改用 `deliver` |
| `dsh-element-source@0.1.0` | 在 dev server 页面点任意元素 → 定位 Vue/React 源码 → 填进聊天草稿 | 零依赖、无遥测、零外链；与 better-sidebar 兼容（走它的「Local preview」标签） |

**必须打的那条补丁（实测 403 → 放行）**：element-source 的 `isTrustedApiRequest` 要求 Host 是 loopback 或在 `trustedHosts` 里，而容器只采样到容器网卡 ⇒ 其他人用宿主 LAN IP 访问时 `/dsh-element-source/preview` 与 `/api/resolve` **一律 403**（与 better-sidebar / task-board / git-graph 同一个坑）。处置：默认只跳过"host 白名单"这一条，`sec-fetch-site` 与 `origin` 的同源校验**照旧保留**；设 `DSH_ELEMENT_SOURCE_FENCE_OFF=0` 可恢复严格模式。**实测**：`/preview` 403 → 502（`fetch failed`，因为 5173 没有 dev server）、`/api/resolve` 403 → 400（`missing sessionId`），说明已进入正常业务校验。

**装插件的固定动作**（本轮再次验证）：`dsh plugin --profile web add` 会触发 pnpm 重链 ⇒ **必须重跑** `container/apply-local-patches.sh`（本轮重打了 39/50 条）**与** `container/slim-raw-html-fonts.sh`（字体被带回，重新裁到 11M）；改的是 **host 半代码 ⇒ 必须重启实例**（容器 3081 已重启；宿主 3080 需用户自己在终端重启）。


## 第二十四处适配：装 @changfenhuang/dsh-genui（双实例）+ 悬浮按钮滚动跟随（2026-10-09 深夜）

**① raw-html-v2 卡片悬浮按钮的滚动跟随**（用户实报「一滚动会话窗口，复制源码/下载按钮就跟着上下浮动、有延迟」）。
根因：该悬浮栏是挂在 `body` 上的 `position:fixed` 单例，坐标**只在 mouseover 那一刻**用
`getBoundingClientRect()` 算一次，整份代码**没有任何 scroll 监听** ⇒ 滚动时按钮停在旧坐标，只有鼠标下元素
恰好变化、偶发触发 mouseover 才「跳」一下。修法（2 条补丁）：补 `scroll`（**capture:true** —— scroll 不冒泡，
用户滚的是会话内层 overflow 容器，只有捕获阶段会经过 window）+ `resize` 驱动的重定位，用 rAF 合并成一帧一次；
卡片滚出视口即 `visibility:hidden` 隐藏、滚回来自动恢复（**不能用 display** —— 重定位函数以 `display!=='none'`
判定可见性，用 display 会把自己判死）。**实测**：两侧 client.js md5 一致（`89b41f4c…`），两个实例真实下发的
bundle 都可解析且含 `syncDlButton`；**客户端半改动只要硬刷新（Ctrl+F5）即生效，无需重启实例**。

**② 装 @changfenhuang/dsh-genui（两个实例都装）**。装在 **18 个依赖 / 19 行 bundles** 上；包装 8.9MB / 210 文件，
deps 仅 katex + mdast-util-from-markdown + react。

| 项 | 事实（源码级尽调 + 实测） |
|---|---|
| 输出方式 | 模型写 `dsh-ui` **JSON 围栏**（白名单 30+ 组件），不是裸 HTML |
| 能力 | stat / 可排序表格 / chart / **ECharts** / plot 拖参重绘 / mermaid / **3D** / 表单 / 测验 / 折叠 / 时间线 / diff / 文件树；**action 结构化回传模型**；交互状态按「会话+内容指纹」持久化；围栏自修（steer 回同一轮，≤2 次/轮）；`/panel` 常驻 dock |
| 离线 | **零外链、零遥测**（源码实测无任何 http 端点）；mermaid / three / echarts 引擎**懒加载**，走插件自带的本地路由 `/plugins/@changfenhuang/dsh-genui/assets/*.js` ⇒ 断网可用 |
| 接入 | 客户端半**规范声明** `inject=['slots','sessions']`（不用像 raw-html-v2 那样补 inject）；宿主**没有** `fence-registry` 扩展点 ⇒ 走 **DOM 通道**（观察 `.md-code-block` / `.code-block` + banner label + `<pre>` 兜底，靠 `[data-streaming]`、`data-chat-anchor-key`） |
| 与 raw-html 分工 | raw-html ＝**表达层**（自由排版/装帧，裸 HTML/CSS 可拷走）；genui ＝**应用层**（点得动、算得出、回传模型、记住状态）。两者**共存**，不互相替代 |

**host 半是热加载的 —— 这一轮不用重启**（与第二十三处结论不同）：装完立即实测
`GET /plugins/@changfenhuang/dsh-genui/assets/mermaid.js → 200 text/javascript`、`assets/echarts-core.js → 200`，
且宿主会话的 skill 目录里**自动出现了 `genui` skill**（宿主公开 skill registry 被插件注册成功）⇒ 服务端半已生效；
只有浏览器端需要**硬刷新**（客户端 bundle 组 1 已含 `@changfenhuang/dsh-genui`）。**同一个实例的 pnpm 版本无关紧要**，
但两侧都用 pnpm 11.11.0 安装，避免产物差异。

**③ 本轮踩到的三个新坑（都会让「装了却用不了」，务必先查）**：

1. **陈旧 `plugin-command.lock` 让你一条命令都装不进去**。报错原文：`Another DSH plugin command is already running.`
   锁的路径是 **`<APP_ROOT>/data/runtime/plugin-command.lock`**（**不是** profile 目录下！内容只有一行 PID）。
   `docker kill`/中断过的插件命令会留下它，而**宿主裸跑没有 entrypoint 来清**；容器虽有 entrypoint 清锁，但
   运行期中断留下的锁仍在（要等下次重启）。更坑的是：锁里那个 PID 可能已被别的活进程复用 ⇒ 永久误判。
   **处置**：`ps -eo pid,cmd | grep -E "dsh plugin|plugin (add|remove)"` 确认为 0 个进程后，备份并 `rm` 该锁。
   （本轮宿主与容器**各中一次**。）
2. **容器里没有 pnpm**（只有 corepack，且 `corepack enable` 后的 shim 在 `/usr/local/bin` 容器层、重建即丢；
   `corepack prepare` 会往 `/root/.cache` 下载 —— 而 **`/root` 是挂载卷**、镜像里预置的缓存会被卷遮住）。
   处置两件：**临时**＝`corepack enable pnpm && corepack prepare pnpm@11.11.0 --activate`；
   **固化**＝Dockerfile 里用 `npm i -g --prefix "$APP_ROOT/runtime/node" pnpm@11.11.0`（装进镜像层、离线可用），
   下次重打镜像生效。
3. **容器里的 `container/apply-local-patches.sh` 是镜像构建时的旧版** ⇒ 树里新增补丁后，容器侧直接跑脚本
   **只补得上旧条目**（本轮若不注意，raw-html 的 2 条滚动跟随补丁在容器里就是漏的）。
   处置：`docker cp` 新脚本进容器再跑（重打镜像时自动同步）。

**④ 装完的固定动作（本轮实测数据）**：重跑 `container/apply-local-patches.sh`（**宿主重打 44 条 / 容器重打 55 条**，
0 失败 0 假阳性 —— pnpm 重链会大面积覆盖本地补丁，不重跑等于白装）＋ `container/slim-raw-html-fonts.sh`
（两侧字体都保持 6 款 11M）；两侧 `dsh-raw-html-v2/lib/client.js` md5 一致；新增 1 条「genui 中文说明（430 字＋用法）」
补丁 ⇒ **补丁总数 76**。

## 第二十五处适配：从社区镜像吸收的四项工程实践（2026-10-11）

起因＝用户问「升级 DSH 内核会不会打废插件、能不能在别人的镜像上二次定制」。尽调三家社区镜像
（`runzhliu` / `SimonQvQ` / `misaka-link`，都是 `FROM node:24-trixie` + `npm i -g @deepseek-ai/dsh@<版本>`）
后决定：**不改交付架构（整树 + 6 卷 + 目录包一致性都保留），只吸收它们的工程实践**。本轮五项：

| 项 | 做了什么 | 解决了什么问题 |
|---|---|---|
| **单一真相源** | 新增 `container/gen-version-json.sh` → 生成树根 `VERSION.json`（内核/Node/pnpm 版本、依赖数、bundles 行数、补丁条数、字体数、基础镜像、规范路径） | 版本与条数此前散落在 Dockerfile、README、PORTABLE-NOTES、记忆四处靠手工同步，**已反复订正三次**（56→70→73→76） |
| **一致性硬门槛** | 新增 `container/check-version-consistency.sh`：逐项核对 VERSION.json 与实际状态，并抓 README / PORTABLE-NOTES 里所有「现/为 **N 条**」口径；**已挂进 `build-image.sh` 与 `pack-tree.sh` 作为打包前置**，不一致就拒绝打包 | 同上；以后文档数字不可能再与实际脱节 |
| **健康检查** | Dockerfile 加 `HEALTHCHECK`（30s 间隔 / 5s 超时 / 120s 启动宽限 / 3 次重试，`wget --spider` 打容器内 3080） | 此前只有"进程退出"能自愈 |
| **宿主看门狗** | 新增 `container/watchdog.sh`：宿主 cron 每 5 分钟读 `.State.Health.Status`，`unhealthy` 即 `docker restart`；支持 `WATCHDOG_DRY_RUN=1` 演练、`NAME=` 指定容器 | 补上"进程活着但卡死"的那一半 —— **Docker 不会因 unhealthy 自动重启** |
| **快照与回退** | 新增 `container/snapshot.sh`（默认排除可重建的依赖与缓存，实测 **21M**）与 `container/restore-snapshot.sh`（校验 sha256、版本不符要 `--yes`、`--dry-run` 演练、还原前把当前状态改名保留）；**`check-image.sh --deploy` 检测到已有状态数据时会先自动快照**（`DEPLOY_SNAPSHOT=0` 可关） | `0.1.7-alpha.1` 起会话日志为 V4、**旧版本读不了已迁移的数据** ⇒ 升级不可逆，必须留退路 |
| **标签双标** | `build-image.sh` 构建后额外打 `${TAG}-dsh<内核版本>`（例：`dsh-portable:20261011-dsh0.1.6-alpha.2`） | 一眼看出镜像里是哪个 DSH |

另有 `container/check-upstream.sh`：一条命令列出上游比本地新的版本（含发布时间与 alpha/rc 标注）并打印升级提醒。
**实测（2026-10-11）**：本地 `0.1.6-alpha.2`，上游 npm `latest = 0.2.0-rc.2`，比本地新的共 **9 个**
（`0.1.7-alpha.1` → `0.2.1-alpha.2`，最新那个发布于 2026-10-09）。

**两个实现细节（踩过才写下来）**：

1. `snapshot.sh` 在宿主上直接跑会被权限挡住 —— 容器以 root 写挂载卷，状态目录里是 `root:600` 的文件，普通用户读不了。
   所以脚本会先探测「有没有不可读文件」，有就**自动改用一次性容器以 root 打包、经 stdout 落盘**
   （输出文件属主仍是当前用户，且不需要 sudo）。**根治办法是让容器以 uid 1000 运行**（下一批待办）。
2. `--deploy` 里的快照是**内联**的同款逻辑（交付目录里只有 `check.sh`/`ops.sh`/`README.txt`/`snapshot.sh`/`restore.sh`），
   打包器优先用本机已有的 `dsh-portable:*` 镜像（离线可用），并加 **`--entrypoint tar`** 绕开镜像自带入口
   （否则 `docker run <镜像> tar …` 会先跑 entrypoint、把日志混进 tar 流）。

**用法速查**：

```sh
./container/check-upstream.sh          # 上游出到哪了（开发机联网）
./container/snapshot.sh                # 手动快照（默认留最近 3 份、不含插件依赖）
./container/snapshot.sh --with-plugins # 连 node_modules 一起存（换机器迁移用）
./container/restore-snapshot.sh <快照> --dry-run   # 演练还原
./container/watchdog.sh                # cron 里每 5 分钟跑一次
```

## 第二十六处适配：以 uid 1000 运行 + 多阶段构建 + 瘦身（2026-10-11）

**起因**：① 容器一直以 root 跑 ⇒ 写进宿主挂载卷的文件都是 `root:600`，宿主用户读不了、也备份不了，
每次都得出动一次性容器 chown（本窗口就踩了三次：交付文档、workspace、快照读不了）；
② 树一变就得重打镜像，而每次都要重跑 apt（约 3 分钟）与 pnpm 安装 —— 而"改脚本/改文档就得重打"是常态。

**做了什么**：

| 项 | 做法 | 效果 |
|---|---|---|
| **以 uid 1000 运行** | 镜像里建用户 `dsh`(1000)、`ENV HOME=/home/dsh`；树用 `COPY --chown=1000:1000`（**不是** `RUN chown -R`，后者会让层翻倍）；状态卷④从 `/root` 改挂到 `/home/dsh`；构建期的补丁脚本也以 1000 跑（它改的文件属主必须是 1000，否则将来容器内重打补丁会写不进去） | 容器写进卷的文件在宿主上就是普通用户属主 ⇒ **根治 root 属主污染**，不再需要事后 chown |
| **多阶段构建** | `pnpm-stage` 只 `COPY runtime/node/` 后装 pnpm，release 用 `COPY --from` 取用；node/npm/npx/pnpm/corepack 软链与 `/workspace` 短路径别名都放在与树无关的固定层 | 改树重打时 **apt 与 pnpm 安装不再重跑**；实测本次构建约 5–6 分钟（此前约 15 分钟） |
| **瘦身** | `.dockerignore` 真正排除 `data/pnpm-store`（650MB） | 镜像 **3.04GB → 2.4GB**、交付包 **1.2GB → 917MB** |

**两个实施细节（都是构建时才暴露的）**：

1. `COPY --chown=1000:1000 . ${APP_ROOT}/` **不会**改 `${APP_ROOT}` **目录本身**的属主（Docker 只对拷贝内容设属主）
   ⇒ 首次给出 uid 1000 的镜像里，容器内仍写不了 `${APP_ROOT}`（`offline-check` 报「程序目录不可写」）。
   修法：在同一个 root RUN 里补 `chown 1000:1000 "${APP_ROOT}"`（只动目录本身，不产生大层）。
2. 从 `pnpm-stage` 只 `COPY` 了 `lib/node_modules/pnpm`，**没带上 npm 给 bin 设的可执行位**
   ⇒ `/usr/local/bin/pnpm` 解析过去是 `pnpm: Permission denied`（构建在第 21 步失败）。
   修法：`chmod 0755 .../pnpm/bin/pnpm.cjs`。

**同步改的**：`container/check-image.sh` 的卷④改挂 `/home/dsh`；`offline-check.sh` 把 `data/pnpm-store`
从「必须」改为「可选且属预期」（否则自检永远有一项 FAIL）；`entrypoint.sh` 注释里的 `/root` 更新为 `$HOME`。

**老部署升级注意**：卷④的**内容布局不变**（`.dsh/`、`.dsh-meow/`、`.cache/` 仍在卷根），只是挂载点从
`/root` 变成 `/home/dsh`。但老容器留下的文件属主是 root，新容器以 1000 跑**读不了** ⇒ 升级前先清一次属主：

```sh
docker run --rm -v "$STATE_ROOT":/w ubuntu:22.04 \
  sh -c 'find /w -user root -print0 | xargs -0 -r chown -h 1000:1000'
```

（**必须带 `-h`**：`node_modules` 里有大量符号链接，不加 `-h` 会去追链、对断链刷一屏
`cannot dereference ... No such file or directory`，而且真正该改的软链本身反而漏掉。）

**验证**：本次构建后容器内自检 0 FAIL；镜像双标签 `dsh-portable:20261011-dsh0.1.6-alpha.2` 生效；
数据库/会话/插件开关在重建后仍原样（快照 + 6 卷）。

## 第二十七处适配：内网离线短路——砍掉官方便携插件里的"联网等超时"（2026-10-11）

**起因**：用户报「重启容器后访问 3081 要两分钟才打开、白屏 + 页签一直转圈」，**内网也一样**，
而 3080（开发机原生实例，**有外网**）不慢。

**逐层排查**（服务端与网络层基本都被排除，但暴露出三个真慢点）：

| 检查项 | 实测 |
|---|---|
| 容器自身就绪 | 2.77 秒 |
| 首页 HTML | 55ms / 37KB |
| 客户端 bundle（3 个） | 247ms / 8.95MB（gzip、immutable、只有 3 个 JS 请求） |
| SSE `/plugins/events` | 响应头 5ms、首块 0ms / 30KB |
| 环回 vs LAN 两条路径 | 都快（LAN 首页 17ms / bundle 110ms） |
| MTU | 全 1500，无黑洞 |
| **`/dsh-market/registry`（缺省）** | **12632ms → 502**（`aborted due to timeout (30s, 2 attempts)`） |
| **`/dsh-portable/engine-versions`** | **5007ms → 500** |
| **`/dsh-portable/product-versions`** | **5007ms → 500** |
| 对照：`/dsh-market/registry?mode=cache` | 96ms → 200 / 3.35MB |

三个慢点都来自**官方便携插件的 host 半在联网**：市场目录源 `https://awesome-dsh-plugin.com/plugins.json`，
以及 `runCli(['list-updates', …])` 查上游版本。内网完全离线 ⇒ 只能一路等到超时。

**处置（4 条幂等补丁，补丁总数 76 → 80）**：

1. `@wsl043/dsh-portable-plugin-market`：把 `if(n===\`cache\`)` 改为
   **`if(n!==\`refresh\` || process.env.DSH_MARKET_ONLINE!==\`1\`)`**
   —— 即**只有显式 `?mode=refresh` 且设了 `DSH_MARKET_ONLINE=1` 才联网**，其余一律读本地缓存。
2. `@wsl043/dsh-portable-desktop-bridge`：新增 `withOfflineTimeout(promise, label)`（`Promise.race`，
   **默认 800ms**，可用 `DSH_VERSION_PROBE_TIMEOUT_MS` 调整），两个版本端点改用它，不再各等 5 秒。

**结果**（重启容器后用 **LAN 地址**打真实 HTTP）：

| 端点 | 修复前 | 修复后 |
|---|---|---|
| `/dsh-market/registry` | 12632ms → 502 | **224ms → 200 / 3.35MB（本地缓存）** |
| `/dsh-portable/engine-versions` | 5007ms → 500 | **811ms → 500**（快速失败） |
| `/dsh-portable/product-versions` | 5007ms → 500 | **807ms → 500** |
| `/dsh-market/registry?mode=cache` | 96ms → 200 | 94ms → 200（不受影响） |

⇒ 确定性省下 **21~28 秒**。

**行为级验证（不只是"文件改了"）**：把 `withOfflineTimeout` 从文件里抽出来用 `vm` 单跑 ⇒
**801ms 准时 reject、报错文本正确**；再重启容器打真实端点对照上表。

**注意**：容器侧 `app/` 属**镜像层** ⇒ 用 `docker cp` + 容器内跑补丁只是**临时**改动，**重建容器即丢**，
必须**重打镜像**才算固化（本处已纳入下一次重打）。

**仍未定案**：这三处只解释 20+ 秒；用户所说的"两分钟"是否全部由它造成，需要浏览器
`F12 → Network` 看哪条请求一直 pending（配合 Console 红字与 Performance 的 Scripting 时间）。
已排除的其它可能：外链（首页 HTML 零外部域名）、Docker 网络层（两条路径都快）、MTU 黑洞、
大会话（3080 的会话比 3081 更大却不慢）。

## 第二十八处适配：内核升级到 0.2.0-rc.2（2026-10-11）

**背景**：本树原来是上游 **DSH-Portable 0.7.0-beta.2**（candidate 通道），内置内核 **0.1.6-alpha.2**；
上游最新是 **0.8.10**（2026-10-10），内置内核 **0.2.0-rc.2**。这次把内核与便携壳一起升到 0.8.10 的水平。

**路线（为什么不只换 `app/`）**：老壳（0.7.0-beta.2）不认识 0.2.x 的 profile 新格式；上游 0.8.x 的
`launcher/` 本身新增了 16 个模块（profile 兼容、启动期 profile 恢复、插件 profile 事务、存储维护、
缓存维护…），**"从老版本升级且保住数据"这件事是壳来做、不是内核做的**。所以：

* 换入上游 0.8.10 的：`app/`、`launcher/`、`licenses/`、`docs/`、`default-plugins/`
* **保留我们的**：`runtime/node/`（**必须保留** —— 上游那只是官方构建，要 GLIBC_2.28 +
  CXXABI_1.3.11，目标机 glibc 2.23 与本机 2.16 都跑不了；我们的是 glibc-2.17 兼容构建）、
  `container/`、`dsh-shutup/`、`workspace/`、以及全部数据（`data/dsh-home`、`.dsh-meow`）
* 实测：用我们的 node 跑上游 0.8.10 的 launcher，`--version` 正常输出 `0.2.0-rc.2`

**重新施加的 launcher 本地适配（三处，上游一处都没有）**：

1. `launcher/portable-core.mjs` 的 `buildDshEnv()` —— 补回 `TZ=Asia/Shanghai`、`DSH_PICKER_START`、
   三个 `*_FENCE_OFF`，并新增 `DSH_WEB_FENCE_OFF`（见下）
2. `launcher/portable-cli.mjs` —— 桌面方式起 web 的 `--host 127.0.0.1` 改回 `0.0.0.0`
3. `launcher/dsh-cli.mjs` —— 补回 `prepareWebBootArgv()`（裸 `./dsh web` 也带上 `--patch` 与
   `--host 0.0.0.0`）及其在 `main()` 里的调用（注意 `stateRoot` 必须先算出来）

**这条最要紧：0.2.x 给 `/api` 加了 Host/Origin 围栏（新增第 81 条补丁）**

`@deepseek-ai/dsh-client-connection` 在 0.2.x 新增了 `isTrustedApiRequest(request, trustedHosts)`，
信任表由 `@deepseek-ai/dsh-web-app` 的 `resolveLanTrust()` 生成 —— **bind 为 `0.0.0.0` 时取"本进程
网卡"的非环回 IPv4**。容器里只有 `172.17.x`，于是其他人用**宿主 LAN IP**（如 `192.168.1.8:3081`）访问时
Host 不在信任表里 ⇒ **`/api/*` 一律 `403 forbidden`**（0.1.6 没有这道围栏，属于升级引入的回归；
实测 `127.0.0.1:3081` → 400、`172.17.0.2:3080` → 400、`192.168.1.8:3081` → 403）。

修法沿用既有风格：补丁 #81 在 `requestRejection()` 上加逃生阀 —— `DSH_WEB_FENCE_OFF=1` 时跳过
Host 围栏，**认证仍然保留**（未登录照样 401）。容器由 `entrypoint.sh` 默认设 1，裸跑由
`buildDshEnv()` 默认设 1；不设则与上游行为完全一致。

**0.2.x 的插件兼容门禁（升级时必须处理）**

内核自 **0.1.7** 起对插件做 `peerDependencies` × 实际内核版本的 semver 检查，不符即**拒绝安装**
（`dsh: installation rejected: Plugin X is incompatible with dsh 0.2.0-rc.2 …`）；在 profile 重建路径
上表现为更隐蔽的 `dsh: skipping profile bundle "X"`（插件被静默跳过 ⇒ 功能缺失）。

离线解法是内核自带的**精确版本豁免表**：`data/dsh-home/profiles/web/compatibility.json`。格式是
**顶层直接映射**（没有 `exemptions` 包装层 —— 写错会被静默忽略，只剩"豁免不生效"的现象）：

```json
{ "@michengai/dsh-agency-agents@0.1.44": ["0.2.0-rc.2"], "dsh-better-sidebar@0.19.1": ["0.2.0-rc.2"] }
```

本部署写了 9 条豁免：agency-agents、visualize、better-sidebar、chat-manager、code-index、
element-source、image-viewer、lint-loop、messages-sanitizer（其余插件未被告警，无需豁免）。
改完实测 `--dump-config` 退出码 0、告警 0、跳过 0。

**顺带修掉的三个脚本 bug（都只在 0.2.x 上暴露）**

1. `verify-image.sh` / `pack-tree.sh` / `lan-smoke.sh` 抓首页 bundle 时用 `base + href` 拼 URL ——
   0.1.6 的首页里是 `/plugins/…`（带前导斜杠），0.2.x 改成了相对路径 `plugins/…` ⇒ 拼出
   `http://…:3080plugins/…` ⇒ `ERR_INVALID_URL` ⇒ **误报"客户端 bundle 解析失败"**。改成
   `new URL(href, base + '/')`。
2. 两条市场离线短路补丁的锚点失效（上游市场插件从 0.1.0-beta.9 换到 beta.10，压缩后的变量名变了：
   客户端 `vi(...)→Xr(...)`、宿主 `Nt(x)→an(S)`）⇒ 已按新代码更新锚点，补丁恢复全绿。
3. `build-image.sh` 的 `APP_ROOT` 原为硬赋值 ⇒ 改成 `${APP_ROOT:-<规范路径>}`，并新增
   `ALLOW_NONCANONICAL_ROOT=1`（允许从非规范路径构建；镜像内路径仍是规范路径）；`snapshot.sh`
   等其余脚本的 `APP_ROOT` 一并对齐成可覆盖写法。

**验证到哪一步**：镜像 `dsh-portable:20261011-020`（内核 0.2.0-rc.2、补丁 64 条）已构建并部署为
容器 `dsh-dev`（3081）；LAN 首页 200、客户端 bundle 全 200、`--dump-config` 0 告警。
**尚未验证**：内网真断网部署（需要把包带到目标机）、以及 19 个插件在 0.2.x 下的逐个功能复验。

**（同日追加订正）** 上面第 2 条不止是"锚点变量名变了"：上游 beta.10 里那个读缓存的 `an()`/`tn()`
组合在本部署的缓存文件上**始终返回 null** ⇒ 请求退回联网分支 ⇒ 内网离线时 `/dsh-market/registry`
直接断连（实测 `fetch failed`，容器日志 `catalog fetch failed: Cannot read properties of undefined
(reading 'plugins')`）。现在的补丁**不再调用它**，改成在 handler 里
`JSON.parse((await import('node:fs')).readFileSync(S, 'utf8'))` 直接解析缓存文件，结构不对才回落联网。
实测（开发机原生实例）：`?mode=cache` 与缺省都 **200 / 3.19MB / 135–189ms**。

**（同日再补 4 条，补丁 85 → 64）0.2.x 把「客户端设置服务」换掉了**：0.1.6 里由
`dsh-client-ui-settings` 等提供的客户端 Cordis 服务 **`settingsScope`，在 0.2.0 的整棵 app 树里
grep 都搜不到**（新机制走 `remote.settings`）。而 meow-memory 与
`@linxin666/dsh-client-ui-task-board` 是为 0.1.x 写的、`inject` 里声明了 `settingsScope`
⇒ 服务永不出现 ⇒ 加载永远 pending ⇒ 首页显示 **「Failed to load plugins / web boot: 2 entries
did not activate」**。市场里也没有适配 0.2.x 的新版本（meow-memory 最新 0.26.0 ＝ 我们装的；
task-board 市场 0.3.23 ＜ 我们装的 0.3.24），所以只能本地兜底：① 从 `inject` 里去掉
`settingsScope`；② 用一段 **localStorage 实现的同名 scope**（`window.__dshSettingsScopeShim`，
实现 `bind / getSnapshot / set / unset / subscribe`）顶替；③ 顺手把 `ctx.settingsScope`
这种**属性访问**（服务缺失时 Cordis 守卫会直接抛）一律改成
`ctx.get("webUiSettings") ?? ctx.get("settingsScope") ?? window.__dshSettingsScopeShim`。
**代价**：这两个插件的设置项从此存在**浏览器 localStorage** 里（换浏览器或清缓存会丢），
其余功能不受影响。

**（同日订正：豁免表必须落进「卷」，不是「树」）** 上面那份 `compatibility.json` 当时只写进了
**树**（`DSH-Portable/data/dsh-home/profiles/web/`），而容器用的是**持久卷**（宿主
`<STATE_ROOT>/dsh-home`）⇒ 容器里那份**根本不存在**，于是那 9 个插件照旧被判不兼容：
插件页一片「异常」、客户端 bundle 少了 **2.18MB**（12.49MB ↔ 14.67MB，差的正是这 9 个插件的
客户端代码 —— 可用 bundle 大小一眼判断豁免有没有生效）。修法两处：① 把豁免表写进**卷**
（现有部署立刻生效，`docker restart` 即可，bundle 立刻回到 14.67MB）；② **在 `entrypoint.sh`
里固化自愈**：卷里没有该文件、或文件里没有**当前内核版本**字样（豁免是"精确版本"，换内核即失效）
时，按当前内核版本重写一份、旧文件备份成 `.bak`。⇒ 老部署换新镜像重建容器会自动补齐，全新部署
由镜像种子带进去。 **教训**：「树里的配置」与「卷里的配置」是两回事 —— 凡升级/适配类改动，
都要先问一句"它落在树里还是卷里"。

**（同日再改：dsh-better-sidebar 升级到 0.25.0，补丁 85 → 64）**

起因＝批量白名单让左侧栏整体消失（见上）。既然上游为 0.2.0-rc.2 重发了 `dsh-better-sidebar@0.25.0`
（10-09，peer 全部改成 `^0.2.0-rc.2`；我们原来装的 0.19.1 写的是 `^0.1.5-rc.1`），那就**升级而不是豁免**。

**升级过程中踩到的三个坑**：

1. **`dsh plugin` 安装路径不认 `!!js`**：新版 better-sidebar 自带的 `cordis.patch.yml` 里有一条
   `disabled: !!js "[...ctx.loader.entries()].some(…)"` 防重复安装守卫，而 `!!js` 类型只在
   `@deepseek-ai/dsh-app-boot` 里注册、**`@deepseek-ai/dsh` 包自己的 lib 没注册** ⇒
   `dsh web` 启动读它没事，`dsh plugin add` 却报 `YAMLException: unknown tag !<tag:yaml.org,2002:js>`
   并**把整次安装回滚**。处理＝把 tarball 解开、把该表达式静态化成 `disabled: false`、重打包。
2. **已装的 `@tt-a1i/archify-dsh` 也有同一个问题**（`bundledSkillDir: !!js …createRequire(baseUrl)…`），
   它卡住的是**此后每一次安装/重链**。处理＝同样打包成本地 tarball（`container/plugin-tarballs/`），
   把表达式换成绝对路径，并把 profile 依赖改成 `file:…`。**注意：改 node_modules 里的那份没用**
   —— 安装会先重链、把改动冲掉，必须改**安装源**。
3. **`dsh-better-sidebar` 的依赖一度写成 `file:/tmp/…`**（临时路径进不了交付物）⇒ 已改为
   `file:../../../../container/plugin-tarballs/dsh-better-sidebar-0.25.0.tgz` 并重链。

**补丁从 85 条减到 68 条**：删掉的 17 条全是"为 DSH 0.1.6 的缺陷打的兼容补丁"（图标回退、
list slot 补 id、`matched` 防御、`sidebarRight` 改 `ctx.inject`、`revealInExplorer` 传 sessionId、
拦截器回退、相对路径守卫）——新版锚点已不存在。**顺序是"先升级、再验证、按需回补"**，不是先埋头改锚点。
保留的 better-sidebar 补丁只剩部署特定的三条：**Host 信任围栏开关**（LAN 必需）、**点击路径防御**、
**说明中文化**（文案已按新版 description 更新）。

**当前状态**：开发机升级树上 better-sidebar ＝ **0.25.0**、补丁 **68 条 0 失败**、起实例后
首页 200、客户端 bundle **15.04MB / 0 解析失败**、市场 200。**待做**：重打镜像 → 重建 3081 →
请用户验收（重点看左侧栏与文件树/编辑器/终端是否正常）；之后再**一次一个**升级其余插件
（code-index 0.9.1 / visualize 0.1.4 / lint-loop 0.6.0 是明确适配的，chat-manager、image-viewer、
agency-agents 需复核，element-source 无新版、messages-sanitizer 官方已退役应卸载）。

**（同日再改：插件整批升级，补丁 68 → 64，依赖 18 → 16，bundles 19 → 17）**

按"能升级就升级"的口径，把那批与 0.2.0-rc.2 不兼容的插件整批处理完：
**升级 7 个** —— `dsh-better-sidebar` 0.19.1→0.25.0、`dsh-code-index` 0.7.0→0.9.1、
`dsh-lint-loop` 0.4.0→0.6.0、`@nagi-ovo/dsh-visualize` 0.1.2→0.1.4、`dsh-chat-manager` 1.4.0-beta.1→1.5.10、
`dsh-image-viewer` 0.1.2-beta.1→0.1.9、`@michengai/dsh-agency-agents` 0.1.44→1.0.13；
**卸载 2 个** —— `dsh-element-source`（上游无适配版）、`dsh-messages-sanitizer`（官方退役，pnpm 明确
警告不要在 0.2.0 上安装）。**理由**：加白名单会让界面崩（实测过两次），而"不兼容"是真实的。

**必须整批做的原因（本轮最大的坑）**：profile 是**全有或全无** —— 只要 bundles 里还剩**一个**被门禁
拒绝的旧插件，`pnpm` 重链就整体拒绝，日志原话是
`restored package.json and pnpm-lock.yaml, but node_modules could not be reinstalled`
＋ `Could not rebuild the moved DSH plugin profile (web)`，结果是**全部插件一起不加载**（不只是被拒的那几个），
bundle 卡在 **12.37MB** 上不去（健康时应是 **~15.4MB**）。

**升级流程与三个硬约束**（详见记忆与第二十八处其余段落）：
1. **别在容器里跑 `dsh plugin`**（会撞 `product-operation.lock` 残留、历史 `/tmp` 依赖、pnpm 超时）；
   在开发机装好后**把 profile 同步进卷**：`cp package.json + pnpm-lock.yaml` → `rm -rf` 目标插件目录 →
   `rsync -a node_modules/`（**不加 `--delete`**，免得删掉用户自己装的插件）→ `docker restart`。
2. **`file:` 依赖一律写相对路径** `file:../../../../container/plugin-tarballs/<name>.tgz` ——
   `dsh plugin add` 写入的是**开发机绝对路径**，容器里不存在 ⇒ `ENOENT` ⇒ 整份 profile 重建失败。
3. **复制完 tarball 必须重打镜像**：镜像里没有该 tarball，容器里就解析不到（本轮为此白跑了好几轮）。
   另外每次重链后都要**补回 `node-pty`**（它不在 lock 里，会被 pnpm 清掉，镜像构建会因此失败）。

**补丁从 68 减到 64**：删掉 better-sidebar 那 17 条 0.1.6 兼容补丁（新版锚点全无，上游自己修了）后，
又把三条"说明中文化"精简掉一条 —— `@michengai/dsh-agency-agents` 的说明**上游自己做了中文化**
（新 description 已经是中文），这条补丁不再需要。**教训**：`done` 标记必须写"替换后真实出现在文件里的
文本"，写成描述性文字会让幂等检测失效、每次都被当成要打并报失败。

**当前状态**：开发机（树）bundle **15.38MB**、四个客户端插件齐备、0 解析失败；
容器 3081 里 chat-manager / image-viewer / code-index / lint-loop 已生效，
better-sidebar 与 visualize 待镜像重打并重建容器后生效。

**（同日再改：修掉 desktop-bridge 的 403、卸载 dsh-quick-toc；补丁 64 → 65）**

**① `/dsh-portable/*` 的 403 来源与修法**。那批端点（engine-versions / product-versions / settings /
environments / check-update）由内置插件 `@wsl043/dsh-portable-desktop-bridge` 提供，作用是给
「设置 → 桌面与数据」页显示引擎/产品版本、检查更新。它自己的 `sameOrigin()` **第一行就要求请求来自
127.0.0.1 / ::1**，而容器部署下请求源是 **docker 网关（172.17.0.1）** ⇒ 一律
`403 {"error":"untrusted origin"}`。内网离线时这个端点**本来也永远拿不到数据**（0.1.6 时代是联网
等 5 秒后 500），所以功能上没有差别，**唯一实际影响是浏览器 DevTools 留一条失败请求**（可能报红）。

修法沿用既有围栏开关的风格：补丁 #65 在 `sameOrigin()` 上加逃生阀 —— 设
`DSH_DESKTOP_BRIDGE_FENCE_OFF=1` 时**跳过来源判断**（它的联网超时逻辑不动，离线时依旧快速失败）；
容器由 `entrypoint.sh` 默认设 1，裸跑由 `buildDshEnv()` 默认设 1；不设则与上游行为一致。

**② 卸载 dsh-quick-toc**。它在 `dependencies` 里但早就不在 `bundles` 里（我们先前把它禁用了 ——
它的自动加载会无限重试、拖停浏览器主线程）。留着它没有意义，本次从依赖里一并移除；
它的"说明中文化"补丁随之变成「跳过（可选未装）」。当前：**依赖 16 个 / bundles 17 个**。

**补丁 64 → 65**（新增 desktop-bridge 围栏那一条）。当前补丁脚本运行结果：
**新打 33 条 / 已存在 31 条 / 失败 0 条 / 跳过（可选未装）4 条**（跳过的是 quick-toc、element-source、
messages-sanitizer 三个已卸载插件的补丁）。

**（同日再改：git-graph / task-board / meow-memory 升级；补丁 68 → 60）**

**用户实测报的问题**：「`dsh-client-ui-git-graph` 与 `dsh-client-ui-task-board` 界面对应没显示，只在插件列表里
有」。**根因是版本旧，不是配置问题** —— 这两个装的是 **0.3.24**（0.1.6 时代的东西）。它们**没有在
peerDependencies 里声明内核版本**，所以**门禁拦不住它们**（不像那 9 个），但客户端代码是在旧接口上写的
⇒ **host 半加载成功（所以插件列表里有）、客户端注册静默失败（所以界面不显示）**。
上游 **10-10 发布的 0.4.6 明确写 `>=0.2.0-rc.2`** ⇒ 升级即修复。

同批升级的还有 **`meow-memory` 0.26.0 → 0.31.0**（10-08，用户主动问"要不要升级"，答：要）。
**`dsh-multi-folder` 0.2.4 → 0.3.3 待定**（等用户回答"是否会在一个会话里跨多个工程目录"；
它的作用就是多根工作区）。

**顺带删掉 8 条已失效的兼容补丁（68 → 60）**：`meow-memory` 与 `task-board` 各两条
「settingsScope 去掉 inject / localStorage 兜底」，加上 task-board 的四条（中心面板关闭、
设置卡座位、官方座位形态、注入行对齐原生面板行）。**删之前验证过上游确实自己适配了**：
新版 meow-memory 的 inject 已是 `["slots","sessions","remote.settings"]`、task-board 的
客户端里 `settingsScope` 出现 **0 次**。**这正是"能升级就别靠补丁"的又一个实例**。

**当前**：补丁 **64 条**（新打 0 / 已存在 56 / 失败 0 / 跳过 4）；依赖 16、bundles 17。

**（同日再改：meow-memory 的 slot 改名、shutup 说明补用法、multi-folder 升级；补丁 60 → 61）**

**① 控制台红字 `slot "settings.section" is not declared`（meow-memory）**。用户贴出的报错：
`[meow-memory] UI 语言订阅者异常: Error: slot "settings.section" is not declared`。根因与先前那批
同类 —— **0.2.x 把设置页的 slot 改名了**：`settings.section` 在 0.1.6 存在、**0.2.0 里已无**
（现在有 `settings.general.item` / `settings.models` / `settings.account` / `settings.launcher` 等）。
meow-memory 的 `ctx.slots.register({name:"settings.section", …})` 于是抛错，被它自己的语言订阅
回调打成一串红字。**修法（补丁 #61）**：把它两处 `settings.section` 换成 **`settings.general.item`**
（0.2.0 真实存在、语义相近，官方 conversation / locale 等插件都用它注册设置项）。

**② `dsh-shutup` 的插件说明补上「用法」**。它原先只有一句中文 description，没有用法。现已改成
**说明＋用法＋何时需要＋如何还原官方行为** 四段（写在插件自己的 `package.json` description 里 ——
`dsh-shutup` 是树内 `link:` 插件，直接改即可，不需要补丁）。

**③ `dsh-multi-folder` 0.2.4 → 0.3.3**（用户答复"先留着吧"）。它属于"没声明 peer"的那一类插件，
所以门禁既不拦它、也不会提示它旧 —— 一并升到上游 10-10 的版本。

**当前**：补丁 **64 条**（新打 1 / 已存在 56 / 失败 0 / 跳过 4）。

**（同日再改：meow-memory 设置卡注册包 try/catch；补丁 61 → 63）**

上一轮把 `settings.section` 换成 0.2.0 的 `settings.general.item` 后，用户刷新仍看到红字 —— 只是名字变了：
`Error: slot "settings.general.item" is not declared (a parent entry's children table must declare it)`。
**看调用栈就明白是时机问题**：`registerSection ← onUiLocaleChange ← mountWithScope ← apply` ——
插件**激活时**就主动调了一次注册，而那时**设置页还没挂载**，slot 的 children 表自然还没建立。
`slots.inject` 本身是"等 slot 就绪"的，坏就坏在 `onUiLocaleChange` 这一次**立即调用**。

**修法（补丁 #62 / #63，两处单行替换）**：给两个调用点各包一层 `try/catch` ——
`ctx.slots.inject("settings.general.item", () => { try { registerSection(); } catch (e) {} })` 与
`onUiLocaleChange(() => { try { registerSection(); } catch (e) {} })`。效果：立即那次失败静默，
**slot 真正就绪后 `slots.inject` 的回调仍会正常注册**（设置卡该出现时还是会出现）。

**过程教训（我自己的）**：这次改补丁脚本时**两次把文件改坏** —— 第一次删条目时把数组结尾 `];` 一起吃掉了，
第二次连 `NODE_EOF` 与尾部 shell 代码也吃掉了。**救回来的办法**：从**上一次构建的镜像里**取
`container/apply-local-patches.sh`（`docker run --rm --entrypoint cat <镜像> <路径>`）—— 镜像里的版本
比任何手工备份都新、且必然是可构建通过的版本。现已把那份存成 `/data/lxs/dsh-020/apply-local-patches.sh.good`。
**以后改这个脚本的铁律**：① 先备份到树外；② **删除条目时只删"条目区间"，绝不碰 `];` 与 `NODE_EOF`**；
③ 改完 `bash -n` **并且真跑一次**（`bash -n` 对 heredoc 里的内嵌 JS 无效）。

**（同日再改：装了 dsh-code-nav 代码预览导航；依赖 15 → 16、bundles 17 → 18）**

起因＝用户在 better-sidebar 的「设置 → 侧边卡片 → 文件预览 → 添加预览插件」里看到系统推荐的
**`dsh-code-nav`（代码预览导航）**，问前端技术栈用不用得上。**尽调结论：值得装**。

**它是什么**：`AnakinCao/dsh-code-nav@0.1.0`（MIT，GitHub，最后更新 2026-08-26）—— `dsh-better-sidebar`
的**配套预览器扩展**：按扩展名识别语言做语法高亮、符号大纲（类/方法/变量筛选 + 一键跳转）、
文件内查找（全部高亮 / 上下跳转 / 区分大小写），**接管 better-sidebar 的代码文件预览**。

**七条门槛逐条核（都通过）**：① 无原生二进制（纯 JS）；② **无安装期构建脚本**（`scripts`、`dependencies`
全为空）；③ **零外链**（全文件 grep 无 `http(s)://`，语法高亮是**自研分词器**，不引 highlight.js/CDN）；
④ 无同步钩子；⑤ **挂载点合规且已实测**——它靠 `ctx.betterSidebar.registerFileViewer` 注册，我在本地
**better-sidebar 0.25.0** 里确认该接口存在（`lib/client.js` 与 `lib/client-registry.js` 各 3 处，形态未变）；
⑥ 无遥测；⑦ 前提＝需装 better-sidebar（已装 0.25.0）。
**体积**：整包 44KB（客户端半 65KB），首屏几乎无感；**可一键回退**（better-sidebar 设置里关掉它的预览器开关）。

**离线安装路径（GitHub 直连在本机超时）**：走 **GitHub API**（`api.github.com` 可通）——
递归取 `contents` 全部文件 → 重打成 **npm 格式 tarball**（`package/` 前缀）→ 放进
`container/plugin-tarballs/dsh-code-nav-0.1.0.tgz` → `./dsh plugin --profile web add <该 tgz>` ✓。
**装完照例**：把新写入的绝对路径 `file:` 依赖**转成相对路径**（本次 3 条）、**补回 node-pty**、跑补丁（0 失败）。

**实测**：起实例后首页 200 / 40488B、**bundle 15.82MB / 0 解析失败**、
`dsh-code-nav` 与 `registerFileViewer` **都在服务端产物里** ✓。

---

## 第三十处适配：插件市场「一直正在加载插件目录…」的根因与改法（2026-10-11 深夜）

**用户报**：「3081 的插件市场现在一直显示正在加载插件目录…」，并要求「有网的时候能使用，没网的时候
提示一下、不用一直加载」。

**根因＝本部署自己的补丁 bug，不是上游问题**。早先那条「不做在线目录自动刷新」的补丁把上游
`Xr(t.registry),t.cached===!0&&Zr()` 误替换成了 **`vi(t.registry)`** —— 而 `vi` 是**插件分组开关的 toggle 函数**
（`vi = (e,t) => $({action:'toggle',name:e,enabled:t})`）。两个后果：
1. 浏览器每次打开市场都把**整个目录对象**当插件名 POST 到 `/dsh-market/groups`，body 远超服务端
   `readJsonBody` 的 **4096 字节**上限 ⇒ 服务端每 6 秒刷一条 `route error: request body too large`；
2. **目录数据永远没有被应用**（界面渲染分支要求数据与错误状态都为空时才显示转圈，而两者一直是 null）
   ⇒ 永远停在「正在加载插件目录…」。
**为什么之前没发现**：上一轮只验了 HTTP 状态码（`/dsh-market/registry` 200 + 数 MB）和 bundle 能否编译，
**没有真的看界面**。

**改法（补丁 64 → 65）**：
- 客户端：恢复上游原样 `Xr(t.registry),t.cached===!0&&Zr()`（有网时仍然自动刷新）；
- 客户端：刷新响应带 `offline:true` 时走提示分支（**不用非 2xx**，免得 DevTools 多一条红字）；
- 客户端：`catalogStale` 文案改成「插件市场当前连不上（内网离线或网络不通），下面显示的是本地缓存目录；
  装/更新插件需要在能上网的机器上操作。」；
- 宿主：整段 `/dsh-market/registry` 重写 —— ① `mode=cache` 直接读本地缓存文件（上游 `an()` 在本版本
  读不出内容、会退回联网分支）；② refresh / 缺省先做一次**快速连通性探测**
  （`DSH_MARKET_PROBE_TIMEOUT_MS`，默认 2500ms），探测不通就直接回本地缓存 + `offline:true` +
  `offlineReason`，**不再白等 30 秒**（上游是 2×15s，实测无外网时 12632ms 才 502）；③ 探测通过才照上游
  联网拉取，**联网这一步失败也照样回落缓存 + 提示**（探针可能被连接池里的旧连接骗过）；④ `DSH_MARKET_OFFLINE=1`
  可强制完全不联网。

**实测（LAN 打 3081，三个模式）**：

| 场景 | 模式 | 结果 |
|---|---|---|
| 有网 | `?mode=cache` | 200 / 230ms / 4.33MB（`cached:true`） |
| 有网 | `?mode=refresh` | 200 / **1566ms** / `{"changed":false,"checkedAt":…}` ⇒ 真的联网校验成功 |
| 模拟断网（容器内把市场域名指到 127.0.0.1） | `?mode=cache` | 200 / 143ms（本地缓存，秒出） |
| 模拟断网 | `?mode=refresh` | 200 / **153ms** / `offline:true` + 中文提示 |
| 模拟断网 | 缺省 | 200 / 92ms / 同上（回落缓存） |

**同时验过**：服务端拼出的 bundle 里 `offlineReason` ×3、新文案 ×1、`vi(t.registry)` ×0、
`Xr(t.registry),t.cached` ×1；三个 bundle（10.16 / 5.66 / 0.04MB）`vm.Script` 全部编译通过、0 失败。
**用户侧要看效果需要 Ctrl+F5**（改的是客户端半）。

**三条教训（值得单独记）**：
1. **「缓存路径返回 200」不等于「界面能用」** —— 客户端补丁必须在界面上真看一遍；只验 HTTP 与 bundle
   编译，会漏掉这种「数据永远没进状态、界面无限转圈」的错。
2. **锚点里的标识符抄错一个字母，就会把逻辑换成另一个函数**（`Xr` → `vi`），而且语法、构建、HTTP
   **全都不报错**，只有界面表现为转圈 —— 改补丁时锚点要**从原文件里复制**，不要手打。
3. **镜像里的 `container/apply-local-patches.sh` 是启动自愈脚本**：改完树必须重打镜像，否则容器每次启动
   会把旧补丁重新打回去。本轮实测到这一点 —— 只 `docker cp` 新文件、一重启 `vi(t.registry)` 又回来了。

**当前**：补丁 **65 条**（新打 3 / 已存在 58 / 失败 0 / 跳过 4 / 疑似假阳性 2）；依赖 16、bundles 18。
