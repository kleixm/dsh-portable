#!/usr/bin/env bash
# =============================================================================
#  DSH-Portable 容器入口
#
#  用法：
#    docker run ... <镜像>                    → 起服务：./dsh web --port $DSH_PORT
#    docker run ... <镜像> zsh                → 只做环境准备，然后 exec zsh（开发容器）
#    docker run ... <镜像> offline-check.sh   → 跑包内自检脚本
#
#  做四件事：
#    ① 状态目录为空时，用镜像里的"干净种子"（/opt/dsh-seed）初始化；
#    ② 清掉上次异常退出留下的 plugin-command.lock（否则新容器起不来）；
#    ③ 起服务前打印端口映射提示；
#    ④ exec 传入的命令（默认起服务），让信号能直达进程。
# =============================================================================
set -euo pipefail

APP_ROOT="${APP_ROOT:-/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable}"
DSH_PORT="${DSH_PORT:-3080}"
# 同上：默认放开 better-sidebar 的 Host 信任围栏（LAN 部署必须）
export DSH_SIDEBAR_FENCE_OFF="${DSH_SIDEBAR_FENCE_OFF:-1}"
# task-board（dsh-web 家族插件）的宿主 API 只认 loopback，LAN 访问必然 403（界面显示
# 「登录状态已失效」）；同法默认放开，只跳过 loopback 要求、同源标记照旧校验。
export DSH_TASK_BOARD_FENCE_OFF="${DSH_TASK_BOARD_FENCE_OFF:-1}"
# git-graph（dsh-web 家族）的 /git 路由只认 loopback 或「已配对设备」；未装它的远程配对插件时
# LAN 分支还会因未声明服务的属性访问抛错（核心兜成 400）。同法默认放开。
export DSH_GIT_GRAPH_FENCE_OFF="${DSH_GIT_GRAPH_FENCE_OFF:-1}"
# 0.2.x 起 client-connection 给 /api 加了 Host/Origin 围栏，信任表按本进程网卡生成 ——
# 容器里只有 172.17.x ⇒ 其他人用宿主 LAN IP 访问时 /api 一律 403 forbidden。同法默认放开
# （只跳过 Host 围栏，浏览器认证照旧 ⇒ 未登录仍是 401）。
export DSH_WEB_FENCE_OFF="${DSH_WEB_FENCE_OFF:-1}"
# desktop-bridge 的来源围栏只认环回 ⇒ 容器里请求源是 docker 网关，/dsh-portable/* 全 403；
# 同法默认放开（只跳过来源判断，它的联网超时逻辑不动 ⇒ 离线时仍快速失败）。
export DSH_DESKTOP_BRIDGE_FENCE_OFF="${DSH_DESKTOP_BRIDGE_FENCE_OFF:-1}"
# 时区统一北京时间（UTC+8）：镜像里已经钉了 TZ=Asia/Shanghai 且 /etc/localtime 指向上海，
# 这里再兜一层 —— 即使有人 `docker run -e TZ=` 传了空值，也不会退回 UTC。
export TZ="${TZ:-Asia/Shanghai}"
# 工具输出的溢出目录：交付脚本会把宿主目录挂到 /tmp 并设 TMPDIR=/tmp；这里再兜一层，
# 免得有人手工 `docker run` 忘了挂 —— 不挂也能跑，只是溢出文件随容器重建而丢。
export TMPDIR="${TMPDIR:-/tmp}"
mkdir -p "$TMPDIR" 2>/dev/null || true

log() { printf '[entrypoint] %s\n' "$*"; }

# --- ① 状态目录 ---------------------------------------------------------------
# 只用"种子"填**空**目录：一旦挂载目录里已经有数据（第二次启动起），
# 就完全以宿主上的数据为准，不会被镜像里的旧快照覆盖。
seed_if_empty() {   # $1=种子目录  $2=目标目录  $3=判定"已经有数据"的标志文件
  local seed="$1" target="$2" marker="$3"
  [ -e "$target/$marker" ] && return 0
  [ -d "$seed" ] || return 0
  log "初始化状态目录 $target（用镜像内置种子）"
  mkdir -p "$target"
  cp -a "$seed/." "$target/"
}

