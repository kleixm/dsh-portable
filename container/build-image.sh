#!/usr/bin/env bash
# =============================================================================
#  构建发布镜像 → 导出成一个交付文件（+ .sha256 + 说明 + 服务器自检脚本）
#  默认还会：删掉本地 tag → 从交付文件重新 load 回来 → 起一次冒烟验证
#
#  用法：./container/build-image.sh [--no-verify] [--keep-stage]
#  可调：TAG、STAMP、OUT_DIR、OUT、STAGE_DIR、DOCKER
#
#  ⚠️ 快照后再构建：不直接拿在用的树喂给 docker build。
#     会话日志/记忆库（sqlite + WAL）在服务运行时一直被写，
#     直接拷可能拿到写了一半的文件 ⇒ 先在暂存目录做一致性快照，再构建。
#     （打包期间也不要改树 —— 快照之后改的东西进不了这个镜像。）
# =============================================================================
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
APP_ROOT="${APP_ROOT:-/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable}"
STAMP="${STAMP:-$(date +%Y%m%d)}"
TAG="${TAG:-dsh-portable:$STAMP}"
OUT_DIR="${OUT_DIR:-$(dirname -- "$ROOT")}"
OUT="${OUT:-$OUT_DIR/dsh-portable-image-$STAMP.tar.gz}"
STAGE="${STAGE_DIR:-$(dirname -- "$ROOT")/.dsh-image-stage-$$}"
DOCKER="${DOCKER:-docker}"
VERIFY=1
KEEP_STAGE=0
for a in "$@"; do
  case "$a" in
    --no-verify)  VERIFY=0 ;;
    --keep-stage) KEEP_STAGE=1 ;;
    *) echo "未知参数: $a"; exit 2 ;;
  esac
done

cleanup() { [ "$KEEP_STAGE" = 1 ] || rm -rf "$STAGE"; }
trap cleanup EXIT

command -v "${DOCKER%% *}" >/dev/null 2>&1 || {
  echo "找不到 docker。建议装 docker-ce 20.10（与服务器 20.10.7 对齐）："
  echo "  sudo apt-get install -y docker.io                 # 备选：apt 的 18.09.7"
  exit 1
}
$DOCKER version >/dev/null 2>&1 || { echo "docker 在但 daemon 没起来：sudo service docker start"; exit 1; }

if [ "$ROOT" != "$APP_ROOT" ]; then
  echo "！树不在规范路径：$ROOT ≠ $APP_ROOT —— 镜像里的路径必须与树里的绝对符号链接一致"
  if [ "${ALLOW_NONCANONICAL_ROOT:-0}" = "1" ]; then echo "  （ALLOW_NONCANONICAL_ROOT=1：继续构建；镜像内仍是规范路径，请确认树内绝对链接已对齐）"; else exit 1; fi
fi

echo "== 0/5：版本一致性（打包硬门槛）=="
APP_ROOT="$ROOT" "$ROOT/container/gen-version-json.sh" >/dev/null || { echo "  ✗ 生成 VERSION.json 失败"; exit 1; }
APP_ROOT="$ROOT" "$ROOT/container/check-version-consistency.sh" || { echo "  ✗ 版本一致性未通过 —— 改文档/重跑 gen-version-json.sh 后再打包"; exit 1; }

echo "==> 1/5 一致性快照 → $STAGE"
mkdir -p "$STAGE"
rsync -a --delete \
  --exclude '*.tar.gz' --exclude '*.tar' --exclude '*.sha256' --exclude '*.bak' \
  --exclude 'data/runtime/plugin-command.lock' --exclude 'data/runtime/process.json' \
  --exclude '**/session.lock' --exclude 'data/logs/*' \
  --exclude '**/.git' --exclude 'container/*.tar.gz' \
  "$ROOT/" "$STAGE/"

echo "==> 2/5 构建镜像 $TAG"
$DOCKER build -f "$STAGE/container/Dockerfile" --target release -t "$TAG" "$STAGE"

# 额外打一个「带内核版本」的标签：一眼看出镜像里是哪个 DSH（日期标签保持不变）
DSH_VER=$("$STAGE/runtime/node/bin/node" -p "require('$STAGE/app/node_modules/@deepseek-ai/dsh/package.json').version" 2>/dev/null || echo unknown)
TAG_VER="${TAG_VER:-${TAG}-dsh${DSH_VER}}"
$DOCKER tag "$TAG" "$TAG_VER"
echo "    额外标签：$TAG_VER"


echo "==> 3/5 导出交付文件 $OUT"
$DOCKER save "$TAG" | gzip -1 > "$OUT"
( cd -- "$OUT_DIR" && sha256sum "$(basename -- "$OUT")" > "$(basename -- "$OUT").sha256" )

echo "==> 4/5 附带说明与服务器自检脚本"
BASE="$OUT_DIR/$(basename -- "$OUT" .tar.gz)"
cp -f "$ROOT/README-OFFLINE.txt"        "$BASE.README.txt"
cp -f "$ROOT/container/check-image.sh"  "$BASE.check.sh"
cp -f "$ROOT/container/ops.sh"          "$BASE.ops.sh"
# 快照/还原也一起交付：升级前留退路用得上（--deploy 里另有一份内联同款逻辑）
cp -f "$ROOT/container/snapshot.sh"         "$BASE.snapshot.sh"
cp -f "$ROOT/container/restore-snapshot.sh" "$BASE.restore.sh"
chmod 0755 "$BASE.check.sh" "$BASE.ops.sh" "$BASE.snapshot.sh" "$BASE.restore.sh"
ls -lh "$OUT" "$BASE.README.txt" "$BASE.check.sh" "$BASE.ops.sh" "$BASE.snapshot.sh" "$BASE.restore.sh" | sed 's/^/    /'

if [ "$VERIFY" = 1 ]; then
  echo "==> 5/5 本机验证：删 tag → 从交付文件重新 load → 起一次冒烟"
  $DOCKER rmi "$TAG" >/dev/null 2>&1 || true
  "$ROOT/container/verify-image.sh" "$OUT" "$TAG"
else
  echo "==> 5/5 跳过验证（--no-verify）"
fi

echo "==> 完成"
echo "    镜像文件: $OUT"
echo "    校验文件: $OUT.sha256"
echo "    服务器上: 把上面三个文件（镜像、.sha256、.check.sh 与 .README.txt）拷过去，"
echo "              跑  ./$(basename -- "$BASE.check.sh")  --deploy"
