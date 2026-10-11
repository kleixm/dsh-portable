#!/bin/sh
# =============================================================================
#  宿主看门狗 —— 处理「进程活着但 HTTP 无响应」的卡死类故障
#
#  ── 为什么需要它 ───────────────────────────────────────────────────────────
#  `--restart unless-stopped` 只在容器主进程**退出**时生效（崩溃/被杀/OOM，
#  实测约 3 秒自愈）。但进程活着却卡死时 Docker 不会重启它 —— 镜像里的
#  HEALTHCHECK 只会把状态标成 `unhealthy`，**不会**触发重启。这个脚本就是补那
#  一半：由宿主 cron 每 5 分钟跑一次，发现 unhealthy 就重启容器。
#
#  用法（宿主上，建议 root 的 crontab）：
#      */5 * * * * /data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable/container/watchdog.sh >> /var/log/dsh-watchdog.log 2>&1
#
#  可调环境变量：NAME（容器名，默认自动找 dsh-portable 镜像的在跑容器）
#                WATCHDOG_LOG（日志文件，默认 /dev/stdout 即交给 cron 的日志）
#                WATCHDOG_DRY_RUN=1（只报告不重启）
#
#  退出码：0 = 无需处理或处理成功；1 = 有容器 unhealthy 但重启失败；2 = 环境问题
# =============================================================================
set -eu

DOCKER="${DOCKER:-docker}"
NAME="${NAME:-}"
DRY="${WATCHDOG_DRY_RUN:-0}"
LOG="${WATCHDOG_LOG:-/dev/stdout}"

say() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$LOG" 2>/dev/null || printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*"; }

command -v "${DOCKER%% *}" >/dev/null 2>&1 || { echo "找不到 docker（$DOCKER）"; exit 2; }

# 选容器：显式 NAME 优先；否则找镜像名以 dsh-portable 开头的在跑容器
if [ -n "$NAME" ]; then
  targets="$NAME"
else
  targets=$($DOCKER ps --filter 'status=running' --format '{{.Names}}\t{{.Image}}' \
    | awk -F'\t' '$2 ~ /(^|\/)dsh-portable/ {print $1}')
fi

[ -n "${targets:-}" ] || { say "[watchdog] 没有找到在跑的 dsh-portable 容器（用 NAME= 显式指定也可以）"; exit 0; }

rc=0
for c in $targets; do
  # 读健康状态：没有 HEALTHCHECK 的老镜像会返回空
  st=$($DOCKER inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$c" 2>/dev/null || echo "missing")
  case "$st" in
    healthy)
      say "[watchdog] $c healthy —— 无需处理" ;;
    none)
      say "[watchdog] $c 没有 HEALTHCHECK（老镜像？）—— 跳过；重建容器后即可获得健康检查" ;;
    missing)
      say "[watchdog] $c 读不到状态（容器不存在或无权限）"; rc=0 ;;
    starting)
      say "[watchdog] $c starting —— 启动宽限期内，不处理" ;;
    unhealthy)
      if [ "$DRY" = "1" ]; then
        say "[watchdog] $c unhealthy —— DRY-RUN，未重启（去掉 WATCHDOG_DRY_RUN 即会重启）"
      else
        if $DOCKER restart "$c" >/dev/null 2>&1; then
          say "[watchdog] $c unhealthy —— 已重启，等它自愈"
        else
          say "[watchdog] $c unhealthy —— 重启失败！请人工介入"
          rc=1
        fi
      fi ;;
    *)
      say "[watchdog] $c 状态未知：$st" ;;
  esac
done
exit "$rc"
