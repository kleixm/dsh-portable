# syntax=docker/dockerfile:1
# =============================================================================
#  DSH-Portable —— 内网离线部署用的容器镜像
#
#  两个构建目标（同一个 Dockerfile，构建上下文都必须是**树根**）：
#
#    发布镜像（把整棵树 COPY 进镜像）：
#        ./container/build-image.sh
#      ≈ docker build -f container/Dockerfile --target release -t dsh-portable:TAG .
#
#    开发容器（树在运行时 bind mount 进来，镜像里不放树）：
#        ./container/run-dev.sh
#      ≈ docker build -f container/Dockerfile --target dev -t dsh-portable:dev .
#
#  ⚠️ 硬约束：容器内路径必须**完全等于** ${APP_ROOT}
#     （树里 469 个绝对符号链接、data/portable.json 的 lastRoot、
#      data/dsh-home/storages/workspace.json 都写死了这个路径）。
#      换路径 ⇒ 符号链接断裂 + 网页里旧会话落进「未分组」。
#
#  ⚠️ 为什么是 ubuntu:22.04：**唯一**理由是它的 glibc 2.35 ≥ 2.34，
#     node-pty 的预编译 pty.node 能直接加载 ⇒ 侧栏终端可用。
#     注意：本包**自带** glibc-217 构建的 Node v24.19.0，不依赖镜像或宿主的
#     Node —— "宿主 glibc 2.23 跑不了 Node 22，所以要新 glibc" 这个常见说法
#     在这里不成立（实测两份 pty.node 的加载失败原因就是且只是 glibc 版本）。
#
#  ── 以 uid 1000（用户 dsh）运行 ──────────────────────────────────────────────
#  早先镜像以 root 跑，容器写进**宿主挂载卷**的文件在宿主上就是 root 属主
#  （常见 600 权限）⇒ 宿主用户读不了、备份不了，每次都得出动一次性容器 chown，
#  还踩过"文档被写成 root:600 连自己都打不开"。现在统一以 uid 1000 运行：
#    · 树用 `COPY --chown=1000:1000` 一次给对属主（**不要**用 RUN chown -R，
#      那会让这一层把所有文件再存一份，镜像体积直接翻倍）；
#    · HOME=/home/dsh；状态卷 dsh-root 挂到 /home/dsh（不再是 /root）；
#    · 构建期的补丁脚本也以 1000 跑 —— 它改过的文件属主必须是 1000，
#      否则将来在容器里（同为 1000）需要重打补丁时会写不进去。
#
#  ── 多阶段与层缓存 ───────────────────────────────────────────────────────────
#  树（1.7GB）一变，`COPY . ` 之后的所有层都会失效。所以把"与树无关的重活"
#  全都前移或独立成阶段，让日常"改个文档/脚本再重打"只重建最后一层：
#    · base 阶段：apt 工具链（最慢，与树无关）；
#    · pnpm-stage：只 COPY runtime/node 后装 pnpm（不再每次构建都联网装）；
#    · release：COPY 树 → 取 pnpm → 种子 → 清残留 → 补丁 → node-pty 验证。
#  ⚠️ 注意 data/pnpm-store 已在 .dockerignore 里排除（省 559MB）：离线环境本来
#     也装不了 registry 包，而容器内从**本地 tarball** 装插件不需要它。
# =============================================================================

FROM ubuntu:22.04 AS base

# 规范路径写进 ENV：后续 stage 与运行中的容器都能直接用，且不允许被改
# （它就是一条硬约束，不是可调参数）。HOME 指向非 root 用户的家目录。
ENV APP_ROOT=/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable \
    DSH_PORT=3080 \
    HOME=/home/dsh \
    DEBIAN_FRONTEND=noninteractive \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    TZ=Asia/Shanghai

# 需要 clangd（C/C++ 语义诊断，约 +250MB）时：--build-arg WITH_CLANGD=1
ARG WITH_CLANGD=0

