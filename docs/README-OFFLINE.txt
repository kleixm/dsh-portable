========================================================================
 DSH-Portable 内网离线部署说明
 （主方式：docker 镜像；回退方式：直接解压目录包）
========================================================================
  ★ 本包内核：DeepSeek Harness 0.2.0-rc.2（2026-10-11 从上游 DSH-Portable 0.8.10 移植；
     上一版内核为 0.1.6-alpha.2）。新内核带来两处必须注意的变化：① /api 有了 Host 围栏，
     容器部署靠 DSH_WEB_FENCE_OFF=1 放开（entrypoint 已默认设）；② 插件有版本兼容门禁，
     由 profile 下的 compatibility.json 做精确版本豁免（本包已写好 9 条）。
     细节见 dsh-shutup/PORTABLE-NOTES.md 第二十八处。

交付物（四个文件放同一个目录即可）：
    dsh-portable-image-<日期>.tar.gz          容器镜像（docker load 用）
    dsh-portable-image-<日期>.tar.gz.sha256   镜像校验值
    dsh-portable-image-<日期>.check.sh          服务器上的"装载 + 自检 + 部署"脚本
    dsh-portable-image-<日期>.ops.sh            日常运维脚本（状态/日志/重启/进容器/备份）
    dsh-portable-image-<日期>.README.txt        本文件
  （回退方式才需要）DSH-Portable-full-<日期>.tar.gz + 同名 .sha256
  下文把镜像文件名简写成 <IMG>。

=======================================================================
 一、方式 A（推荐）：Docker 镜像
