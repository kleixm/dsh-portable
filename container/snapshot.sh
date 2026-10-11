#!/bin/sh
# =============================================================================
#  状态快照 —— 打包 STATE_ROOT 成一个可回退的 tar.gz
#
#  ── 为什么需要它 ───────────────────────────────────────────────────────────
#  升级/重建容器时，`dsh-home` 里的会话日志**可能被新内核迁移成新版格式**
#  （0.1.7-alpha.1 起为 V4），而**旧版本读不了已迁移的数据** ⇒ 这类升级不可逆，
#  只能靠升级前的快照回退。所以：**重建之前先快照**。
#
#  ── 关于属主 ───────────────────────────────────────────────────────────────
#  容器以 root 写挂载卷 ⇒ 状态目录里的文件在宿主上看是 root:600，普通用户**读不了**。
#  所以本脚本会先试本地打包，读不了就自动改用一次性容器（同样用 ubuntu:22.04）以 root
#  打包、**经 stdout 落盘** —— 这样输出文件的属主仍是当前用户，且不需要 sudo。
#
#  用法：  ./container/snapshot.sh [--out=DIR] [--keep=N] [--with-workspace] [--with-plugins]
#  默认：  输出到 <STATE_ROOT>/../dsh-snapshots/，保留最近 3 份
#  默认排除（体积小得多、且都能重建）：
#          dsh-home/profiles/web/node_modules、dsh-root/.cache|.npm|.local（加 --with-plugins 可含依赖）
#  参数来源：环境变量优先，其次脚本旁边的 .dsh-deploy.env（NAME/HOST_PORT/STATE_ROOT/WORKSPACE_DIR）
#
#  产物：  dsh-snapshot-<YYYYmmdd-HHMMSS>.tar.gz
#          （内含 dsh-home/ dsh-meow/ dsh-root/ dsh-tmp/ + VERSION.json + deploy.env）+ 同名 .sha256
# =============================================================================
set -eu

APP_ROOT="${APP_ROOT:-/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable}"
DOCKER="${DOCKER:-docker}"
BASE_IMAGE="${SNAP_BASE_IMAGE:-ubuntu:22.04}"

WITH_WS=0
WITH_PLUGINS=0
OUT_DIR=""
KEEP="${SNAP_KEEP:-3}"
for a in "$@"; do
  case "$a" in
    --with-workspace) WITH_WS=1 ;;
    --with-plugins)   WITH_PLUGINS=1 ;;
    --out=*)  OUT_DIR="${a#--out=}" ;;
    --keep=*) KEEP="${a#--keep=}" ;;
    -h|--help) sed -n '2,26p' "$0"; exit 0 ;;
    *) echo "未知参数：$a（可用 --out=DIR --keep=N --with-workspace --with-plugins）"; exit 2 ;;
  esac
done

ENV_FILE="${DEPLOY_ENV_FILE:-$(dirname -- "$0")/.dsh-deploy.env}"
[ -f "$ENV_FILE" ] && . "$ENV_FILE" || true
STATE_ROOT="${STATE_ROOT:-/data/lxs/dsh-state}"
WORKSPACE_DIR="${WORKSPACE_DIR:-/data/lxs/workspace}"

[ -d "$STATE_ROOT" ] || { echo "✗ 状态目录不存在：$STATE_ROOT（用 STATE_ROOT=… 指定）"; exit 1; }
for d in dsh-home dsh-meow; do
  [ -d "$STATE_ROOT/$d" ] || { echo "✗ 缺关键子目录：$STATE_ROOT/$d —— 这里像是没部署过，用 STATE_ROOT=… 指定正确路径"; exit 1; }
done

OUT_DIR="${OUT_DIR:-$(dirname -- "$STATE_ROOT")/dsh-snapshots}"
mkdir -p "$OUT_DIR"
OUT="$OUT_DIR/dsh-snapshot-$(date +%Y%m%d-%H%M%S).tar.gz"