# -----------------------------------------------------------------------------
#  工具链：按三条技术栈准备（Python 后端 / C++·Qt / 前端）
#  ⚠️ 容器里**没有** Qt 与你们项目自己的 SDK；要在容器内构建 Qt 工程得另行
#     装进来，或者把工程放在挂载目录里、用宿主上已有的工具链构建。
#  ⚠️ 这里不另装一份 Node：镜像里的 node/npm/npx 是软链到包内自带的
#     runtime/node（v24.19.0），保证与跑 DSH 的运行时完全同一个版本。
# -----------------------------------------------------------------------------
RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        ca-certificates curl wget git openssh-client rsync \
        build-essential gcc g++ make cmake pkg-config \
        python3 python3-dev python3-pip python3-venv \
        vim nano zsh tmux less \
        jq unzip zip zstd xz-utils file \
        procps psmisc iproute2 net-tools lsof \
        tzdata; \
    ln -snf /usr/share/zoneinfo/$TZ /etc/localtime; \
    echo "$TZ" > /etc/timezone; \
    rm -rf /var/lib/apt/lists/*

RUN set -eux; \
    if [ "$WITH_CLANGD" = "1" ]; then \
      apt-get update; \
      apt-get install -y --no-install-recommends clangd; \
      rm -rf /var/lib/apt/lists/*; \
    fi

# 非 root 运行用户（uid 1000）：与宿主上常见的部署用户同号，
# 这样容器写进挂载卷的文件，宿主用户天然可读可写可备份。
RUN set -eux; \
    groupadd -g 1000 dsh 2>/dev/null || true; \
    useradd -u 1000 -g 1000 -d /home/dsh -m -s /bin/bash dsh 2>/dev/null || true; \
    mkdir -p /home/dsh; \
    chown -R 1000:1000 /home/dsh

COPY container/entrypoint.sh /usr/local/bin/dsh-entrypoint
COPY container/rebuild-node-pty.sh /usr/local/bin/rebuild-node-pty
RUN chmod 0755 /usr/local/bin/dsh-entrypoint /usr/local/bin/rebuild-node-pty

WORKDIR ${APP_ROOT}
ENTRYPOINT ["/usr/local/bin/dsh-entrypoint"]

# =============================================================================
#  dev —— 开发容器：镜像里只有工具链，树靠 `-v <树>:$APP_ROOT` 挂进来
# =============================================================================
FROM base AS dev

CMD ["zsh"]

# =============================================================================
#  pnpm-stage —— 只依赖 runtime/node 的"重活"独立成层：树一变不用重新联网装
# =============================================================================
FROM base AS pnpm-stage

COPY runtime/node/ /opt/node-with-pnpm/
ENV PATH=/opt/node-with-pnpm/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

RUN set -eux; \
    npm i -g --prefix /opt/node-with-pnpm pnpm@11.11.0; \
    /opt/node-with-pnpm/bin/pnpm -v

# =============================================================================
#  release —— 发布镜像：整棵树 COPY 到规范路径；状态目录由 -v 挂出来
# =============================================================================
FROM base AS release

# 属主一次给到 1000（COPY --chown 不会额外占一层；用 RUN chown -R 会让层翻倍）
COPY --chown=1000:1000 . ${APP_ROOT}/

# pnpm：从预备阶段取（`dsh plugin add/remove` 依赖它）。不要依赖 corepack ——
# corepack 的缓存在 $HOME/.cache，而 HOME 是数据卷（镜像里预置的会被卷遮住），
# 且 `corepack prepare` 需要联网（目标机完全离线）。
COPY --from=pnpm-stage --chown=1000:1000 /opt/node-with-pnpm/lib/node_modules/pnpm ${APP_ROOT}/runtime/node/lib/node_modules/pnpm

# 系统 PATH 上的 node/npm/npx/pnpm，以及 /workspace 短路径别名
# （别名在这里建：运行期 entrypoint 以 1000 跑，写不了容器根目录 /）
RUN set -eux; \
    ln -sf "${APP_ROOT}/runtime/node/bin/node"     /usr/local/bin/node; \
    ln -sf "${APP_ROOT}/runtime/node/bin/npm"      /usr/local/bin/npm; \
    ln -sf "${APP_ROOT}/runtime/node/bin/npx"      /usr/local/bin/npx; \
    ln -sf "${APP_ROOT}/runtime/node/bin/corepack" /usr/local/bin/corepack; \
    ln -sf "${APP_ROOT}/runtime/node/lib/node_modules/pnpm/bin/pnpm.cjs" "${APP_ROOT}/runtime/node/bin/pnpm"; \
    chmod 0755 "${APP_ROOT}/runtime/node/lib/node_modules/pnpm/bin/pnpm.cjs"; \
    ln -sf "${APP_ROOT}/runtime/node/bin/pnpm" /usr/local/bin/pnpm; \
    ln -sfn "${APP_ROOT}/workspace" /workspace; \
    chown 1000:1000 "${APP_ROOT}"; \
    node -v; \
    npm -v; \
    pnpm -v

# 状态卷首次初始化用的"干净种子"：entrypoint 只在挂载目录为空时拷贝，
# 所以第二次启动起就是宿主上的数据说了算。属主给 1000，拷进卷里才不会变成 root。
COPY --chown=1000:1000 data/dsh-home /opt/dsh-seed/dsh-home
COPY --chown=1000:1000 .dsh-meow     /opt/dsh-seed/dsh-meow

# -----------------------------------------------------------------------------
#  以下全部以 uid 1000 执行
# -----------------------------------------------------------------------------
USER 1000:1000

# 运行期残留绝不能烘进镜像（残留锁会让目标机启动时报
# "Another DSH plugin command is already running"）
RUN set -eux; \
    rm -f "${APP_ROOT}/data/runtime/plugin-command.lock" \
          "${APP_ROOT}/data/runtime/process.json" \
          "${APP_ROOT}"/data/logs/*.log; \
    mkdir -p "${APP_ROOT}/data/runtime" "${APP_ROOT}/data/logs"

# 本地补丁（幂等）：见 container/apply-local-patches.sh 顶部说明。
# 构建时固化 ⇒ 容器里的官方包与 better-sidebar 天生就是打好补丁的版本。
RUN chmod 0755 "${APP_ROOT}/container/apply-local-patches.sh" \
 && "${APP_ROOT}/container/apply-local-patches.sh"

# 侧栏终端：先在容器里**实测** node-pty 的预编译产物能否加载 ——
# 正常情况（glibc 2.35 ≥ 2.34）直接可用、什么也不用做；只有实测失败才在
# 容器内重编。这比"无脑重编一遍"更快，也比"假设它坏了"更诚实。
RUN set -eux; \
    if rebuild-node-pty --verify-only; then \
      echo "node-pty: 预编译产物可直接加载，侧栏终端可用"; \
    else \
      echo "node-pty: 预编译产物不可用，改为容器内重编…"; \
      rebuild-node-pty; \
      rebuild-node-pty --verify-only; \
    fi

# 健康检查：容器里的 DSH 恒监听 3080（对外端口由宿主 -p 决定）。
# --start-period 给足首次启动时间（种子初始化 + 跑本地补丁 + 字体瘦身，实测可达 1 分钟）。
# 注意：Docker 自身不会因 unhealthy 自动重启 —— 那由宿主看门狗 container/watchdog.sh 负责
#       （退出类故障由 --restart unless-stopped 负责，实测约 3 秒恢复）。
HEALTHCHECK --interval=30s --timeout=5s --start-period=120s --retries=3 \
    CMD wget -q --spider "http://127.0.0.1:${DSH_PORT:-3080}/" || exit 1

EXPOSE 3080