=======================================================================

  0) 前提（目标机实测均已满足）
     - 有 docker：目标机是 Docker 20.10.7 ✓（本镜像就是按 20.10.7 做的）
     - 内核 ≥ 3.10：目标机 4.4.58 ✓
     - 当前用户能执行 docker；不在 docker 组就在命令前加 sudo
     - 不必联网：镜像里已装好一切（含 Node、Python、gcc/g++、git 等）
     - 时区统一**北京时间（UTC+8）**：镜像里已钉死 `TZ=Asia/Shanghai`（`/etc/localtime` 也指向上海），
       容器入口还会再兜一层，**宿主不需要做任何设置**；想换其它时区，起容器时加
       `-e TZ=Asia/Tokyo` 之类即可显式覆盖。
     - ⚠️ 起容器时**必须加** `--security-opt seccomp=unconfined`：
       Docker 20.10.7 的默认 seccomp profile 缺 clone3 规则（20.10.9 才补），
       而本镜像的 glibc 2.35 创建线程要用 clone3 → 被拒后 Node 直接崩。
       原因、实测与替代方案见第九节。check.sh 已经替你加上了。

  1) 拷贝到服务器并校验
        cd /data/lxs
        sha256sum -c <IMG>.sha256

  2) 一键部署（推荐；脚本会自己做完整自检）
        ./dsh-portable-image-<日期>.check.sh --deploy
     它按顺序做：校验 sha256 → 查内核/docker/端口 → docker load → 建状态目录
     → 起容器 → 等 HTTP 200 → 在容器内跑 offline-check.sh → 打印其他人该访问的地址。
     只想"先试一下能不能跑"、不正式部署（用完就删）：
        ./dsh-portable-image-<日期>.check.sh
     当前用户不能直接用 docker 时：
        sudo DOCKER="sudo docker" ./dsh-portable-image-<日期>.check.sh --deploy

  3) 等价的纯手工命令（想自己掌控时用）
        # 装载镜像（.tar.gz 要先解压成 tar 流）
        gzip -dc <IMG> | docker load

        # 五个目录：状态 / 记忆 / 工作区 / 容器 HOME / 工具输出溢出
        sudo mkdir -p /data/lxs/dsh-state/dsh-home /data/lxs/dsh-state/dsh-meow \
                      /data/lxs/dsh-state/dsh-root /data/lxs/dsh-state/dsh-tmp /data/lxs/workspace
        sudo chown -R "$USER" /data/lxs/workspace    # 工作区归你的用户，好在宿主上直接改代码

        # 启动（**宿主端口随便填**，容器内固定 3080；常驻 + 开机自启）
        # ⚠️ --security-opt seccomp=unconfined 是**必需**的，原因见第九节
        sudo docker run -d --name dsh --restart unless-stopped --init \
          --security-opt seccomp=unconfined \
          -p 3080:3080 \
          -e TZ=Asia/Shanghai \
          -v /data/lxs/dsh-state/dsh-home:/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable/data/dsh-home \
          -v /data/lxs/dsh-state/dsh-meow:/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable/.dsh-meow \
          -v /data/lxs/workspace:/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable/workspace \
          -v /data/lxs/dsh-state/dsh-root:/root \
          -v /data/lxs/dsh-state/dsh-tmp:/tmp \
          -e TMPDIR=/tmp \
          dsh-portable:<tag>

        浏览器打开  http://<服务器IP>:3080/
        （服务在容器内绑 0.0.0.0，宿主上 -p 默认也绑 0.0.0.0：
          任意网段、任意主机名/IP 都能访问；换 IP 不用改任何配置。）

        **端口不是必须 3080**：`-p` 左边是宿主端口，随便换（如 `-p 8080:3080`）；
        右边的 3080 是容器内部的端口，只在容器自己的网络命名空间里，不占宿主端口。
        用 check.sh 时不显式给 HOST_PORT 的话，3080 被占会自动往上找一个空闲端口。

  4) 五个目录说明（重要）
     · data/dsh-home  会话历史、工作区注册表、已装插件 profile、设置、模型凭据
     · .dsh-meow      跨会话记忆库（meow-memory，中文）
     · **workspace**  工作区：放各项目的工程（容器内 = DSH-Portable/workspace）。
       建议一个项目一个子目录、子目录里放各自的工程；在 DSH 里"添加工作区"时选
       **带 .git 的那一层**（code-index 按 git 根索引）。一个仓库里有多个工程时，
       用 dsh-multi-folder 把其余目录加成"次级工作目录"。
     · dsh-root       容器里的 **HOME**（挂到 `/root`）：插件写在 home 下的状态，
       例如 raw-html 的渲染/美学开关（`~/.dsh/dsh-raw-html-v2-state.json`）、
       meow-memory 的窗口索引（`~/.dsh-meow/`）、pnpm 缓存（`~/.cache/`）。
       **不挂它的话，容器一重建这些就回到默认值**（表现为"开关被重置"）。
     · dsh-tmp        工具输出的**溢出文件**（挂到 `/tmp`，并设 `TMPDIR=/tmp`）：
       DSH 会把超长工具结果落到 `$TMPDIR/dsh-spill-*/`，会话日志里引用它 ——
       不挂的话容器重建后，旧会话里那些大块输出读不回来。
     · data/dsh-home 与 .dsh-meow **首次**启动时若是空的，会自动用镜像里内置的种子填上
       （所以现成的会话历史与记忆会一起带过去）；之后完全以宿主目录为准，
       以后换新镜像也不会覆盖它们。其余三个目录从空开始即可。
     · 想从零开始：清空对应目录后重启容器即可。

  5) 日常操作
         docker logs -f dsh            看日志
         docker restart dsh            重启
         docker stop dsh / docker start dsh
         docker exec -it dsh bash      进容器（装东西、翻文件）
         换端口：docker rm -f dsh 后用 HOST_PORT=<新端口> 再跑一次 check.sh --deploy
         升级：docker rm -f dsh 之后用新镜像再执行一次 check.sh --deploy
               （五个目录都不动 ⇒ 会话、记忆、凭据、工程、插件开关都保留）
         备份：tar -czf dsh-backup-$(date +%F).tar.gz -C /data/lxs dsh-state workspace
         看端口映射：docker port dsh
         注意：容器内 apt/npm 全局装的东西**重建容器就丢**（要固化就改 Dockerfile 重建镜像）；
               而 DSH 插件 / 会话 / 记忆 / 工程 / 插件开关都在上面五个目录里，**会保留**。

  6) 容器里已装好的开发环境（三条技术栈都能用）
     · Node.js v24.19.0 + npm / npx / corepack
       （就是包内自带的那份运行时，软链到 /usr/local/bin，版本与跑 DSH 的完全一致）
     · git、openssh-client、rsync、ca-certificates
     · Python 3.10 + pip + venv + Python 开发头文件
     · gcc / g++ / make / cmake / pkg-config（build-essential）
     · vim、nano、zsh、tmux、less、jq、unzip、zip、zstd、xz、file、curl、wget
     · procps / psmisc / iproute2 / net-tools / lsof
     ⚠️ 容器里**没有** Qt，也没有你们项目自己的 SDK/工具链：
        要在容器内构建 Qt 工程，得自己把 Qt 装进镜像；
        或者把工程放在宿主目录里、用宿主上现成的工具链构建（agent 都能跑）。
     ⚠️ 要 C/C++ 语义诊断（clangd）需要重建镜像并加 --build-arg WITH_CLANGD=1。

