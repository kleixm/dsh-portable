# DSH-Portable 内网离线交付（私有）

> 仓库：<https://github.com/kleixm/dsh-portable>（私有）｜ 交付件：**Releases 页**里的镜像与目录整包
> 内网离线服务器上几个人共用的 **DeepSeek Harness（DSH）便携版**：整体拷一个文件夹／一个镜像，跑一条命令就能用。
> 本仓库是这套交付的**文档与构建配方**；镜像与目录整包作为 **Releases 附件**提供。

**当前版本：`20261012-020`** ｜ 内核 **0.2.0-rc.2** ｜ 16 个插件 ｜ 65 条本地补丁 ｜ 构建于 2026-10-12

---

## 一、这套东西是什么

- **形态**：一个自包含的 Docker 镜像（`dsh-portable:20261012-020`）＋ 一份等价的可直接跑的目录树。
- **运行方式**：容器内跑 `dsh web`，监听 `0.0.0.0:3080`；宿主 `-p <端口>:3080` 映射出去，其他人用浏览器访问。
- **目标环境**：无外网、无桌面的内网 Linux 服务器（Kylin 4.0.2 / glibc 2.23 / Docker 20.10.7）。
- **数据**：会话、记忆、工作区、插件开关、凭据全在**宿主卷**里，换镜像不丢；`app/` 在镜像层，换镜像即升级。
- **为什么自带 Node**：目标机 glibc 只有 2.23，官方 Node 要 ≥2.28 ⇒ 树里内置 **glibc-2.17 兼容构建**的 Node，launcher 把它前置进 PATH（系统没装 node 也能跑）。

## 二、仓库里有什么

| 路径 | 说明 |
|---|---|
| `docs/DEPLOY-AND-OPS.md` | **部署与运维文档**（主文档）：相对 9 月版的变化对照、部署三步、日常运维、健康自愈 watchdog、排障速查、绝对不要做的五件事 |
| `docs/README-OFFLINE.txt` | 交付说明：离线约定、安全提醒、装了哪些插件、改了什么 |
| `docs/PORTABLE-NOTES.md` | 适配与排障**全过程**记录（每一处改动的原因、踩过的坑、订正痕迹）——排查问题时先在这里搜 |
| `docs/00-先读我.md` | 交付包索引：先看哪份、三步部署、清单 |
| `container/` | 构建与运维脚本：`Dockerfile`、`entrypoint.sh`（每次启动自愈）、`build-image.sh`、`pack-tree.sh`、`check-image.sh`、`apply-local-patches.sh`（**本地补丁，共 65 条**）、`snapshot.sh`/`restore-snapshot.sh`、`watchdog.sh`、`lan-smoke.sh` 等 |
| `container/plugin-tarballs/` | 离线安装用的插件 tarball（profile 的 `file:` 依赖指向这里） |
| `container/vendor/` | 内联到可视化帧文档里的离线图形库 |
| `launcher/` | 便携启动器的**本地适配**集中地：注入 `TZ`、`0.0.0.0`、五个围栏开关、目录选择器起点等 |
| `dsh-shutup/` | 自研插件 + `PORTABLE-NOTES.md` |
| `licenses/` | 上游组件许可清单 |

**不在仓库里**（体积原因，随 Releases 附件分发或按第三节自行取得）：`app/`（上游 npm 安装树）、`runtime/node/`（138MB 的 Node 二进制）、`data/`（会话与记忆，**绝不入库**）、`workspace/`、`*.tar.gz`。

## 三、怎么构建镜像

```sh
# 前置：把一棵完整的 DSH-Portable 树放在【规范路径】下（树内绝对符号链接与会话键都写死它）
#   /data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable
#   组成：上游 DSH-Portable 0.8.10 的 app/ licenses/ docs/ default-plugins/
#        ＋ 本仓库的 container/ launcher/ dsh-shutup/
#        ＋ glibc-2.17 兼容的 runtime/node/
#        ＋ 按 profile 需要准备的 data/dsh-home/（profiles/web 的 package.json 与 node_modules）

# 从交付目录（本仓库 + 上述树）构建：
ALLOW_NONCANONICAL_ROOT=1 STAMP=20261012-020 bash container/build-image.sh

# 产出：dsh-portable-image-20261012-020.tar.gz（约 949MB）
#       + .sha256 + .check.sh + .ops.sh + .snapshot.sh + .restore.sh + .README.txt
```

要点：
- `build-image.sh` 内置**两个硬门槛**：版本一致性（文档/配置里的数字 vs `VERSION.json`）与「抓服务端真实拼接的客户端 bundle 用 `vm.Script` 编译一遍」，任一失败即打不出包。
- 改插件/补丁后必须重跑 `container/apply-local-patches.sh`（0 失败）并重打镜像；**镜像里的 `apply-local-patches.sh` 是启动自愈脚本**，只改树不重打镜像会被它打回去。
- 目录整包：`ALLOW_NONCANONICAL_ROOT=1 STAMP=20261012-020 bash container/pack-tree.sh`（约 535MB）。

## 四、怎么部署

交给 `docs/DEPLOY-AND-OPS.md`。最常用的三条：

```sh
sha256sum -c dsh-portable-image-20261012-020.tar.gz.sha256          # 0. 校验
./dsh-portable-image-20261012-020.snapshot.sh                       # 1. 升级前快照（会话日志 V4 不可逆）
./dsh-portable-image-20261012-020.check.sh dsh-portable-image-20261012-020.tar.gz --deploy
```

默认容器名 `dsh-dev`、宿主端口 `3080`。部署完从**另一台机器**打开 `http://<服务器IP>:<端口>/` 验收；
`docker logs dsh-dev | tail -30` 应看到补丁 **`共 65 条` / 失败 0**。

**到服务器上必做一次**：把 `container/watchdog.sh` 挂进宿主机 cron（Docker 不会因为 unhealthy 自动重启容器）。

## 五、Releases

| 附件 | 大小 | 说明 |
|---|---|---|
| `dsh-portable-image-20261012-020.tar.gz` | ≈949MB | 镜像本体（`docker load` 后按第四节部署） |
| `…tar.gz.sha256` | — | 校验值 |
| `DSH-Portable-full-20261012-020.tar.gz` | ≈535MB | 目录树整包（不用 Docker 时直接 `./dsh web`；也是最后回退手段） |
| `…tar.gz.sha256` | — | 校验值 |

## 六、离线与安全约定

- **零外链**：面向内网的功能不得依赖 CDN / 在线字体 / 在线文档；插件是否合格，附加一票＝断网后是否完整可用。
- **控制台红字零容忍**：能修就修，修不了要在文档里写清。
- **围栏全开**：`/api`、`/sidebar/*`、task-board、`/git`、`/dsh-portable/*` 五道来源围栏在容器入口默认跳过来源判断（LAN 共享场景必需），**认证与联网逻辑不动**。
- **无 token、无鉴权**：该端口能访问的人就能读写设置、执行维护操作 ⇒ 只在可信内网开放，必要时用防火墙限制来源 IP。

## 七、来源与许可

- 上游：[DSH-Portable](https://github.com/deepseek-ai)（0.8.10，内置 DSH 内核 0.2.0-rc.2）＋ 第三方插件（各自许可见 `container/plugin-tarballs/` 内各包）。
- 本仓库只存放**本地适配、补丁、脚本与文档**，供内部部署使用；第三方组件的许可与版权归各自作者，见 `licenses/`。
- `container/apply-local-patches.sh` 里的每一条补丁都注明了**为什么要打**（现象、根因、证据），改动集中在"内网 LAN 共享 + 离线"这两件事上。
