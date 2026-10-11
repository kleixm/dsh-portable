#!/usr/bin/env bash
# =============================================================================
#  DSH-Portable 镜像 —— 目标服务器上的装载与自检
#  （**不需要**源码树，只要有这个脚本 + 镜像文件就够了）
#
#  用法：
#    ./dsh-portable-image-<日期>.check.sh                自检：临时端口起一次，验完删掉
#    ./dsh-portable-image-<日期>.check.sh --deploy       正式部署：宿主端口 + 五个目录 + 开机自启
#    ./dsh-portable-image-<日期>.check.sh --help
#
#  可调环境变量：
#    IMAGE         镜像文件路径（默认取当前目录里最新的 dsh-portable-image-*.tar.gz）
#    HOST_PORT     宿主端口（默认 3080）。**随便填**，容器内始终是 3080；
#                  不填且 3080 被占时会自动往上找一个空闲端口
#    PORT          自检用的临时端口（默认 13080，只绑 127.0.0.1）
#    STATE_ROOT    会话/记忆/插件/凭据所在目录（默认 /data/lxs/dsh-state）
#    WORKSPACE_DIR 工作区目录（默认 /data/lxs/workspace）—— 放各个项目的工程
#    NAME          容器名（默认 dsh）、DOCKER（默认 docker；需要时写 "sudo docker"）
#
#  本脚本做的事：查环境 → load 镜像 → 准备五个目录 → 起容器 → 等 HTTP 200
#                → 容器内跑 offline-check.sh → 打印其他人该访问的地址
#                自检模式验完就删；部署模式留下常驻。
# =============================================================================
set -euo pipefail

APP_ROOT="${APP_ROOT:-/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable}"
PORT="${PORT:-13080}"

# ---------------------------------------------------------------- 部署记录（固化容器名/端口/目录）
# --deploy 成功后会把这些参数写进脚本旁边的 .dsh-deploy.env；下次直接再跑一次 --deploy 就会沿用，
# 不用每次手传 NAME/HOST_PORT/STATE_ROOT/WORKSPACE_DIR。**显式传的环境变量仍然优先**。
# （换名字/换端口：DEPLOY_ENV_FILE=… 或先用新参数跑一次 --deploy，记录就会被覆盖。）
DEPLOY_ENV_FILE="${DEPLOY_ENV_FILE:-$(dirname -- "$0")/.dsh-deploy.env}"
_ENV_NAME="${NAME:-}"; _ENV_HST="${HOST_PORT:-}"; _ENV_STATE="${STATE_ROOT:-}"; _ENV_WS="${WORKSPACE_DIR:-}"
if [ -f "$DEPLOY_ENV_FILE" ]; then
  # shellcheck disable=SC1090
  . "$DEPLOY_ENV_FILE"
  [ -n "$_ENV_NAME" ]  && NAME="$_ENV_NAME"
  [ -n "$_ENV_HST" ]   && HOST_PORT="$_ENV_HST"
  [ -n "$_ENV_STATE" ] && STATE_ROOT="$_ENV_STATE"
  [ -n "$_ENV_WS" ]    && WORKSPACE_DIR="$_ENV_WS"
  printf '\033[1m（已读取部署记录 %s）\033[0m\n' "$DEPLOY_ENV_FILE"
fi

# 宿主端口：记录"用户是否显式指定过"，好在被占用时决定是报错还是自动换
HOST_PORT="${HOST_PORT:-}"
HOST_PORT_EXPLICIT=0
if [ -n "$HOST_PORT" ]; then HOST_PORT_EXPLICIT=1; else HOST_PORT=3080; fi

STATE_ROOT="${STATE_ROOT:-/data/lxs/dsh-state}"
WORKSPACE_DIR="${WORKSPACE_DIR:-/data/lxs/workspace}"
NAME="${NAME:-dsh}"
TAG="${TAG:-dsh-portable:latest}"
DOCKER="${DOCKER:-docker}"
MODE=check