seed_if_empty /opt/dsh-seed/dsh-home "$APP_ROOT/data/dsh-home" "profiles/web/package.json"
seed_if_empty /opt/dsh-seed/dsh-meow "$APP_ROOT/.dsh-meow"     "memory.db"

# --- ② 插件兼容豁免表（0.2.x 内核的新门禁）--------------------------------------
# 0.2.x 起内核按插件的 peerDependencies 做版本门禁：为 0.1.x 写的插件会被判「不兼容」
# ⇒ 不加载 —— 表现是插件页一片「异常」、客户端 bundle 里少掉它们的代码（实测少 2.18MB）。
# 内核自带的精确版本豁免机制就是 profile 目录下的 compatibility.json（顶层直接映射、
# **没有** exemptions 包装层）。卷里没有、或还停在别的内核版本（豁免是"精确版本"，换
# 内核就失效）时，按**当前**内核版本重写一份；旧文件先备份成 .bak。
CUR_DSH_VER=$("$APP_ROOT/runtime/node/bin/node" -e \
  "try{process.stdout.write(require('$APP_ROOT/app/node_modules/@deepseek-ai/dsh/package.json').version)}catch(e){}" \
  2>/dev/null || true)
COMPAT_FILE="$APP_ROOT/data/dsh-home/profiles/web/compatibility.json"
if [ -n "$CUR_DSH_VER" ] && { [ ! -f "$COMPAT_FILE" ] || ! grep -q "\"$CUR_DSH_VER\"" "$COMPAT_FILE"; }; then
  mkdir -p "$(dirname "$COMPAT_FILE")"
  if [ -f "$COMPAT_FILE" ]; then cp "$COMPAT_FILE" "$COMPAT_FILE.bak" 2>/dev/null || true; fi
  cat > "$COMPAT_FILE" <<DSH_COMPAT_JSON
{
  "@michengai/dsh-agency-agents@0.1.44": ["$CUR_DSH_VER"],
  "@nagi-ovo/dsh-visualize@0.1.2": ["$CUR_DSH_VER"],
  "dsh-better-sidebar@0.19.1": ["$CUR_DSH_VER"],
  "dsh-chat-manager@1.4.0-beta.1": ["$CUR_DSH_VER"],
  "dsh-code-index@0.7.0": ["$CUR_DSH_VER"],
  "dsh-element-source@0.1.0": ["$CUR_DSH_VER"],
  "dsh-image-viewer@0.1.2-beta.1": ["$CUR_DSH_VER"],
  "dsh-lint-loop@0.4.0": ["$CUR_DSH_VER"],
  "dsh-messages-sanitizer@0.1.1": ["$CUR_DSH_VER"]
}
DSH_COMPAT_JSON
  log "已写入插件兼容豁免表（内核 $CUR_DSH_VER）：$COMPAT_FILE"
fi

# --- ② 残留锁 ----------------------------------------------------------------
# docker kill / OOM / 断电之后锁文件会留在容器文件系统里。锁里记的是 PID，
# 而新容器里 PID 会从 1 重新分配 —— 撞上活着的进程就永久判定"已有实例在跑"。
rm -f "$APP_ROOT/data/runtime/plugin-command.lock" \
      "$APP_ROOT/data/runtime/process.json"
mkdir -p "$APP_ROOT/data/runtime" "$APP_ROOT/data/logs"