=======================================================================
 二、方式 B（回退）：直接解压目录包
=======================================================================
  什么时候用它：
    ① 服务器上不能装/不能用 docker；
    ② 本镜像在目标机上起不来 —— 极老内核（目标机 4.4.58）配老版 Docker 时，
       glibc 2.33+ 的用户态可能被 seccomp 把 clone3 / faccessat2 拒成 EPERM，
       表现为容器一启动就 fork/exec 失败。check.sh 会明确报出这种情况。
       生产上允许自己另跑，不影响其它功能。
  步骤：

  0) 准备挂载点（只有 /data/lxs 不存在时才需要这一次 sudo）：
        sudo mkdir -p /data/lxs && sudo chown "$USER":"$USER" /data/lxs

  1) 解压（归档内已含 DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable 整条
     路径，tar 会自动建中间目录，**不需要手动 mkdir**）：
        cd /data/lxs
        tar -xzf /path/to/DSH-Portable-full-<日期>.tar.gz
        sha256sum -c DSH-Portable-full-<日期>.tar.gz.sha256

  2) 自检：
        cd /data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable && ./offline-check.sh

  3) 启动：
        cd /data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable && ./dsh web --port 3080
     后台常驻：
        cd /data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable && \
          setsid nohup ./dsh web --port 3080 > /tmp/dsh.log 2>&1 &

     时区：启动器（launcher）会给裸跑注入 `TZ=Asia/Shanghai`，所以**裸跑同样是北京时间**，
     与宿主时区无关（宿主若是 UTC 也不会差 8 小时）。想跟随宿主或换别的时区，启动前
     `export TZ=$(cat /etc/timezone)` / `export TZ=Asia/Tokyo` 显式覆盖即可（显式值优先）。

  ⚠️ 路径必须落到 /data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable：
     包内的会话索引与工作区注册表都按这个绝对路径记录，路径不符会看不到旧会话
     （网页里表现为"会话有记录、但落在「未分组」下面"）。万一解压到别处，在本目录跑：
        ./align-paths.sh --dry-run     # 先看会改什么，不动文件
        ./align-paths.sh               # 真正修复（改完重启 DSH）

  如需 IPv6 客户端访问（自检脚本会告诉你本机是否双栈）：
        ./dsh web --host :: --port 3080      # 双栈时同时接受 IPv4

=======================================================================
 三、目录结构（两种方式共用；容器里也一样）
=======================================================================
  dsh               启动脚本（唯一入口，自定位）
  runtime/node      内置 Node v24.19.0（glibc-217 兼容构建，glibc ≥2.17 即可）
  app/              DSH 主程序（原地更新只替换这里）
  launcher/         便携启动器（含本次的本地适配）
  container/        容器化：Dockerfile、entrypoint.sh、构建/自检脚本
  data/dsh-home     DSH_HOME：配置、会话、凭据、已装插件 profile
  data/pnpm-store   离线包仓库（离线装插件用）
  workspace/        默认工作区
  dsh-shutup/       插件源码 + PORTABLE-NOTES.md（部署手册，21 处适配的实测记录）
  .dsh-meow/        跨会话记忆库（meow-memory，中文）
  offline-check.sh  自检脚本
  README-OFFLINE.txt 本文件

=======================================================================
 四、本次已做的本地适配（详情见 dsh-shutup/PORTABLE-NOTES.md）