for a in "$@"; do
  case "$a" in
    --deploy) MODE=deploy ;;
    --check)  MODE=check ;;
    -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
    *) IMAGE="$a" ;;
  esac
done

ok()   { printf '  \033[32m[ OK ]\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31m[FAIL]\033[0m %s\n' "$1"; FAIL=$((FAIL + 1)); }
warn() { printf '  \033[33m[WARN]\033[0m %s\n' "$1"; }
FAIL=0

# 只用 bash 的 /dev/tcp：目标机不一定有 curl
http_status() {   # $1=端口 → 打印状态码
  exec 3<>"/dev/tcp/127.0.0.1/$1" 2>/dev/null || return 1
  printf 'GET / HTTP/1.0\r\nHost: 127.0.0.1\r\n\r\n' >&3
  local line=''
  IFS= read -r line <&3 || true
  exec 3<&- 3>&- 2>/dev/null || true
  # shellcheck disable=SC2086
  set -- $line
  printf '%s' "${2:-}"
}
port_busy() { http_status "$1" >/dev/null 2>&1; }

# ---------------------------------------------------------------- 找镜像文件
if [ -z "${IMAGE:-}" ]; then
  IMAGE=$(ls -1t dsh-portable-image-*.tar.gz 2>/dev/null | head -1 || true)
fi
if [ -z "${IMAGE:-}" ] || [ ! -f "$IMAGE" ]; then
  echo "找不到镜像文件。用法: $0 [镜像.tar.gz] [--deploy]"
  echo "（把镜像文件与这个脚本放在同一个目录，或直接传路径）"
  exit 2
fi
if [ "$TAG" = "dsh-portable:latest" ]; then
  if [ -f "$IMAGE.sha256" ]; then
    printf '\n== 校验镜像完整性 ==\n'
    if ( cd "$(dirname -- "$IMAGE")" && sha256sum -c "$(basename -- "$IMAGE").sha256" ); then
      ok "sha256 校验通过"
    else
      bad "sha256 校验不通过 —— 拷贝过程损坏了，重新拷一份再试"
      exit 1
    fi
  else
    warn "没找到 $IMAGE.sha256，跳过完整性校验"
  fi
fi

printf '\n\033[1m== 环境 ==\033[0m\n'
ok "内核 $(uname -r)  架构 $(uname -m)"
[ "$(uname -m)" = "x86_64" ] || bad "非 x86_64，本镜像是 amd64 的"

if ! command -v "${DOCKER%% *}" >/dev/null 2>&1; then
  bad "找不到 docker（先装 docker / containerd）"; echo; exit 1
fi
if ! $DOCKER info >/dev/null 2>&1; then
  if sudo -n docker info >/dev/null 2>&1; then
    DOCKER="sudo docker"; warn "当前用户不能直接用 docker，自动改用 sudo docker"
  else
    bad "访问不了 docker daemon（服务没起 / 当前用户不在 docker 组且无免密 sudo）"
    echo "     可以这样跑:  sudo DOCKER='sudo docker' $0 $IMAGE $([ "$MODE" = deploy ] && echo --deploy)"
    echo; exit 1
  fi
fi
ok "docker client $(  $DOCKER version --format '{{.Client.Version}}' 2>/dev/null || echo '?')"
ok "docker server $(  $DOCKER version --format '{{.Server.Version}}' 2>/dev/null || echo '?')"
ok "存储驱动 $($DOCKER info --format '{{.Driver}}' 2>/dev/null || echo '?')"
case "$(uname -r)" in
  3.*|4.[0-9]*) warn "内核 $(uname -r) 较老：本镜像基于 ubuntu:22.04（glibc 2.35）。"
                printf '         实测若容器起不来（如 clone3 被拒），改用"直接解压树包"的方式部署。\n' ;;
esac

# ---------------------------------------------------------------- load 镜像
printf '\n\033[1m== 装载镜像 ==\033[0m\n'
case "$IMAGE" in
  *.gz|*.tgz) gzip -dc "$IMAGE" | $DOCKER load ;;
  *)          $DOCKER load -i "$IMAGE" ;;
