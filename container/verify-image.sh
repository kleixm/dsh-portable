#!/usr/bin/env bash
# =============================================================================
#  从交付文件 load 镜像，并在本机用**临时端口 + 临时状态目录**起一次冒烟验证。
#  不碰真实数据、不占用 3080（除非你改 PORT）。
#
#  用法：./container/verify-image.sh <镜像.tar.gz|镜像.tar> [tag]
#  可调：PORT（默认 13080）、DOCKER
# =============================================================================
set -euo pipefail

IMG="${1:-}"
TAG="${2:-dsh-portable:verify}"
PORT="${PORT:-13080}"
NAME="dsh-verify-$$"
DOCKER="${DOCKER:-docker}"
APP_ROOT="${APP_ROOT:-/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable}"

if [ -z "$IMG" ]; then echo "用法: verify-image.sh <镜像.tar.gz|镜像.tar> [tag]"; exit 2; fi
[ -f "$IMG" ] || { echo "找不到文件: $IMG"; exit 2; }

STATE=$(mktemp -d)
cleanup() {
  $DOCKER rm -f "$NAME" >/dev/null 2>&1 || true
  # 容器以 root 运行，写进这个临时目录的文件宿主用户删不掉 →
  # 再用同一个镜像起一个一次性容器来删（不需要宿主 sudo）。
  if [ -d "$STATE" ]; then
    $DOCKER run --rm -v "$(dirname "$STATE"):/cleanup" "$TAG" \
      sh -c "rm -rf /cleanup/$(basename "$STATE")" >/dev/null 2>&1 || true
    rm -rf "$STATE" 2>/dev/null || true
  fi
}
trap cleanup EXIT

# 只用 bash 的 /dev/tcp 探状态码：这台机器上没有 curl，别把依赖带进来
http_status() {   # $1=端口 → 打印状态码（拿不到就非 0 退出）
  exec 3<>"/dev/tcp/127.0.0.1/$1" 2>/dev/null || return 1
  printf 'GET / HTTP/1.0\r\nHost: 127.0.0.1\r\n\r\n' >&3
  local line=''
  IFS= read -r line <&3 || true
  exec 3<&- 3>&- 2>/dev/null || true
  # shellcheck disable=SC2086
  set -- $line
  printf '%s' "${2:-}"
}

echo "==> load 镜像：$IMG"
case "$IMG" in
  *.gz|*.tgz) gzip -dc "$IMG" | $DOCKER load ;;
  *)          $DOCKER load -i "$IMG" ;;
esac

echo "==> 用临时端口 $PORT 起容器（状态目录是临时目录，镜像内置种子会自动初始化）"
mkdir -p "$STATE/dsh-home" "$STATE/dsh-meow"
# --security-opt seccomp=unconfined 必需：Docker 20.10.7 的默认 seccomp profile
# 没有 clone3 规则（20.10.9 才加），glibc 2.34+ 创建线程走 clone3 被拒成 EPERM
# 时不会回退 ⇒ Node 直接 abort。
# -p 绑 0.0.0.0（不是 127.0.0.1）：验收时要能用**局域网地址**再验一遍，
# 只在 loopback 上测会漏掉 Host/Origin 这类 LAN 才暴露的问题。
# ⚠️ 注释不要写在续行反斜杠的那一行后面 —— `\` + 换行会把下一行的 `# …` 变成**续行内的注释**，
#    从而把后面的参数（含镜像名）整段吃掉，报 `docker: invalid reference format.`（本脚本踩过）。
$DOCKER run -d --name "$NAME" --init --security-opt seccomp=unconfined \
  -p "$PORT:3080" \
  -v "$STATE/dsh-home:$APP_ROOT/data/dsh-home" \
  -v "$STATE/dsh-meow:$APP_ROOT/.dsh-meow" \
  "$TAG" >/dev/null

echo "==> 等 HTTP 200（最多 120 秒）"
OK=0
CODE=""
for _ in $(seq 1 60); do
  if CODE=$(http_status "$PORT") && [ "$CODE" = "200" ]; then OK=1; break; fi
  sleep 2
done
if [ "$OK" != 1 ]; then
  echo "    FAIL：120 秒内没拿到 200（最后一次: ${CODE:-无响应}）"
  echo "    ---- 容器日志尾部 ----"
  $DOCKER logs --tail 40 "$NAME" 2>&1 | sed 's/^/    /' || true
  exit 1
fi
echo "    OK：HTTP 200"

# 容器内跑一次包内自检。此时服务自己占着 3080，自检第 5 段会正确地
# 报告"已有实例在运行，跳过冒烟"，那不是故障。
echo "==> 容器内自检 offline-check.sh"
$DOCKER exec "$NAME" "$APP_ROOT/offline-check.sh" 3080 || true


# 客户端 bundle 可解析性验收：本项目最容易"一改就整段白屏"的地方（曾有一次补丁把真实换行
# 插进 JS 字符串 ⇒ 68 个插件 import 失败）。服务端把多个 client.js 拼成一个响应，
# 所以这里直接抓"真实拼接 bundle"再编译一遍，不过就绝不放行。
BUNDLE_CHECK='(async()=>{const fs=require("fs"),vm=require("vm");const p=process.env.PORT||"3080",b="http://127.0.0.1:"+p;
const html=await (await fetch(b+"/")).text();
const m=[...html.matchAll(/href="([^"]*plugins[^"]*)"/g)].map(x=>x[1].replace(/&amp;/g,"&"));
if(m.length===0){console.log("  找不到 bundle URL");process.exit(3)}
let bad=0;
for(let i=0;i<m.length;i++){const u=new URL(m[i],b+"/").href;const t=await (await fetch(u)).text();
 try{new vm.Script(t);console.log("  bundle 组"+i+" 可解析")}catch(e){bad++;console.log("  bundle 组"+i+" 解析失败: "+e.message)}}
process.exit(bad?1:0)})()'
if $DOCKER exec -e PORT=3080 "$NAME" "$APP_ROOT/runtime/node/bin/node" -e "$BUNDLE_CHECK"; then
  echo "    OK：客户端 bundle 全部可解析"
else
  echo "    FAIL：有客户端 bundle 解析失败（前端会整段白屏，绝不能发）"
  exit 1
fi

echo "==> 端口映射："
$DOCKER port "$NAME" 2>/dev/null | sed 's/^/    /' || true
echo "==> 验证通过（容器即将被删除，临时状态目录也会清掉）"