=======================================================================
  1. 绑定 0.0.0.0，并为 web 启动注入 desktop-bridge 补丁层，
     使 LAN 客户端也能用「更新 / 桌面与数据」等维护菜单
  2. 去掉设置页的非 loopback 门禁、/api 的 Host 白名单，
     任意 IP / 主机名 / IPv6 均可正常使用
  3. 修复 Portable 导入预检的 js-yaml schema bug
  4. 修正 allowBuilds 语义（漏写会触发 ERR_PNPM_IGNORED_BUILDS 导致市场安装回滚）
  5. 卸载会拖垮每轮对话的 dsh-workspace-memory，改装 meow-memory 跨会话记忆
  6. Agent Teams 三行写进 profile 的 cordis.patch.yml（市场不会改写该文件）
  7. 内置 Node 换成 Node 官方的 glibc-217 兼容构建（版本号仍 v24.19.0，
     objdump 复核只依赖 GLIBC ≤2.17），使包能在 glibc 2.17~2.27 的老系统上启动
  8. 加装 dsh-code-index（tree-sitter WASM 结构化代码索引，覆盖 C/C++、Python、
     TS/JS 等）。它按 git 根工作：要把带 .git 的源码工程目录设为工作区
  9. 删掉 profile 补丁层里那条 `- id: code-index / disabled: true`
     —— 否则新装的 dsh-code-index 会被覆盖成 disabled，表现为"装了没反应"
 10. 加装 dsh-quick-toc（会话大纲：侧栏/全幕布大纲、标题·全文·跨会话检索、
     记住阅读位置）。**换机或重装后需在浏览器硬刷新（Ctrl+Shift+R）才出现面板**。
     已知小瑕疵：它按旧槽位 settings.plugin.item 挂设置卡片，而本包是
     0.1.6-alpha.2（槽位已改名），设置卡片可能不显示，面板与功能不受影响。
     ⚠️ **本版它已安装但处于「禁用」状态**（不在 profile 的 dsh.profile.bundles 里）：
     它的「自动加载历史 / autoLoad」默认开启，会随读者上滚把整段历史一页页拉进页面，
     而 DSH 对话区**没有虚拟滚动** ⇒ 长会话越用越卡（实测本会话被拉进 7498 条事件 / 45MB）。
     本包改用 **DSH 自带的右侧轮次刻度（turn-rail）** 做导航：全会话刻度、未加载轮次灰显、
     悬停预览、点击按需加载——不装插件也不卡。若仍想要文本大纲/跨会话检索，在「插件」页
     启用 quick-toc，并**务必**关掉它的「自动加载历史」；此时滚到顶会出现 DSH 自带的
     「加载更早」按钮，点一次加载一页。
 11. 加装 dsh-lint-loop（把仓库自带 linter 变成工具：lint_diagnostics /
     lint_workspace_errors / lint_fix）。0 依赖、不联网、不捆绑 linter；
     **不含 C/C++**；仓库没配 linter 时它保持沉默。
     ⚠️ 它在 agent/turn-stopping 上装了一道**有界**的完成门禁（默认每轮最多
     追加 2 步，只为修掉本轮编辑引入的 lint 错误；gate: false 可整关）
 12. 加装 dsh-multi-folder —— 给工作区配置"次级工作目录"（Workspace Write 下
     agent 对次级目录有同等读/写/编辑/执行权）。用法：主工作区设成带 .git 的
     源码工程（这样 code-index 能索引），另一个文件夹加成次级目录。
     语义限制：cwd 留在主工作区的命令无法在次级目录里创建文件
 13. 加装 dsh-messages-sanitizer —— 会话卡死的保险：工具调度崩溃留下的孤儿
     tool_calls 会让之后**每一轮**都被 400 INVALID_REQUEST 拒绝；本插件自动修复
 14. 容器化：新增 container/（Dockerfile、entrypoint.sh、构建与自检脚本）
     与树根 .dockerignore。基础镜像 ubuntu:22.04，树 COPY 到规范路径，
     状态走数据卷，`plugin-command.lock` 由入口在启动时自动清理。
 15. 加装 dsh-raw-html-v2（VCP 视觉卡片：正文里直接输出的裸 HTML 渲染成卡片）
     与 @nagi-ovo/dsh-visualize（可视化卡片工具）。**可视化用的图形库
     （Chart.js 4.4.1 / d3 7.9.0）已内联进卡片帧文档、零外链 ⇒ 断网也能画图**；
     随包字体已瘦身（26 款 65MB → 6 款 11MB，container/slim-raw-html-fonts.sh 可还原）。
 16. 修掉"卡片规范压根没送给模型"的三层问题（插件客户端缺 export.inject /
     DSH 核心通用 RPC 通道注册的 bug / 插件 host 半开关默认关）⇒ 卡片从"模型裸猜"
     变成按 DESIGN.md 规范生成，"内容贴左、宽度不满 100%"随之消失。
 17. 三个环境开关**默认打开**：DSH_SIDEBAR_FENCE_OFF / DSH_TASK_BOARD_FENCE_OFF /
     DSH_GIT_GRAPH_FENCE_OFF。上游插件自带 loopback/Host 围栏，在"服务器 + 局域网
     浏览器"拓扑下必然 403（表现为文件树空白、"登录状态已失效"等）；且其他人浏览器
     （老内核）对同源 GET **既不发 Origin 也不发 Sec-Fetch-***。故放开为"只拒绝显式
     cross-site"。安全含义见第六节；想收紧就把 launcher（裸跑）与 entrypoint.sh（容器）里那三行默认值改回 0。
 18. 本地补丁脚本现 **65 条**（本树实际生效 76 条；未装的可选插件相关条目自动跳过），
     其中 15 条是「把已装插件的英文说明中文化」（含 dsh-genui）、3 条是新装插件（Archify / dsh-element-source / dsh-genui）的详细中文说明+用法、
     1 条是 element-source 的 LAN 围栏开关、2 条是 raw-html-v2 卡片悬浮按钮的滚动跟随修复
     （2026-10-09，见 PORTABLE-NOTES 第二十二 / 二十三 / 二十四处）。
     并内置"假阳性审计"（补丁没真打上会报警）与 optional 语义。
     （2026-10-09 订正：原写 73 条，更早写 54 条 —— **补丁条数不写死，一律以 container/apply-local-patches.sh 的实际输出为准**。）
     打包脚本（build-image.sh / pack-tree.sh）的验收阶段会**抓服务端真实拼接的 bundle 编译一遍**，
     任一 bundle 解析不过就直接判失败 —— 这是本项目最容易"一改就整段白屏"的地方。
     **装 / 卸任何插件后都必须重跑** container/apply-local-patches.sh
     **与** container/slim-raw-html-fonts.sh（pnpm 重链会覆盖前者、带回字体）。
     ⇒ 容器方式已把这步放进 entrypoint：**每次启动自动重跑一遍（自愈）**，
       其他人在界面上怎么启停插件，下次重启都是修好的状态。
 19. 再加两个 dsh-web 家族插件并全部修到可用：`@linxin666/dsh-client-ui-task-board`
     （任务看板：左侧栏入口 / 中间面板 / 设置卡）与 `dsh-client-ui-git-graph`（Git 图谱 / 分支 chip）。要点：
       · 它们的宿主 API 自带 loopback 围栏、同源标记只认 Origin/Sec-Fetch-*，而老内核浏览器
         对同源 GET 二者都不发 ⇒ 由 DSH_TASK_BOARD_FENCE_OFF / DSH_GIT_GRAPH_FENCE_OFF 放开
         （默认值已在 launcher 与 entrypoint 里注入）。
       · 看板面板原来点旁边不关，会挡住 DSH 自己的「插件」页 ⇒ 已修为点面板之外就关。
       · 它的设置卡原挂 0.1.6-alpha.2 里已不存在的 settings.plugin.item，一次刷 223 条警告
         ⇒ 已改挂 settings.plugins.tab（按插件行 id ui-task-board）并只警告一次。
       · 两个包内含客户端遥测（dsh-market.com）⇒ 已清空端点、不外发。
       · **Git 分支 chip 的前提**：会话所在目录必须**恰好是一个已注册的工作区**、且该工作区
         **本身是 git 仓库** —— 用「添加工作区」把仓库目录登记进来即可。

 20. 工程化补强（2026-10-11，吸收社区镜像做法，**不改交付形态**）：`VERSION.json` 现在
     是版本/条数/内核的**单一真相源**（由 `container/gen-version-json.sh` 生成），
     `container/check-version-consistency.sh` 会把它与两份文档、profile、Dockerfile 逐项核对，
     并已作为**打包硬门槛**挂进 `build-image.sh` / `pack-tree.sh`（不一致就打不出来）——
     此前这些数字散落四处、靠手工同步，已反复订正三次。
     同时新增：镜像自带 `HEALTHCHECK` + 宿主 `container/watchdog.sh`（cron 每 5 分钟，
     卡死自动重启 —— 此前只有"进程退出"能自愈）、`container/snapshot.sh` 与
     `container/restore-snapshot.sh`（升级前快照与回退；`check.sh --deploy` 检测到已有状态
     时会**自动快照**，`DEPLOY_SNAPSHOT=0` 可关）、`container/check-upstream.sh`
     （查上游新版本）、镜像额外标签 `<日期>-dsh<内核版本>`。详见 PORTABLE-NOTES 第二十五处。
 21. 容器改为**以 uid 1000 运行**（镜像里建 `dsh` 用户、`HOME=/home/dsh`、状态卷④从 `/root`
     改挂 `/home/dsh`）：容器写进挂载卷的文件在宿主上就是普通用户属主 ⇒ **不再有 root 属主污染**
     （此前 `root:600` 的文件宿主读不了、也备份不了，每次都要用一次性容器 chown）。
     同时：镜像改**多阶段构建**（apt 与 pnpm 安装不再每次重跑，重打约 15 分钟 → 5~6 分钟）、
     `.dockerignore` 真正排除 `data/pnpm-store`（650MB）⇒ 镜像 **3.04GB → 2.4GB**、
     交付包 **1.2GB → 917MB**。**老部署升级前要先清一次属主**（命令见 PORTABLE-NOTES 第二十六处，
     注意 `find … -user root | xargs chown -h 1000:1000` 里的 `-h` 不能省）。

 22. 内网离线短路（2026-10-11，实测后加的 4 条补丁）：容器里有三个端点会去**联网**，内网完全离线时
     只能一路等到超时 —— `/dsh-market/registry`（缺省）实测 **12632ms 才 502**、
     `/dsh-portable/engine-versions` 与 `/dsh-portable/product-versions` 各 **5007ms 才 500**
     （来源：官方便携插件 `@wsl043/dsh-portable-plugin-market` 与 `@wsl043/dsh-portable-desktop-bridge` 的 host 半）。
     处置：**有网就用、没网就提示** —— 市场目录先秒读本地缓存渲染，再对市场域名做一次**快速连通性探测**
     （`DSH_MARKET_PROBE_TIMEOUT_MS`，默认 2500ms）：探测不通就直接显示本地缓存并在界面上给一行中文提示
     （**不再白等 30 秒**），探测通过才联网刷新；`DSH_MARKET_OFFLINE=1` 可强制完全不联网。
     两个版本端点包一层 **800ms 快速超时**（`DSH_VERSION_PROBE_TIMEOUT_MS` 可调）。
     实测：市场 refresh **1566ms**（有网）/ **153ms**（模拟断网，返回本地缓存 + 提示）、两个版本端点
     **811ms / 807ms**（`?mode=cache` 143ms、首页仍 200）⇒ 确定性省下 21~28 秒。
     验证方式见 PORTABLE-NOTES 第二十七处与**第三十处**（含用 `vm` 单跑 helper 的行为级验证，
     以及"界面一直转圈"那个补丁 bug 的根因与教训）。