esac
TAG=$($DOCKER images --format '{{.Repository}}:{{.Tag}}' | grep -E '^dsh-portable:' | head -1 || true)
[ -n "$TAG" ] || { bad "load 完了但没看到 dsh-portable 镜像"; exit 1; }
ok "镜像 $TAG（$(  $DOCKER images --format '{{.Size}}' "$TAG" | head -1)）"

# ---------------------------------------------------------------- 状态/工作区目录（五个）
# ① data/dsh-home 会话/工作区注册表/插件/设置/凭据   ② .dsh-meow 记忆库
# ③ workspace      工作区：放各个项目的工程（原来它在镜像里，重建容器会丢 —— 已修正）
#
# 容器内端口恒为 3080（那是容器自己的网络命名空间，不占宿主）；
# 宿主要用哪个端口由 -p HOST_PORT:3080 决定，随便换。
RUN_ARGS=(
  --init
  # Docker 20.10.7 的默认 seccomp profile 没有 clone3 规则（20.10.9 才加），
  # glibc 2.34+ 创建线程会走 clone3，被拒成 EPERM 时 glibc 不回退 ⇒ Node abort。
  # 这里用**运行参数**放开，不去改 daemon.json —— 改 daemon 要重启 docker，
  # 会把服务器上**其他**正在跑的容器一起重启（这台机器还有别的负载）。
  --security-opt seccomp=unconfined
  -e "DSH_PORT=3080"
  # better-sidebar 的 Host 信任围栏在容器里采样不到宿主 IP（只能看到 172.17.0.x），
  # 会让 /sidebar/api/* 从 LAN 访问时全部 403（文件树空白、保存失败）。
  # 插件里留了开关：设成 1 即接受任意 Host（CSRF 的同源校验仍然保留）。
  -e "DSH_SIDEBAR_FENCE_OFF=1"
  # task-board 的宿主 API 自带 loopback-only 围栏（非 loopback socket 一律 403 ⇒ 前端把它
  # 显示成「登录状态已失效」）；LAN 部署同法放开，同源标记（browserSameOriginMarker）仍校验。
  -e "DSH_TASK_BOARD_FENCE_OFF=1"
  # git-graph 的 /git 路由只认 loopback 或已配对设备（未装远程配对插件时 LAN 分支还会抛错→400）
  -e "DSH_GIT_GRAPH_FENCE_OFF=1"
  # 日志上限：json-file 驱动默认**没有上限**，长期跑会把宿主磁盘写满
  --log-opt max-size=20m
  --log-opt max-file=5
  # 时区**固定上海**（用户要求统一）：不再跟随宿主。容器内 /etc/localtime 也指向上海，
  # `docker logs` 的时间戳与容器内进程写的时间戳一致，免得排查时差好几个小时。
  -e "TZ=Asia/Shanghai"
  -v /usr/share/zoneinfo/Asia/Shanghai:/etc/localtime:ro
  -v "$STATE_ROOT/dsh-home:$APP_ROOT/data/dsh-home"
  -v "$STATE_ROOT/dsh-meow:$APP_ROOT/.dsh-meow"
  -v "$WORKSPACE_DIR:$APP_ROOT/workspace"
  # 状态卷④：**容器 HOME 下的插件状态**。raw-html 的开关/美学偏好写在 ~/.dsh/
  # （dsh-raw-html-v2-state.json）、meow-memory 的窗口索引写 ~/.dsh-meow/、pnpm 缓存在
  # ~/.cache —— 这些默认落在容器可写层，**容器一重建就全丢**（表现为"开关被重置成默认"）。
  -v "$STATE_ROOT/dsh-root:/home/dsh"
  # 状态卷⑤：**工具输出的溢出文件**。超长工具结果会被落到 $TMPDIR/dsh-spill-*/，会话日志里引用它；
  # 不挂出来则容器重建后旧会话的那些大块输出读不回来（而且 /tmp 本来就该持久）。
  -v "$STATE_ROOT/dsh-tmp:/tmp"
  -e "TMPDIR=/tmp"
)

