#!/usr/bin/env bash
# =============================================================================
#  开发容器：把**当前这棵树**按规范路径 bind mount 进去 + 映射端口
#
#  用法：
#    ./container/run-dev.sh              进容器开个 shell（默认 zsh）
#    ./container/run-dev.sh --web        在容器里起 DSH（先停掉宿主那份！）
#    ./container/run-dev.sh --check      在容器里跑 offline-check.sh
#    ./container/run-dev.sh --build ...  强制重建开发镜像
#
#  可调：TAG（默认 dsh-portable:dev）、HOST_PORT（默认 3081）、DOCKER
#
#  ⚠️ 同一个树只能有一个 DSH 实例（都抢 data/runtime/plugin-command.lock）：
#     宿主那份在跑的时候，容器里只能开 shell / 跑自检，不要起第二个服务。
# =============================================================================
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
APP_ROOT="${APP_ROOT:-/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable}"
TAG="${TAG:-dsh-portable:dev}"
HOST_PORT="${HOST_PORT:-3081}"
DOCKER="${DOCKER:-docker}"

MODE=shell
FORCE_BUILD=0
for a in "$@"; do
  case "$a" in
    --build) FORCE_BUILD=1 ;;
    --web)   MODE=web ;;
    --check) MODE=check ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "未知参数: $a（用法见 ./container/run-dev.sh --help）"; exit 2 ;;
  esac
done

# 树里的绝对符号链接、data/portable.json、storages/workspace.json 都写死了
# 规范路径，所以挂载点必须与树的实际位置一致，否则挂进去一定是坏的。
if [ "$ROOT" != "$APP_ROOT" ]; then
  echo "！树不在规范路径："
  echo "    现在: $ROOT"
  echo "    需要: $APP_ROOT"
  echo "  容器内会挂到 $APP_ROOT，而树里 469 个绝对符号链接指的就是那里，"
  echo "  路径不一致会断链、旧会话会落进「未分组」。先把树放到规范路径再跑。"
  exit 1
fi

command -v "${DOCKER%% *}" >/dev/null 2>&1 || { echo "找不到 docker"; exit 1; }

if [ "$FORCE_BUILD" = 1 ] || ! $DOCKER image inspect "$TAG" >/dev/null 2>&1; then
  echo "==> 构建开发镜像 $TAG（上下文是整棵树，首次约 1 分钟）"
  $DOCKER build -f "$ROOT/container/Dockerfile" --target dev -t "$TAG" "$ROOT"
fi

LOCK="$ROOT/data/runtime/plugin-command.lock"
if [ -s "$LOCK" ] && kill -0 "$(cat "$LOCK" 2>/dev/null)" 2>/dev/null; then
  echo "！宿主上已有 DSH 实例在跑（PID $(cat "$LOCK")，占用 3080）"
  echo "  plugin-command.lock 只能被一个实例持有 ⇒ --web 之前请先停掉宿主那份。"
  echo "  只是开 shell 或跑 --check 不受影响（自检脚本会自己跳过冒烟那段）。"
fi

case "$MODE" in
  shell) set -- zsh ;;
  web)   set -- "$APP_ROOT/dsh" web --port 3080 ;;
  check) set -- "$APP_ROOT/offline-check.sh" 3080 ;;
esac

echo "==> 进入开发容器（宿主 $HOST_PORT → 容器 3080；树以 $APP_ROOT 挂载）"
# seccomp=unconfined：Docker 20.10.7 的默认 profile 没有 clone3（20.10.9 才加），
# 而 glibc 2.34+ 创建线程会走 clone3 → 被拒成 EPERM 时 Node 直接 abort。
exec $DOCKER run -it --rm --init --security-opt seccomp=unconfined --name dsh-dev \
  -p "$HOST_PORT:3080" \
  -e DSH_SIDEBAR_FENCE_OFF=1 \
  -e DSH_TASK_BOARD_FENCE_OFF=1 \
  -e DSH_GIT_GRAPH_FENCE_OFF=1 \
  -v "$ROOT:$APP_ROOT" \
  -w "$APP_ROOT" \
  "$TAG" "$@"