# 把当前版本与部署参数一并存进快照：回退时才知道这是哪个版本的状态
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
if [ -f "$APP_ROOT/VERSION.json" ]; then cp -a "$APP_ROOT/VERSION.json" "$TMP/VERSION.json"; else echo '{}' > "$TMP/VERSION.json"; fi
{ echo "NAME=${NAME:-}"; echo "HOST_PORT=${HOST_PORT:-}"; echo "STATE_ROOT=$STATE_ROOT"; echo "WORKSPACE_DIR=$WORKSPACE_DIR"; } > "$TMP/deploy.env"

INCLUDE="dsh-home dsh-meow"
[ -d "$STATE_ROOT/dsh-root" ] && INCLUDE="$INCLUDE dsh-root"
[ -d "$STATE_ROOT/dsh-tmp" ]  && INCLUDE="$INCLUDE dsh-tmp"

# 可重建的缓存与依赖：默认排除（要连依赖一起存就加 --with-plugins）
if [ "$WITH_PLUGINS" = 1 ]; then
  EXCLUDES="--exclude=dsh-root/.cache --exclude=dsh-root/.npm --exclude=dsh-root/.local --exclude=dsh-tmp/node-compile-cache --exclude=*.tar.gz"
else
  EXCLUDES="--exclude=*/profiles/node_modules --exclude=*/profiles/web/node_modules --exclude=dsh-root/.cache --exclude=dsh-root/.npm --exclude=dsh-root/.local --exclude=dsh-tmp/node-compile-cache --exclude=*.tar.gz"
fi

WS_PART=""
if [ "$WITH_WS" = 1 ] && [ -d "$WORKSPACE_DIR" ]; then
  WS_PART="-C $(dirname -- "$WORKSPACE_DIR") $(basename -- "$WORKSPACE_DIR")"
fi

echo "[snapshot] 打包：$INCLUDE$([ "$WITH_WS" = 1 ] && echo ' + 工作区')$([ "$WITH_PLUGINS" = 1 ] && echo '（含插件依赖）')"
echo "[snapshot] 目标：$OUT"

# 判定能否本地读：容器写过 root:600 的文件时读不了，得借容器 root
pack_via_container() {
  command -v "${DOCKER%% *}" >/dev/null 2>&1 || { echo "✗ 状态目录里有 root 属主文件（宿主读不了），而这里没有 docker 可用 —— 请用 sudo 跑，或给容器加 --user 1000:1000"; exit 1; }
  echo "[snapshot] 借一次性容器以 root 打包（经 stdout 落盘，输出文件属主仍是当前用户）"
  # shellcheck disable=SC2086
  $DOCKER run --rm -v "$STATE_ROOT":/state:ro -v "$TMP":/meta:ro "$BASE_IMAGE" \
    tar -czf - $EXCLUDES -C /state $INCLUDE -C /meta VERSION.json deploy.env > "$OUT"
}

# 容器以 root 写挂载卷 ⇒ 这里常有宿主读不了的文件（root:600）：只要有一个就走容器路径
if [ -n "$(find "$STATE_ROOT" -type f ! -readable 2>/dev/null | head -1)" ]; then
  pack_via_container
else
  # shellcheck disable=SC2086
  if tar -czf "$OUT" $EXCLUDES -C "$STATE_ROOT" $INCLUDE -C "$TMP" VERSION.json deploy.env $WS_PART 2>/dev/null; then
    echo "[snapshot] 打包方式：本地"
  else
    rm -f "$OUT"; pack_via_container
  fi
fi

( cd "$OUT_DIR" && sha256sum "$(basename -- "$OUT")" > "$(basename -- "$OUT").sha256" )
echo "[snapshot] ✓ 完成：$OUT（$(du -h "$OUT" | cut -f1)）"
echo "[snapshot]   回退：./container/restore-snapshot.sh $OUT"

if [ "$KEEP" -gt 0 ]; then
  ls -1t "$OUT_DIR"/dsh-snapshot-*.tar.gz 2>/dev/null | tail -n +$((KEEP + 1)) | while read -r old; do
    rm -f "$old" "$old.sha256"
    echo "[snapshot]   已清理旧快照：$(basename "$old")"
  done
fi

echo "[snapshot] 内容抽查："
tar -tzf "$OUT" | head -5 | sed 's/^/           /'