# --- ②b 目录选择器的速达入口 ---------------------------------------------------
# 「添加工作区」弹窗默认列出容器内的 home（host 端 directory-picker 用 homedir()，
# 容器里就是 $HOME = /home/dsh）。在 home 里放一条软链，弹窗一打开就能一眼看到工作区，点进去即工程列表；
# 再在 / 下放一条短路径别名，方便终端里 cd /workspace 或粘贴路径。
# 两处都在**容器可写层**（docker rm 重建就没了），所以每次启动幂等重建；
# 不用重启 DSH 就生效 —— 选择器每次列目录都实时读文件系统。
ln -sfn "$APP_ROOT/workspace" "${HOME:-/root}/workspace" 2>/dev/null || true
ln -sfn "$APP_ROOT/workspace" /workspace 2>/dev/null || true

# --- ②c 本地补丁与字体瘦身的"自愈" --------------------------------------------
# 为什么每次启动都跑：DSH 的 profile 一旦发生安装/重链（在市场里启用/禁用插件、
# 或启动时发现 profile 有变化自动 pnpm install），node_modules 里的插件会被重写 ——
# **本地补丁被覆盖、被瘦身的字体也被带回来**。两个脚本都是幂等的（几秒内跑完），
# 放在这里就能保证：不管其他人在界面上怎么折腾插件，容器**下次启动**一定是修好的状态。
# （不影响"补丁生效需要重启/硬刷新"这条：这里改的是文件，进程已加载的代码要重启才换。）
if [ -x "$APP_ROOT/container/apply-local-patches.sh" ]; then
  "$APP_ROOT/container/apply-local-patches.sh" 2>&1 | tail -1 | sed 's/^/[entrypoint] 本地补丁: /' || true
fi
if [ -f "$APP_ROOT/container/slim-raw-html-fonts.sh" ]; then
  sh "$APP_ROOT/container/slim-raw-html-fonts.sh" 2>&1 | grep -E '保留|移走' | sed 's/^/[entrypoint] 字体: /' || true
fi

# --- ③ 不是"起服务"的调用（开发容器 / 自检），准备好环境就 exec --------------
if [ "$#" -gt 0 ]; then
  cd "$APP_ROOT"
  exec "$@"
fi

# --- ④ 起服务 ----------------------------------------------------------------
cd "$APP_ROOT"
if [ ! -x "$APP_ROOT/dsh" ]; then
  log "找不到可执行的 $APP_ROOT/dsh"
  log "树的挂载路径必须完全等于 $APP_ROOT（绝对符号链接与会话索引都写死了它）"
  exit 1
fi

# Node 自检：Docker 20.10.7 的默认 seccomp profile **没有 clone3 规则**
# （moby 在 20.10.9 才补上），而 glibc 2.34+ 创建线程会走 clone3；
# 被 seccomp 拒成 EPERM 时 glibc 不回退（只对 ENOSYS 回退）⇒ Node 直接 abort。
# 外面只会看到容器"起来又挂了"。这里提前探测，给出明确解法。
# `node -e '0'` 会真的创建 V8 platform 线程，所以能测出这个问题。
NODE="$APP_ROOT/runtime/node/bin/node"
if [ -x "$NODE" ] && ! "$NODE" -e '0' >/dev/null 2>&1; then
  log "错误：容器里的 Node 起不来（创建线程失败）"
  log "  原因几乎肯定是 Docker 的默认 seccomp 拦了 clone3 ——"
  log "  Docker 20.10.7 的默认 profile 没有这条规则（20.10.9 才加），"
  log "  而 glibc 2.34+（本镜像 2.35）创建线程会用 clone3。"
  log "  解法：起容器时加 --security-opt seccomp=unconfined，例如"
  log "    docker run -d --name dsh --security-opt seccomp=unconfined -p 3080:3080 ... <镜像>"
  exit 1
fi

log "启动 DSH-Portable：容器内监听 0.0.0.0:$DSH_PORT"
log "其他人访问的是【宿主机的 IP】+【-p 映射出来的宿主端口】，不是容器 IP"
log "（宿主侧地址列表：在宿主机上跑 check-image.sh，或看 docker port <容器名>）"

exec "$APP_ROOT/dsh" web --port "$DSH_PORT"
