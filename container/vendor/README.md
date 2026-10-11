# container/vendor —— 内联进「可视化卡片」帧文档的离线图形库

| 文件 | 版本 | 来源（上游） | 许可 |
|---|---|---|---|
| `chart.umd.4.4.1.js` | Chart.js 4.4.1（UMD，205,125 B） | `https://cdn.jsdelivr.net/npm/chart.js@4.4.1/dist/chart.umd.js` | MIT |
| `d3.7.9.0.min.js` | d3 7.9.0（min，279,706 B） | `https://cdn.jsdelivr.net/npm/d3@7.9.0/dist/d3.min.js` | ISC |

## 为什么放在这里

目标环境是**内网离线**（无外网、无代理），而 `@nagi-ovo/dsh-visualize` 的卡片默认让模型写
`<script src="https://cdn.jsdelivr.net/npm/chart.js@…">` —— 离线时这个请求必然失败，
图表直接空白（而且在 DevTools 里留一条红字）。

`container/apply-local-patches.sh` 会把这两个文件**内联**进每张卡片的帧文档
（帧文档的 CSP 本来就允许 `script-src 'unsafe-inline'`），于是：

- 内网离线也能用 `new Chart(...)` / `d3.*`，**零外链、零 CDN**；
- 补丁同时改写 `assets/references/charts.md` 与 `assets/visualize-skill.md`，
  明确告诉模型「这两个库已内置，不要引用任何外部静态资源」。

## 注意

- 本目录**必须在构建上下文里**（`.dockerignore` 未排除它），因为镜像构建时会跑补丁脚本；
- 补丁一旦把库内联进 `lib/client.js`，本目录就只在**重打补丁**（装/卸插件后）时被读取；
- 帧文档因此每张卡片多约 485 KB 的内联脚本（仅当卡片存在时才解析）；
  若将来想改成"按需注入 / 由宿主路由提供"，改这两个补丁条目即可。
- **升级库版本**：换文件名 → 更新本表 → 更新补丁里的两个 `readVendor("…")` 名字。
  注意补丁的 `done` 标记（`OFFLINE_LIB_CHART_SRC`）会因文件已改而失配，
  需要先把插件的 `lib/client.js` 还原成上游版本再重打。

## 重新下载（仅在有网时；宿主没有 curl，用包内 node）

```sh
runtime/node/bin/node -e '
const fs=require("fs");
(async()=>{
  for (const [u,f] of [
    ["https://cdn.jsdelivr.net/npm/chart.js@4.4.1/dist/chart.umd.js","container/vendor/chart.umd.4.4.1.js"],
    ["https://cdn.jsdelivr.net/npm/d3@7.9.0/dist/d3.min.js","container/vendor/d3.7.9.0.min.js"]
  ]) { const t = await (await fetch(u)).text(); fs.writeFileSync(f, t); console.log(f, t.length); }
})()'
```
