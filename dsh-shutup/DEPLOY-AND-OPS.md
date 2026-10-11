# DSH-Portable 部署与运维（2026-10-12 · 内核 0.2.0-rc.2）

> **这份文档给谁看**：**负责部署和运维这台机器的人**（你 / 运维人员）。
> 普通使用者**不需要**看这个 —— 他们只要浏览器打开地址就能用。
> 日常操作里真正会反复用到的只有第三节那几条命令。

---

## 一、这次交付相对「9 月那版」变了什么

基线＝你实际部署在目标机上的 **`20260922-0138`**（包名后缀带 `-0138` 的那版）。

| 维度 | 9 月版（20260922-0138） | 本次（20261012-020） | 要注意 |
|---|---|---|---|
| **内核** | 0.1.6-alpha.2 | **0.2.0-rc.2** | **最大变化**：会话日志会迁移到 V4，**迁移不可逆** ⇒ 升级前必须留一份快照 |
| 补丁数 | 28–29 条 | **65 条** | 数字变了，文档与 `VERSION.json` 已同步，别拿旧数字核对 |
| 插件 | 约 15 个（都是 0.1.x 时代） | **16 依赖 / 18 bundles**，全部是上游适配 0.2.x 的新版 | 首次启动会重建插件依赖，**首屏比平时慢一些**，属正常 |
| 局域网访问围栏 | 3 道 | **5 道**（多了 `/api` 与 `/dsh-portable/*`） | **容器入口已默认全部放开，部署方不需要做任何事** |
| 插件版本门禁 | 没有这个机制 | 有（0.2.x 新增） | 容器入口会**自动写入豁免表并随内核版本自愈**，无需手工 |
| 交付件 | 镜像 + 目录包 | **六件套**：镜像、`.sha256`、`.check.sh`、`.ops.sh`、`.README.txt`、**`.snapshot.sh`**、**`.restore.sh`** | 多出的两个脚本是快照/回退用的 |
| 部署命令 | `./<img>.check.sh <镜像.tar.gz> --deploy` | **完全一样** | 6 个卷、宿主端口、`--security-opt seccomp=unconfined`、`--log-opt` 全部不变 |
| 健康自愈 | 无 | 新增 `container/watchdog.sh` | **需要在宿主机上手工挂一次 cron**（见第四节） |

---

## 二、部署流程

### 首次部署（或换机重来）

```sh
# 1. 把 4 个文件拷到同一目录
#    dsh-portable-image-20261012-020.tar.gz
#    dsh-portable-image-20261012-020.tar.gz.sha256
#    dsh-portable-image-20261012-020.check.sh
#    dsh-portable-image-20261012-020.README.txt

# 2. 先验完整性
sha256sum -c dsh-portable-image-20261012-020.tar.gz.sha256

# 3. 部署（镜像路径必须显式传，脚本不会自己找）
./dsh-portable-image-20261012-020.check.sh dsh-portable-image-20261012-020.tar.gz --deploy
```

脚本会：装镜像 → 准备 6 个目录 → 起容器 → 等 HTTP 200 → 打印访问地址。
看到 `无致命问题` 与 `http://<宿主IP>:<端口>/` 就算起来了。

### 升级已有环境（从 9 月版升到本版）

```sh
# 1. 先快照（V4 不可逆，这是唯一退路）
./dsh-portable-image-20261012-020.snapshot.sh

# 2. 再部署（会自动检测到已有状态，并再打一份 -predeploy 快照）
./dsh-portable-image-20261012-020.check.sh dsh-portable-image-20261012-020.tar.gz --deploy
```

**卷不动** ⇒ 会话、记忆、工程、插件开关、凭据全部保留；换的只是 `app/` 与插件（镜像层）。

### 验收（三步，缺一不可）

1. 宿主上 `docker port dsh-dev` —— 确认端口映射；
2. **从局域网另一台机器**打开 `http://<宿主IP>:<端口>/` —— 这一步才代表"其他人能不能用"；
3. `docker logs dsh-dev | tail -30` —— 应看到自检通过、补丁显示 `共 65 条`。

---

## 三、日常运维（真正会反复用的）