=======================================================================
 五、离线相关约定
=======================================================================
  - 启动过程不做任何联网检查（更新检查类开关已全部关闭）
  - 已安装的插件全部随包携带，离线可用
  - 插件市场在离线环境无法联网拉取新插件（正常现象）：
    打开市场会**秒出本地缓存的目录**，并在顶部给一行「插件市场当前连不上…显示的是本地缓存目录」的提示；
    有网时它自己会刷新。装/更新插件需要在能上网的机器上做；
    对本地已装插件的管理功能正常
  - 模型 API 需指向你们内网可达的地址（在设置里配置，凭据随包携带）
  - 镜像里已装好开发工具链，**不需要**在服务器上 apt 联网安装任何东西

=======================================================================
 六、安全提醒（按你的要求有意放开）
=======================================================================
  - 无 token、无鉴权：内网能访问该端口的人都能读写设置、执行维护操作
  - 建议只在可信内网开放，必要时用防火墙限制来源 IP
  - 容器默认以 root 运行（为了 LAN 用户能用「更新 / 桌面与数据」）。
    副作用：状态目录里新建的文件在宿主机上属主是 root。
    想改属主：sudo chown -R <你的用户> /data/lxs/dsh-state

=======================================================================
 七、已知限制
=======================================================================
  1. 会话记录按「工作区绝对路径」编码存放：换机器/换目录后界面里看不到旧会话
     （数据还在 data/dsh-home/sessions/ 里，文件不会丢）
  2. 侧栏终端需要 glibc ≥ 2.34：
     · 容器方式：镜像里是 glibc 2.35 ⇒ **侧栏终端可用**
     · 目录包方式：取决于宿主 glibc；< 2.34 时终端不可用，其余功能不受影响
       （node-pty 是懒加载，已实测不影响启动）
  3. （目录包方式）不能从只读介质直接运行，必须先拷到可写盘
  4. 若提示 "Another DSH plugin command is already running"：
     删掉 data/runtime/plugin-command.lock 后重试（异常退出的残留锁）。
     容器方式下入口脚本每次启动都会自动清掉它
  5. 容器方式下**不要**在界面里做"Portable 原地更新"：app/ 在镜像层里，
     重建容器就回退了。要升级就换新镜像 + 重建容器（状态卷不受影响）
  6. 容器里没有 Qt / 项目自有 SDK，见「方式 A」第 6 条
  7. （容器方式）起容器**必须**带 `--security-opt seccomp=unconfined`（见第九节）。
     忘了带的话容器会立刻退出，日志里是 Node 的线程断言失败