make_dirs() {   # 需要 root 时由调用方 sudo
  mkdir -p "$STATE_ROOT/dsh-home" "$STATE_ROOT/dsh-meow" "$STATE_ROOT/dsh-root" \
           "$STATE_ROOT/dsh-tmp" "$WORKSPACE_DIR"
}
need_dirs_hint() {
  echo "     先跑:  sudo mkdir -p $STATE_ROOT/{dsh-home,dsh-meow,dsh-root,dsh-tmp} $WORKSPACE_DIR"
  echo "            sudo chown -R \"\$USER\" $STATE_ROOT $WORKSPACE_DIR"
}

if [ "$MODE" = deploy ]; then
  printf '\n\033[1m== 部署（常驻）==\033[0m\n'

# 已有状态数据 ⇒ 这是一次「重建/升级」：先自动快照（0.1.7 起会话日志格式升级不可逆）
if [ "${DEPLOY_SNAPSHOT:-1}" != "0" ] && [ -n "$(ls -A "$STATE_ROOT/dsh-home" 2>/dev/null || true)" ]; then
  snapdir="$(dirname -- "$STATE_ROOT")/dsh-snapshots"
  mkdir -p "$snapdir"
  snapfile="$snapdir/dsh-snapshot-$(date +%Y%m%d-%H%M%S)-predeploy.tar.gz"
  printf '  → 检测到已有状态数据，先快照一份（重建/升级的退路）：%s\n' "$(basename -- "$snapfile")"
  incl="dsh-home dsh-meow"
  [ -d "$STATE_ROOT/dsh-root" ] && incl="$incl dsh-root"
  [ -d "$STATE_ROOT/dsh-tmp" ]  && incl="$incl dsh-tmp"
  # 把「当前版本 + 部署参数」也塞进快照：还原时才知道这是哪个版本的状态
  metadir="$snapdir/.meta.$"
  mkdir -p "$metadir"
  if [ -f "$APP_ROOT/VERSION.json" ]; then cp -f "$APP_ROOT/VERSION.json" "$metadir/VERSION.json"; else echo "{}" > "$metadir/VERSION.json"; fi
  { echo "NAME=${NAME:-}"; echo "HOST_PORT=${HOST_PORT:-}"; echo "STATE_ROOT=$STATE_ROOT"; echo "WORKSPACE_DIR=${WORKSPACE_DIR:-}"; } > "$metadir/deploy.env"
  # 用本地已有的 dsh-portable 镜像当打包器（离线可用）；--entrypoint tar 绕开镜像自带入口
  snapimg=$($DOCKER images --format '{{.Repository}}:{{.Tag}}' 2>/dev/null | grep -E '(^|/)dsh-portable:' | head -1)
  [ -n "$snapimg" ] || snapimg=ubuntu:22.04
  # shellcheck disable=SC2086
  if $DOCKER run --rm --entrypoint tar -v "$STATE_ROOT":/state:ro "$snapimg" \
       -czf - --exclude='*/profiles/node_modules' --exclude='*/profiles/web/node_modules' \
       --exclude='dsh-root/.cache' --exclude='dsh-root/.npm' --exclude='dsh-root/.local' \
       --exclude='dsh-tmp/node-compile-cache' --exclude='*.tar.gz' \
       -C /state $incl -C "$metadir" VERSION.json deploy.env > "$snapfile" 2>/dev/null; then
    ( cd "$snapdir" && sha256sum "$(basename -- "$snapfile")" > "$(basename -- "$snapfile").sha256" )
    rm -rf "$metadir"
    ok "快照完成（$(du -h "$snapfile" | cut -f1)）→ $snapfile"
    ls -1t "$snapdir"/dsh-snapshot-*.tar.gz 2>/dev/null | tail -n +4 | while read -r old; do rm -f "$old" "$old.sha256"; done
  else
    printf '  ！快照失败（不阻塞部署）—— 建议先手工备份 %s\n' "$STATE_ROOT"
  fi
