#!/usr/bin/env bash
# =============================================================================
#  打「目录包」（方式 B 回退交付物）：一致性快照 → tar.gz → .sha256 → 解压到全新路径自检
#
#  用法：./container/pack-tree.sh [--no-verify] [--keep-stage]
#  可调：STAMP、OUT_DIR、OUT、STAGE_DIR
#
#  ⚠️ 与 build-image.sh 同样的道理：**不直接拿在用的树喂给 tar**。
#     服务运行时会持续写会话日志（zstd 多帧）和记忆库（sqlite + WAL），
#     直接打包可能拿到写了一半的文件 ⇒ 先 rsync 出一份一致性快照，再打包。
#     快照之后不要再改树 —— 改了也进不了这个包。
#
#  排除项（都不该进交付物）：
#     *.tar.gz / *.tar.gz.sha256   包中包（会把交付物自己套进去）
#     *.bak                        临时备份
#     data/runtime/plugin-command.lock   运行中实例持有的锁（含 PID，换机后无意义甚至挡住启动）
#     data/runtime/process.json          同上，进程态
#     **/session.lock                    会话目录锁
# =============================================================================
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
# 包的落点：默认树同级的交付目录；归档内的顶层前缀固定为
# DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable（解压即落到规范路径）
OUT_DIR="${OUT_DIR:-$(dirname -- "$ROOT")}"
PREFIX="DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable"
# STAMP 用**本地时间**（北京时间 UTC+8）、**只到日期**（用户要求：包名不带小时分钟）
STAMP="${STAMP:-$(date +%Y%m%d)}"
OUT="${OUT:-$OUT_DIR/DSH-Portable-full-$STAMP.tar.gz}"
STAGE="${STAGE_DIR:-$OUT_DIR/.dsh-tree-stage-$$}"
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

command -v rsync >/dev/null 2>&1 || { echo "需要 rsync（apt-get install -y rsync / yum install -y rsync）"; exit 1; }
[ -x "$ROOT/dsh" ] || { echo "没有找到 $ROOT/dsh，请在便携树内运行本脚本"; exit 1; }

echo "== 打包目录树 =="
echo "  源  : $ROOT"
echo "  目标: $OUT"
echo "  时间戳 STAMP=$STAMP（本地时间/北京时间；$(date '+%Y-%m-%d %H:%M %Z %z')）"

echo "== 0/4：版本一致性（打包硬门槛）=="
# 必须显式传 APP_ROOT：两个脚本的默认值是**规范路径**（宿主那棵树），
# 而本脚本可以在任意路径（如升级树 /data/lxs/dsh-020/DSH-Portable）上跑 ——
# 不传就会去读/写另一棵树，报「取补丁条数失败」而打包失败（2026-10-12 实撞）。
APP_ROOT="$ROOT" "$ROOT/container/gen-version-json.sh" >/dev/null || { echo "  ✗ 生成 VERSION.json 失败"; exit 1; }
APP_ROOT="$ROOT" "$ROOT/container/check-version-consistency.sh" || { echo "  ✗ 版本一致性未通过 —— 改文档/重跑 gen-version-json.sh 后再打包"; exit 1; }

echo "== 1/4 一致性快照 =="
mkdir -p "$STAGE/$PREFIX"
rsync -a --delete \
  --exclude '*.tar.gz' \
  --exclude '*.tar.gz.sha256' \
  --exclude '*.bak' \
  --exclude 'data/runtime/plugin-command.lock' \
  --exclude 'data/runtime/process.json' \
  --exclude '**/session.lock' \
  "$ROOT/" "$STAGE/$PREFIX/"
echo "  快照大小: $(du -sh "$STAGE/$PREFIX" | cut -f1)"

echo "== 2/4 生成 tar.gz（顶层前缀 $PREFIX） =="
( cd "$STAGE" && tar -czf "$OUT" "$PREFIX" )
( cd "$(dirname -- "$OUT")" && sha256sum "$(basename -- "$OUT")" > "$(basename -- "$OUT").sha256" )
echo "  $(du -h "$OUT" | cut -f1)  $OUT"
echo '  sha256 已写入同名 .sha256（用 sha256sum -c 校验；文档里不写死这个值）'