```sh
docker ps --format '{{.Names}} | {{.Status}}'      # 看状态（应显示 healthy）
docker logs -f dsh-dev                             # 看日志
docker restart dsh-dev                             # 重启
docker stop dsh-dev                                # 停
```

**优先用 `docker restart`，不要删容器重建。** 删了重建会让其他人浏览器端的客户端缓存失效，
他们下次打开会明显变慢（要重新下载 15MB 客户端）。

`.ops.sh` 里封装了状态/日志/重启/进容器/备份，懒得记命令就用它。

### 备份

```sh
./dsh-portable-image-20261012-020.snapshot.sh          # 约 21MB，默认排除可重建的依赖
```

### 回退（升级出了问题、或想回 9 月版）

```sh
./dsh-portable-image-20261012-020.restore.sh <快照.tar.gz>
```
会校验 sha256；版本不符时要加 `--yes`；还原前会把当前状态改名保留（不会直接覆盖丢掉）。

### 换端口

```sh
docker rm -f dsh-dev
HOST_PORT=<新端口> ./dsh-portable-image-20261012-020.check.sh <镜像> --deploy
```
卷不动，数据全在。

---

## 四、健康自愈（watchdog）—— 建议挂一次

**背景**：Docker 的 `HEALTHCHECK` 只给容器**打状态标记**（healthy / unhealthy），
**不会因为 unhealthy 就重启容器**。所以服务真卡死时（进程在、HTTP 不响应），容器会一直挂着
`unhealthy` 而不会自愈。`container/watchdog.sh` 补的就是这一半。

**挂法**（在宿主机上，cron 每 5 分钟检查一次）：

```sh
crontab -e
# 加一行（路径按你实际部署位置改）：
*/5 * * * * /data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable/container/watchdog.sh >> /var/log/dsh-watchdog.log 2>&1
```

**先演练**（不想真重启就先干跑）：

```sh
WATCHDOG_DRY_RUN=1 <路径>/container/watchdog.sh
```

**不挂行不行**：行。只是服务卡死时需要人工 `docker restart dsh-dev`。挂上更省心。

---

## 五、排障速查

| 症状 | 多半是什么 | 怎么办 |
|---|---|---|
| 页面打不开 / 转圈 | 容器没起完，或首屏在下载 15MB 客户端 | 等 30 秒再刷；`docker logs dsh-dev` 看有没有报错 |
| 其他人从自己电脑打不开，宿主上打开正常 | 端口只绑了 127.0.0.1，或防火墙 | `docker port dsh-dev` 应显示 `0.0.0.0:<端口>` |
| 界面某个入口不显示 | 该插件没加载，或按设计隐藏 | 插件页看有没有「异常」；git 分支 chip 只在工作区本身是 git 仓库时显示 |
| 控制台有红字 `untrusted origin` / `forbidden` | 某道来源围栏没放开 | 正常情况下容器入口已默认放开这 5 道；若报了这个，告诉我具体路径 |
| 插件市场顶部提示「插件市场当前连不上…显示的是本地缓存目录」 | **正常**：这台机器没有外网 | 不需要处理；有网时它自己会刷新目录。装/更新插件要在能上网的机器上做 |
| `Another DSH plugin command is already running` | 上次异常退出留下的锁 | 删掉 `<树>/data/runtime/plugin-command.lock` 后重启容器 |
| 容器 `unhealthy` 但不自愈 | 没挂 watchdog | 手工 `docker restart dsh-dev`，或按第四节挂上 |
| 升级后想回退 | 会话日志已迁 V4 | 用升级前的快照 `.restore.sh` 还原（**旧版读不了已迁移的数据**） |

---

## 六、绝对不要做的事

1. **不要删容器来"重启"** —— 用 `docker restart`（理由见第三节）；
2. **不要在容器里做"Portable 原地更新"** —— `app/` 在镜像里，重建容器就回退；要升级就换新镜像；
3. **不要改宿主机 Docker 的 `daemon.json`** —— 起容器带 `--security-opt seccomp=unconfined` 就够了；
4. **升级前不要跳过快照** —— V4 迁移不可逆，快照是唯一退路；
5. **容器内 `apt`/`npm` 全局装的东西不会保留** —— 要固化就写进 Dockerfile 重建镜像。