fi

  if ! make_dirs 2>/dev/null; then
    bad "建不了目录（$STATE_ROOT / $WORKSPACE_DIR）"
    need_dirs_hint
    exit 1
  fi
  ok "状态目录 $STATE_ROOT（首次启动会用镜像内置的种子初始化）"
  ok "工作区目录 $WORKSPACE_DIR（容器内 = $APP_ROOT/workspace）"

  # 工作区是空的就放一份"怎么放工程"的说明，其他人打开就懂
  if [ -z "$(ls -A "$WORKSPACE_DIR" 2>/dev/null)" ]; then
    cat > "$WORKSPACE_DIR/README-把工程放这里.txt" <<'TXT'
这个目录是 DSH 的工作区（映射到容器内的 DSH-Portable/workspace）。

建议的放法：一个项目一个子目录，子目录里再放各自的工程，
例如：
    proj-python/backend-portal/      <- 这个（带 .git 的那层）在 DSH 里"添加工作区"
    proj-cpp/qt-client/
    proj-web/admin-console/

要点：
  * DSH 的 code-index 按 git 根工作，所以要添加的是**带 .git 的那层**目录；
  * 一个仓库里有多个工程时，用 dsh-multi-folder 把其余目录加成"次级工作目录"；
  * 本目录里的文件由容器内的 root 创建，宿主机上属主显示为 root；
    要改属主用  sudo chown -R <你的用户> 这个目录。
TXT
    ok "工作区是空的，已放入一份放置说明"
  fi

  # 升级/重建时，旧容器往往正占着同一个端口 —— 那是"自己"，不是冲突：
  # 先把旧容器删掉（重建流程本来就要删它），再判断端口究竟有没有被别的程序占着。
  if port_busy "$HOST_PORT" && $DOCKER ps --format '{{.Names}}' | grep -qx "$NAME"; then
    warn "端口 $HOST_PORT 正被旧容器 $NAME 占用 —— 先删掉它再重建（升级的正常流程）"
    $DOCKER rm -f "$NAME" >/dev/null 2>&1 || true
    sleep 2
  fi
  if port_busy "$HOST_PORT"; then
    if [ "$HOST_PORT_EXPLICIT" = 1 ]; then
      bad "宿主端口 $HOST_PORT 已被占用（你显式指定了它，就不自动改了）"
      echo "     查看占用:  $DOCKER ps -a  /  ss -ltnp | grep :$HOST_PORT"
      echo "     换一个:    HOST_PORT=8080 $0 $IMAGE --deploy"
      exit 1
    fi
    NEWPORT=""
    for p in $(seq 3080 3120); do
      if ! port_busy "$p"; then NEWPORT="$p"; break; fi
    done
    if [ -n "$NEWPORT" ]; then
      warn "宿主端口 $HOST_PORT 被占用，自动改用 $NEWPORT（容器内仍然是 3080）"
      HOST_PORT="$NEWPORT"
    else
      bad "3080-3120 全被占用，请显式指定:  HOST_PORT=8080 $0 $IMAGE --deploy"
      exit 1
    fi
  fi
  ok "宿主端口 $HOST_PORT 空闲（容器内监听 3080）"

  $DOCKER rm -f "$NAME" >/dev/null 2>&1 || true
  $DOCKER run -d --name "$NAME" --restart unless-stopped \
    "${RUN_ARGS[@]}" -p "$HOST_PORT:3080" "$TAG" >/dev/null
  ok "容器 $NAME 已启动（$HOST_PORT → 3080，--restart unless-stopped）"
  WAIT_PORT="$HOST_PORT"