echo "== 3/4 归档自检 =="
if tar -tzf "$OUT" >/dev/null 2>&1; then
  N=$(tar -tzf "$OUT" | wc -l)
  echo "  归档可读，成员数 $N"
else
  echo "  ✗ 归档不可读"; exit 1
fi
# 明确确认三样关键东西在包里，且不该在的东西不在
for must in "$PREFIX/dsh" "$PREFIX/runtime/node/bin/node" "$PREFIX/data/dsh-home/profiles/web/package.json"; do
  tar -tzf "$OUT" "$must" >/dev/null 2>&1 && echo "  ✔ 含 $must" || { echo "  ✗ 缺 $must"; exit 1; }
done
for never in "plugin-command.lock" "process.json" "session.lock"; do
  if tar -tzf "$OUT" | grep -q "$never"; then echo "  ✗ 不该包含 $never"; exit 1; else echo "  ✔ 不含 $never"; fi
done

echo "== 4/4 解压到全新路径 + 跑自检 =="
if [ "$VERIFY" = 1 ]; then
  VD=$(mktemp -d "${TMPDIR:-/tmp}/dsh-pack-verify-XXXXXX")
  tar -xzf "$OUT" -C "$VD"
  T="$VD/$PREFIX"
  echo "  解压到 $T"
  # 用空闲端口做冒烟，避免撞上正在运行的实例
  P=3180; while (echo >/dev/tcp/127.0.0.1/$P) >/dev/null 2>&1; do P=$((P+1)); done
  ( cd "$T" && ./offline-check.sh "$P" ) || true
  # 真正起一次，HTTP 200 就算过（路径不同 ⇒ 会话键/符号链接会有预期 WARN，不影响"能否跑起来"）
  ( cd "$T" && setsid nohup ./dsh web --port "$P" >"$VD/start.log" 2>&1 & echo $! >"$VD/pid" )
  # 宿主上没有 curl（本机实测缺），所以 HTTP 探测用包内 Node
  PROBE="$ROOT/runtime/node/bin/node"
  OK=no
  for i in $(seq 1 30); do
    code=$("$PROBE" -e "fetch('http://127.0.0.1:$P/').then(r=>{process.stdout.write(String(r.status));process.exit(0)}).catch(()=>{process.stdout.write('ERR');process.exit(0)})" 2>/dev/null || echo ERR)
    [ "$code" = "200" ] && { OK=yes; break; }
    sleep 2
  done
  echo "  冒烟: HTTP ${code:-?}（第 ${i} 次探测）"
  [ "$OK" = yes ] && echo "  ✔ 目录包可启动" || { echo "  ✗ 目录包起不来，日志尾部："; tail -20 "$VD/start.log" 2>/dev/null; }

  # 客户端 bundle 可解析性验收（同上：抓真实拼接 bundle 编译一遍）
BUNDLE_CHECK='(async()=>{const fs=require("fs"),vm=require("vm");const p=process.env.PORT||"3080",b="http://127.0.0.1:"+p;
const html=await (await fetch(b+"/")).text();
const m=[...html.matchAll(/href="([^"]*plugins[^"]*)"/g)].map(x=>x[1].replace(/&amp;/g,"&"));
if(m.length===0){console.log("  找不到 bundle URL");process.exit(3)}
let bad=0;
for(let i=0;i<m.length;i++){const u=new URL(m[i],b+"/").href;const t=await (await fetch(u)).text();
 try{new vm.Script(t);console.log("  bundle 组"+i+" 可解析")}catch(e){bad++;console.log("  bundle 组"+i+" 解析失败: "+e.message)}}
process.exit(bad?1:0)})()'
  if PORT="$P" "$PROBE" -e "$BUNDLE_CHECK"; then
    echo "  ✔ 客户端 bundle 全部可解析"
  else
    echo "  ✗ 有客户端 bundle 解析失败（前端会整段白屏，绝不能发）"; exit 1
  fi
  kill "$(cat "$VD/pid" 2>/dev/null)" 2>/dev/null || true
  pkill -f "web --port $P" 2>/dev/null || true
  rm -rf "$VD"
else
  echo "  （--no-verify 跳过）"
fi

echo
echo "交付件："
echo "  $(basename -- "$OUT")   $(du -h "$OUT" | cut -f1)"
echo "  $(basename -- "$OUT").sha256"
