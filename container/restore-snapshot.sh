#!/bin/sh
# =============================================================================
#  从快照还原状态目录 —— 「升级失败 / 新内核读不了旧数据」的退路
#
#  用法：  ./container/restore-snapshot.sh <dsh-snapshot-*.tar.gz> [--yes] [--keep-current] [--dry-run]
#    --yes          跳过"版本不同"的确认（脚本化场景用）
#    --keep-current 不把当前状态改名保留，直接在原目录上覆盖（默认会改名保留）
#    --dry-run      演练：只打印将要做的每一步，不动容器、不动数据
#
#  行为：
#    ① 校验同名 .sha256（有就校验）
#    ② 比对快照里的 VERSION.json 与当前版本；不同则提示风险并要 --yes
#       （0.1.7-alpha.1 起会话日志为 V4，**旧版本读不了已迁移的数据** ⇒ 降级必须靠快照）
#    ③ 停容器 → 把当前四个状态目录改名成 *.before-restore-<stamp> → 解压快照 → 提示起容器
#
#  注意：还原只回滚状态目录（会话/插件/配置/记忆），不碰镜像与树。
# =============================================================================
set -eu

APP_ROOT="${APP_ROOT:-/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable}"
NODE="$APP_ROOT/runtime/node/bin/node"
DOCKER="${DOCKER:-docker}"

SNAP="${1:-}"; shift || true
[ -n "$SNAP" ] && [ -f "$SNAP" ] || { echo "用法：$0 <dsh-snapshot-*.tar.gz> [--yes] [--keep-current] [--dry-run]"; exit 2; }

YES=0; KEEP_CURRENT=1; DRY=0
for a in "$@"; do case "$a" in
  --yes) YES=1 ;;
  --keep-current) KEEP_CURRENT=0 ;;
  --dry-run) DRY=1 ;;
  *) echo "未知参数：$a"; exit 2 ;;
esac; done

ENV_FILE="${DEPLOY_ENV_FILE:-$(dirname -- "$0")/.dsh-deploy.env}"
[ -f "$ENV_FILE" ] && . "$ENV_FILE" || true
STATE_ROOT="${STATE_ROOT:-/data/lxs/dsh-state}"
NAME="${NAME:-dsh}"

echo "[restore] 快照：$SNAP$([ "$DRY" = 1 ] && echo '（DRY-RUN 演练）')"
if [ -f "$SNAP.sha256" ]; then
  ( cd "$(dirname -- "$SNAP")" && sha256sum -c "$(basename -- "$SNAP").sha256" ) || { echo "✗ sha256 校验失败，拒绝还原"; exit 1; }
else
  echo "[restore] 没有同名 .sha256，跳过校验"
fi

snap_ver=$(tar -xzOf "$SNAP" VERSION.json 2>/dev/null | "$NODE" -e 'let s="";process.stdin.on("data",d=>s+=d);process.stdin.on("end",()=>{let v="?";try{v=String(JSON.parse(s).dshVersion||"?")}catch{}process.stdout.write(v)});' 2>/dev/null || echo "?")
cur_ver=$("$NODE" -e 'try{process.stdout.write(String(require("'"$APP_ROOT"'/VERSION.json").dshVersion||"?"))}catch{process.stdout.write("?")}' 2>/dev/null || echo "?")
echo "[restore] 快照里的 DSH 版本：$snap_ver    当前树/镜像的版本：$cur_ver"

if [ "$snap_ver" != "$cur_ver" ] && [ "$YES" != 1 ]; then
  cat <<'TXT'

  ⚠️  两者版本不同 —— 先确认这不是「降级」场景：
     * 0.1.7-alpha.1 起会话日志为 V4；**旧版本读不了已迁移的数据**。
     * 若当前跑的是新版本、要退回旧版本，必须用**升级前**的快照，否则数据仍不可读。
     * 若只是快照来自另一次同名构建，通常没问题。
  确认无误请重跑并加 --yes。

TXT
  exit 3
fi

before="$STATE_ROOT.before-restore-$(date +%Y%m%d-%H%M%S)"
if $DOCKER ps --format '{{.Names}}' 2>/dev/null | grep -qx "$NAME"; then
  if [ "$DRY" = 1 ]; then echo "[restore] （演练）会停止容器：$NAME"; else
    echo "[restore] 停容器 $NAME"; $DOCKER stop "$NAME" >/dev/null
  fi
else
  echo "[restore] 容器 $NAME 当前没在跑（跳过停止）"
fi

if [ "$KEEP_CURRENT" = 1 ]; then
  if [ "$DRY" = 1 ]; then
    echo "[restore] （演练）会把当前状态改名到：$before"
  else
    echo "[restore] 当前状态改名为：$before（确认无误后可自行删除）"
    mkdir -p "$before"
    for d in dsh-home dsh-meow dsh-root dsh-tmp; do
      [ -e "$STATE_ROOT/$d" ] && mv "$STATE_ROOT/$d" "$before/$d"
    done
  fi
else
  echo "[restore] （--keep-current）直接覆盖现有目录"
fi

if [ "$DRY" = 1 ]; then
  echo "[restore] （演练）会解压快照到：$STATE_ROOT"
  echo "[restore] 快照成员（前 5 项）："
  tar -tzf "$SNAP" | head -5 | sed 's/^/           /'
  echo "[restore] ✓ 演练结束，未改动任何数据。"
  exit 0
fi

echo "[restore] 解压快照 → $STATE_ROOT"
mkdir -p "$STATE_ROOT"
tar -xzf "$SNAP" -C "$STATE_ROOT" --exclude=VERSION.json --exclude=deploy.env

echo "[restore] ✓ 完成。起容器："
echo "          $DOCKER start $NAME        # 或用交付目录里的 <stamp>.check.sh --deploy 重建"
[ "$KEEP_CURRENT" = 1 ] && echo "          撤销本次还原：rm -rf $STATE_ROOT/{dsh-home,dsh-meow,dsh-root,dsh-tmp} && mv $before/* $STATE_ROOT/"