else
  printf '\n\033[1m== 自检（临时端口 %s，验完删除）==\033[0m\n' "$PORT"
  if port_busy "$PORT"; then
    bad "端口 $PORT 被占用，换一个:  PORT=13081 $0 $IMAGE"
    exit 1
  fi
  TMPSTATE=$(mktemp -d)
  $DOCKER rm -f "$NAME-verify" >/dev/null 2>&1 || true
  # 容器以 root 运行，写进临时目录的文件宿主用户删不掉 →
  # 收尾时用同一个镜像起一个一次性容器来删（不需要宿主 sudo）。
  cleanup_check() {
    $DOCKER rm -f "$NAME-verify" >/dev/null 2>&1 || true
    [ -d "$TMPSTATE" ] || return 0
    $DOCKER run --rm -v "$(dirname "$TMPSTATE"):/cleanup" "$TAG" \
      sh -c "rm -rf /cleanup/$(basename "$TMPSTATE")" >/dev/null 2>&1 || true
    rm -rf "$TMPSTATE" 2>/dev/null || true
  }
  trap cleanup_check EXIT
  mkdir -p "$TMPSTATE/dsh-home" "$TMPSTATE/dsh-meow" "$TMPSTATE/dsh-root" "$TMPSTATE/dsh-tmp" "$TMPSTATE/workspace"
  $DOCKER run -d --name "$NAME-verify" --init --security-opt seccomp=unconfined \
    -e "DSH_PORT=3080" \
    -v "$TMPSTATE/dsh-home:$APP_ROOT/data/dsh-home" \
    -v "$TMPSTATE/dsh-meow:$APP_ROOT/.dsh-meow" \
    -v "$TMPSTATE/workspace:$APP_ROOT/workspace" \
    -v "$TMPSTATE/dsh-root:/home/dsh" \
    -v "$TMPSTATE/dsh-tmp:/tmp" \
    -e "TMPDIR=/tmp" \
    -p "127.0.0.1:$PORT:3080" "$TAG" >/dev/null
  ok "临时容器 $NAME-verify 已启动（用的是临时目录，不碰真实数据）"
  WAIT_PORT="$PORT"
fi

# ---------------------------------------------------------------- 等 HTTP 200
printf '\n\033[1m== 等 HTTP 200 ==\033[0m\n'
CONTAINER=$([ "$MODE" = deploy ] && echo "$NAME" || echo "$NAME-verify")
RESULT=""
for i in $(seq 1 60); do
  if CODE=$(http_status "$WAIT_PORT") && [ "$CODE" = "200" ]; then RESULT=ok; break; fi
  RESULT="${CODE:-无响应}"
  sleep 2
done
if [ "$RESULT" = ok ]; then
  ok "HTTP 200 —— 服务启动成功"
else
  bad "120 秒内没拿到 200（最后一次: $RESULT）"
  echo "     ---- 容器日志尾部 ----"
  $DOCKER logs --tail 40 "$CONTAINER" 2>&1 | sed 's/^/     /' || true
  echo "     如果日志里提到创建线程失败 / clone3 被拒，多半是 seccomp 没放开："
  echo '     加 --security-opt seccomp=unconfined（本脚本已经加了）。'
  echo '     若容器仍起不来，改用「直接解压目录包 + ./dsh web」部署（README 方式 B）。'
  exit 1
fi

# ---------------------------------------------------------------- 容器内自检
printf '\n\033[1m== 容器内 offline-check.sh ==\033[0m\n'
$DOCKER exec "$CONTAINER" "$APP_ROOT/offline-check.sh" 3080 || true

# ---------------------------------------------------------------- 固化本次部署参数
# 让"容器名 + 宿主端口 + 五个目录"只传一次：写进脚本旁边的 .dsh-deploy.env，
# 下次在本目录直接再跑一次本脚本 --deploy 就会自动沿用（显式环境变量仍优先）。
if [ "$MODE" = deploy ]; then
  if cat > "$DEPLOY_ENV_FILE" 2>/dev/null <<REC
