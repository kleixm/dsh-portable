#!/usr/bin/env bash
# =============================================================================
#  DSH-Portable 容器运维（在**宿主机**上跑，不需要源码树）
#
#  用法：  ./dsh-ops.sh [命令] [容器名]
#
#    status    状态：容器/端口/HTTP/重启次数/三个目录/磁盘
#    health    探一次 HTTP；不正常就把最近日志打出来
#    logs      跟踪日志（Ctrl+C 退出）
#    restart   重启 harness（容器重启，实测 3 秒内恢复）
#    stop      停止（停掉后**不会**自动重启，直到 start）
#    start     启动
#    shell     进容器开 bash（排查用）
#    check     在容器内跑 offline-check.sh
#    backup    把「状态 + 记忆 + 工作区」三个目录打包
#
#  容器名可省略（自动找跑 dsh-portable 镜像的那个），也可用第二个参数指定。
#  可用环境变量覆盖：STATE_ROOT、WORKSPACE_DIR、BACKUP_DIR、DOCKER
# =============================================================================
set -uo pipefail

STATE_ROOT="${STATE_ROOT:-/data/lxs/dsh-state}"
WORKSPACE_DIR="${WORKSPACE_DIR:-/data/lxs/workspace}"
APP_ROOT="${APP_ROOT:-/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable}"

CMD="${1:-status}"
NAME="${2:-}"

DOCKER="${DOCKER:-docker}"
if ! $DOCKER info >/dev/null 2>&1; then
  if sudo -n docker info >/dev/null 2>&1; then
    DOCKER="sudo docker"
  else
    echo "访问不了 docker daemon（服务没起？当前用户不在 docker 组且无免密 sudo？）"; exit 1
  fi
fi

if [ -z "$NAME" ]; then
  NAME=$($DOCKER ps -a --format '{{.Names}} {{.Image}}' 2>/dev/null | awk '/dsh-portable/{print $1; exit}')
fi
[ -n "$NAME" ] || { echo "找不到 DSH 容器。用法: $0 [命令] <容器名>"; exit 2; }

# 只用 bash 的 /dev/tcp，不依赖 curl
http_code() {   # $1=宿主端口 → 状态码
  exec 3<>"/dev/tcp/127.0.0.1/$1" 2>/dev/null || return 1
  printf 'GET / HTTP/1.0\r\nHost: 127.0.0.1\r\n\r\n' >&3
  local line=''; IFS= read -r line <&3 || true
  exec 3<&- 3>&- 2>/dev/null || true
  # shellcheck disable=SC2086
  set -- $line; printf '%s' "${2:-}"
}
host_port() { $DOCKER port "$NAME" 3080/tcp 2>/dev/null | head -1 | awk -F: '{print $NF}'; }

case "$CMD" in
  status)
    # 从容器实际挂载里读三个目录（免得脚本默认值和实例真实配置不一致）
    MOUNTS=$($DOCKER inspect "$NAME" --format '{{range .Mounts}}{{.Source}}|{{.Destination}}{{"\n"}}{{end}}' 2>/dev/null)
    SH=$(printf '%s\n' "$MOUNTS" | awk -F'|' '$2 ~ /data\/dsh-home$/{print $1; exit}')
    [ -n "$SH" ] && STATE_ROOT=$(dirname "$SH")
    MW=$(printf '%s\n' "$MOUNTS" | awk -F'|' '$2 ~ /\/workspace$/{print $1; exit}')
    [ -n "$MW" ] && WORKSPACE_DIR="$MW"

    $DOCKER ps -a --filter "name=^/${NAME}$" \
      --format '容器:   {{.Names}}   状态: {{.Status}}{{if .Ports}}   端口: {{.Ports}}{{end}}'
    $DOCKER inspect "$NAME" --format '策略:   {{.HostConfig.RestartPolicy.Name}}   已重启次数: {{.RestartCount}}   镜像: {{.Config.Image}}'
    P=$(host_port); echo "宿主端口: ${P:-（未映射）}  →  容器 3080"
    if [ -n "$P" ]; then
      C=$(http_code "$P" 2>/dev/null || true)
      echo "HTTP:   ${C:-无响应}$([ "$C" = 200 ] && echo '   ✓ 正常')"
    fi
    echo "状态目录: $STATE_ROOT    ($(du -sh "$STATE_ROOT" 2>/dev/null | cut -f1))"
    echo "工作区  : $WORKSPACE_DIR  ($(du -sh "$WORKSPACE_DIR" 2>/dev/null | cut -f1))"
    echo "容器内存: $($DOCKER stats --no-stream --format '{{.MemUsage}}' "$NAME" 2>/dev/null)"
    df -h / | tail -1 | awk '{print "宿主磁盘: 已用 "$3" / "$2"   剩 "$4}'
    ;;
  health)
    P=$(host_port); C=$(http_code "$P" 2>/dev/null || true)
    if [ "$C" = 200 ]; then
      echo "✓ $NAME 正常（宿主端口 $P，HTTP 200）"
    else
      echo "✗ $NAME 异常（HTTP: ${C:-无响应}）—— 最近日志："
      $DOCKER logs --tail 30 "$NAME" 2>&1 | tail -30
      exit 1
    fi
    ;;
  logs)
    exec $DOCKER logs -f --tail 100 "$NAME"
    ;;
  restart)
    $DOCKER restart "$NAME" >/dev/null && echo "已重启 $NAME，等它起来…"
    P=$(host_port)
    for i in $(seq 1 40); do
      C=$(http_code "$P" 2>/dev/null || true)
      [ "$C" = 200 ] && { echo "✓ 约 $((i * 2)) 秒后 HTTP 200"; exit 0; }
      sleep 2
    done
    echo "✗ 80 秒内没起来，最近日志："; $DOCKER logs --tail 40 "$NAME"; exit 1
    ;;
  stop)
    $DOCKER stop "$NAME" >/dev/null && echo "已停止 $NAME（不会自动重启；用 $0 start $NAME 恢复）"
    ;;
  start)
    $DOCKER start "$NAME" >/dev/null && echo "已启动 $NAME"
    ;;
  shell)
    exec $DOCKER exec -it "$NAME" bash
    ;;
  check)
    $DOCKER exec "$NAME" "$APP_ROOT/offline-check.sh" 3080 || true
    ;;
  backup)
    OUT="${BACKUP_DIR:-$(dirname "$STATE_ROOT")}/dsh-backup-$(date +%Y%m%d-%H%M).tar.gz"
    echo "打包 $STATE_ROOT 与 $WORKSPACE_DIR  →  $OUT"
    if ! tar -czf "$OUT" -C "$(dirname "$STATE_ROOT")" \
           "$(basename "$STATE_ROOT")" "$(basename "$WORKSPACE_DIR")" 2>/dev/null; then
      echo "（有 root 属主的文件，改用 sudo）"
      sudo tar -czf "$OUT" -C "$(dirname "$STATE_ROOT")" \
           "$(basename "$STATE_ROOT")" "$(basename "$WORKSPACE_DIR")"
    fi
    ls -lh "$OUT"
    ;;
  *)
    sed -n '2,22p' "$0"
    ;;
esac