=======================================================================
 八、备份与恢复
=======================================================================
  · 容器方式：状态全在 /data/lxs/dsh-state
        tar -czf dsh-state-$(date +%F).tar.gz -C /data/lxs dsh-state
    恢复：解回同路径，再 --deploy 一次
  · 目录包方式：停止服务后，整个 DSH-Portable 文件夹就是全部数据，整体拷贝即备份
  · 两种方式都**不要**用 `dsh portable backup`：它只带 profiles 配置，
    会漏掉根目录内容（dsh-shutup/ 等）

=======================================================================
 九、为什么基础镜像选 ubuntu:22.04（取舍，写清楚免得以后被误导）
=======================================================================
  · 网上常见的说法是"宿主 glibc 2.23 跑不了官方 Node（要 2.28+），所以容器要
    新 glibc" —— **在本包里这个理由不成立**：包内自带 glibc-217 构建的
    Node v24.19.0，在任何 glibc ≥2.17 上都能跑，不依赖镜像或宿主的 Node。
  · 选 22.04 的真正理由只有一个：它的 glibc 2.35 ≥ 2.34，
    node-pty 的预编译 pty.node 能直接加载 ⇒ **侧栏终端可用**
    （实测两份 pty.node 的加载失败原因就是且只是 glibc 版本：
      app 那份要 2.28、profile 那份要 2.34。所以容器里不需要重编）。
  · **必需参数 `--security-opt seccomp=unconfined`（实测，不是"可能"）**：
    Docker 20.10.7 的默认 seccomp profile **没有 clone3 规则**（moby 到 20.10.9
    才补上），而 glibc 2.34+（本镜像 2.35）创建线程会走 clone3；被 seccomp 拒成
    EPERM 时 glibc **不会**回退（它只对 ENOSYS 回退），于是 Node 直接 abort：
        Assertion failed: (0) == (uv_thread_create(t.get(), start_thread, this))
    实测：默认 seccomp 下容器里 `node -e '0'` 必崩；加上 `--security-opt
    seccomp=unconfined` 之后 `node -v` / `npm -v` 都正常。
    **你的服务器也是 Docker 20.10.7，所以这是硬要求**（check.sh 已经替你加上）。
    注意 `node -v` 在默认 seccomp 下也能打印版本（它提前退出、不起线程），
    所以"能打印版本"不等于可用。
    · 为什么不在服务器上改 daemon.json 一劳永逸：改 daemon 必须重启 docker，
      会把服务器上**其他**正在跑的容器一起重启 —— server1 上还有别的负载，
      所以只用运行参数，绝不碰 daemon。
    · 想彻底解决：把 docker 升到 20.10.9+（默认 profile 里就有 clone3）。
    · 容器入口会在启动时自检 Node，遇到这个问题会直接打印解法，不会静默崩溃。
  · 旧内核的另一个风险（faccessat2）在开发机 4.15 上实测**没有**触发：
    300 次 access 全部成功、30 次 fork 全部成功、容器内 apt 正常。
    开发机内核 4.15 与服务器 4.4 都缺这两个系统调用，所以这条验证有参考价值；
    但最终仍以目标机上 check.sh 的结果为准。
  · 不用 24.04+：内核 4.4 上更激进的新用户态更容易出问题。