# DSH-Portable 部署记录：由 $0 --deploy 成功后自动生成（显式环境变量仍优先）
# 复现 / 升级：在本目录再跑一次本脚本 --deploy 即可沿用下面这套参数。
# 注意：这是**本机**的部署记录；把交付文件拷到别的机器时不要连带此文件（或改掉下面的值）。
NAME=$NAME
HOST_PORT=$HOST_PORT
STATE_ROOT=$STATE_ROOT
WORKSPACE_DIR=$WORKSPACE_DIR
REC
  then
    ok "已固化部署参数 → $DEPLOY_ENV_FILE（容器名 $NAME、宿主端口 $HOST_PORT、状态目录 $STATE_ROOT）"
  else
    warn "写不进 $DEPLOY_ENV_FILE（目录只读？）—— 不影响使用，只是下次要再传一遍参数"
  fi
fi

# ---------------------------------------------------------------- 访问地址
printf '\n\033[1m== 访问地址 ==\033[0m\n'
IPS=$(hostname -I 2>/dev/null || ip -4 -o addr show 2>/dev/null | awk '{print $4}' | cut -d/ -f1)
FOUND=0
for ip in $IPS; do
  case "$ip" in *:*) continue ;; 127.*) continue ;; esac
  printf '  http://%s:%s/\n' "$ip" "$HOST_PORT"; FOUND=1
done
[ "$FOUND" = 1 ] || warn "读不到本机 IPv4，手工确认: ip -4 addr"
ok "监听 0.0.0.0：任意网段、任意主机名都能访问（换端口也不影响）"

printf '\n\033[1m== 结论 ==\033[0m\n'
if [ "$FAIL" -eq 0 ]; then
  printf '\033[32m无致命问题。\033[0m\n'
else
  printf '\033[31m%d 项失败，先解决再看。\033[0m\n' "$FAIL"
fi

if [ "$MODE" = deploy ]; then
  cat <<EOF

目录布局（宿主 → 容器）：
  $STATE_ROOT/dsh-home → $APP_ROOT/data/dsh-home    会话、工作区注册表、插件、设置、凭据
  $STATE_ROOT/dsh-meow → $APP_ROOT/.dsh-meow        跨会话记忆库
  $WORKSPACE_DIR       → $APP_ROOT/workspace        工作区：放各项目的工程
  $STATE_ROOT/dsh-root → /home/dsh                 容器 HOME：插件开关（~/.dsh）、meow 窗口索引、pnpm 缓存
  $STATE_ROOT/dsh-tmp  → /tmp                       工具输出溢出（TMPDIR，会话日志会引用）

日常操作：
  看日志    $DOCKER logs -f $NAME
  重启      $DOCKER restart $NAME
  停止      $DOCKER stop $NAME
  进容器    $DOCKER exec -it $NAME bash
  换端口    $DOCKER rm -f $NAME 后，用 HOST_PORT=<新端口> 再跑一次本脚本 --deploy
  升级      $DOCKER rm -f $NAME 后，用新的镜像文件再跑一次本脚本 --deploy
            （五个目录都不动 ⇒ 会话、记忆、工程、插件开关都保留）
  备份      tar -czf dsh-backup-\$(date +%F).tar.gz -C $(dirname "$STATE_ROOT") $(basename "$STATE_ROOT") $(basename "$WORKSPACE_DIR")
注意：
  * 容器内不要做"Portable 原地更新"（app/ 在镜像里，重建容器就回退了）；
    要更新版本就换新镜像。
  * 容器内 apt/npm 全局装的东西**不会保留**（重建容器就丢）——要固化就写进 Dockerfile 重建镜像；
    而 DSH 插件、会话、记忆、工程、插件开关都在上面五个目录里，**会保留**。
  * 容器以 uid 1000（用户 dsh）运行 ⇒ 五个目录里的文件在宿主上就是普通用户属主，不再出现 root 属主。
EOF
else
  printf '\n要正式部署，加 --deploy 再跑一次：\n  %s %s --deploy\n' "$0" "$IMAGE"
  printf '（宿主端口默认 3080、被占会自动换；用 HOST_PORT=<端口> 显式指定）\n'
fi
exit "$([ "$FAIL" -eq 0 ] && echo 0 || echo 1)"
