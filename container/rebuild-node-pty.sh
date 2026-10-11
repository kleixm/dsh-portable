#!/bin/sh
# =============================================================================
#  侧栏终端用的 node-pty：验证 / 在容器内重编
#
#  用法：
#    rebuild-node-pty --verify-only     只验证能否加载（能则 exit 0）
#    rebuild-node-pty                   重编 profile 里那份 node-pty
#
#  背景（2026-09-21 实测）：两份 pty.node 在 glibc 2.23 的宿主上加载失败的
#  原因**就是且只是** glibc 版本 ——
#    app/node_modules/node-pty/prebuilds/linux-x64/pty.node  需要 GLIBC_2.28
#    data/dsh-home/profiles/web/.../build/Release/pty.node    需要 GLIBC_2.34
#  ubuntu:22.04 的 glibc 是 2.35，所以正常情况下**不需要重编**，直接可用。
#  本脚本只在"实测加载失败"时才需要跑（Dockerfile 会自动判断并调用）。
# =============================================================================
set -u

APP_ROOT="${APP_ROOT:-/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable}"
NODE="$APP_ROOT/runtime/node/bin/node"
NODE_GYP="$APP_ROOT/runtime/node/lib/node_modules/npm/node_modules/node-gyp/bin/node-gyp.js"
PROFILE_PTY="$APP_ROOT/data/dsh-home/profiles/web/node_modules/node-pty"
APP_PTY="$APP_ROOT/app/node_modules/node-pty"

die() { printf '[node-pty] %s\n' "$*" >&2; exit 1; }

verify_one() {   # $1=标签  $2=.node 路径
  if [ ! -f "$2" ]; then
    printf '[node-pty] %-26s 缺失: %s\n' "$1" "$2"
    return 1
  fi
  if "$NODE" -e "const m={exports:{}};process.dlopen(m,process.argv[1]);" "$2" 2>"$ERR"; then
    printf '[node-pty] %-26s 可加载 OK\n' "$1"
    return 0
  fi
  printf '[node-pty] %-26s 加载失败: %s\n' "$1" "$(sed -n '1p' "$ERR" 2>/dev/null)"
  return 1
}

verify() {
  ERR=$(mktemp); RC=0
  verify_one "profile(侧栏终端)" "$PROFILE_PTY/build/Release/pty.node" || RC=1
  verify_one "app(内置终端)"     "$APP_PTY/prebuilds/linux-x64/pty.node" || RC=1
  rm -f "$ERR"
  return $RC
}

if [ "${1:-}" = "--verify-only" ]; then
  verify
  exit $?
fi

# --- 重编 ---------------------------------------------------------------------
# profile 那份带完整源码（binding.gyp / src / deps），可以重编；
# app 那份只有 prebuilds（没有 binding.gyp），重编不了也不影响——它要 glibc 2.28，
# 容器里 2.35 本来就够。
[ -f "$PROFILE_PTY/binding.gyp" ] || die "$PROFILE_PTY 里没有源码（只有预编译产物），无法重编"
[ -x "$NODE" ]                    || die "找不到可执行的 $NODE"
[ -f "$NODE_GYP" ]                || die "找不到 node-gyp: $NODE_GYP"
command -v python3 >/dev/null     || die "重编需要 python3（build-essential 已装则应有）"
command -v make    >/dev/null     || die "重编需要 make"

echo "[node-pty] 在容器内重编：$PROFILE_PTY"
cd "$PROFILE_PTY" || die "无法进入 $PROFILE_PTY"

# --nodedir 指向包内 Node：它自带 include/node（含 common.gypi/config.gypi），
# 所以**不需要联网下载 node headers** —— 离线可编。
"$NODE" "$NODE_GYP" rebuild \
  --nodedir="$APP_ROOT/runtime/node" \
  --arch=x64 \
  --python="$(command -v python3)"

echo "[node-pty] 重编完成"