=======================================================================
 十、容器运维与常见问题（FAQ）
=======================================================================
 Q1 容器里是什么系统？有账号密码吗？能 ssh 进去吗？
    Ubuntu 22.04。容器里的 root **没有密码**（/etc/shadow 里是 `*`，不可登录），
    而且**没装 sshd、没有 sudo、没有 systemd** —— 所以**不能 ssh 进容器**，
    也用不到密码。进容器只有一条路：在**宿主机**上执行
        docker exec -it dsh bash          （或 ./dsh-ops.sh shell）

 Q2 宿主重启后服务会自动起吗？
    会。容器是 `--restart unless-stopped`，宿主上的 docker 服务也已设为开机自启
    （`systemctl is-enabled docker` = enabled）。宿主重启 → docker 起 → 容器起 → 服务起。
    除非你手动 `docker stop` 过它，否则不会被落下。

 Q3 harness 崩了会自动恢复吗？
    · **进程退出**（崩溃/被杀/OOM）→ 会。Docker 立刻重启容器。实测：
      pkill 掉容器里的 harness → RestartCount 0→1，**约 3 秒后 HTTP 200**。
    · **进程没退出但卡死/无响应** → **不会**自动恢复（镜像里没有健康检查）。
      这时手动重启一次即可（见 Q4）。想要自动，可以在宿主上定时跑
      `./dsh-ops.sh health`（cron），失败就 `restart`。

 Q4 怎么手动重启？怎么远程操作？
    在宿主机上：
        docker restart dsh                （纯重启）
        ./dsh-ops.sh restart              （重启并等到 HTTP 200 再返回）
        docker stop dsh / docker start dsh   （停掉后不会自动重启，直到 start）
    从别的机器远程操作＝先 ssh 到宿主机，再执行上面的命令：
        ssh <用户>@<宿主机IP> 'docker restart dsh'
    （你已在 docker 组里就不需要 sudo；不在就加 sudo。）

 Q5 怎么看日志、怎么确认它是不是好的？
        docker logs -f --tail 100 dsh     看服务日志
        ./dsh-ops.sh health               探一次 HTTP，异常时自动打最近日志
        ./dsh-ops.sh status               状态/端口/重启次数/五个目录/磁盘
    容器内 DSH 自己的日志在 容器内 .../data/logs/（可 `docker exec -it dsh bash` 进去看）。
    日志已限长：单文件 20MB、最多 5 个（`--log-opt max-size=20m --log-opt max-file=5`），
    不会把宿主磁盘写满。

 Q6 容器里装的东西哪些会保留？
    ✅ 保留：DSH 插件、会话、记忆、工程 —— 都在三个宿主目录里。
    ❌ 会丢：容器内 apt / npm 全局装的包、改过的系统配置 —— 重建容器就回到镜像原样。
    要固化就写进 container/Dockerfile 重建镜像。

 Q7 容器能访问内网吗？模型网关写 127.0.0.1 行不行？
    能出网（NAT），内网 IP 直接可达。但**容器里的 127.0.0.1 是容器自己**，
    不是宿主机 —— 如果模型网关跑在宿主机上，要写宿主机的内网 IP，不能写 127.0.0.1。

 Q8 怎么升级 / 换端口？
        docker rm -f dsh
        HOST_PORT=8080 ./dsh-portable-image-<新日期>.check.sh --deploy
    五个目录不动 ⇒ 会话、记忆、工程、插件开关都保留。脚本会识别"旧容器自己占着端口"
    并先把它删掉，不会误报冲突。

 Q9 数据怎么备份、怎么恢复？
        ./dsh-ops.sh backup     →  dsh-backup-<日期>.tar.gz（状态+记忆+工作区）
    恢复：解回原路径，再执行一次 `--deploy`。

