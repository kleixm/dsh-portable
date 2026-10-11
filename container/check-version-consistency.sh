#!/bin/sh
# =============================================================================
#  一致性校验：文档/配置里写死的数字 vs VERSION.json
#
#  校验项（任一项不符即 exit 1）：
#   ① README-OFFLINE.txt 与 dsh-shutup/PORTABLE-NOTES.md 里所有「现/为 **N 条**」的补丁数
#   ② profiles/web/package.json 的依赖数、bundles 行数
#   ③ app 里 dsh 内核版本
#   ④ raw-html 字体款数
#   ⑤ Dockerfile 里的 pnpm 版本
#
#  用法：  ./container/check-version-consistency.sh
#  被 build-image.sh 与 pack-tree.sh 当作**打包硬门槛**调用（与 bundle 编译门槛同级）。
# =============================================================================
set -eu

APP_ROOT="${APP_ROOT:-/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable}"
NODE="$APP_ROOT/runtime/node/bin/node"
VJ="$APP_ROOT/VERSION.json"

[ -f "$VJ" ] || { echo "[consistency] 缺少 VERSION.json —— 先跑 container/gen-version-json.sh"; exit 1; }
[ -x "$NODE" ] || { echo "[consistency] 找不到可执行的 $NODE"; exit 1; }

val() { "$NODE" -e "process.stdout.write(String(require('$VJ').$1 ?? ''))"; }

fail=0
chk() { # $1=名称 $2=期望 $3=实际
  if [ "$2" = "$3" ]; then printf '  ✓ %-22s %s\n' "$1" "$3"
  else printf '  ✗ %-22s 期望 %s，实际 %s\n' "$1" "$2" "$3"; fail=1; fi
}

echo "[consistency] 校验 VERSION.json 与实际状态"
chk "补丁条数"    "$(val patches)"      "$(sh "$APP_ROOT/container/apply-local-patches.sh" 2>/dev/null | sed -n 's/.*共 \([0-9][0-9]*\) 条.*/\1/p' | tail -1)"
chk "依赖数"      "$(val dependencies)" "$("$NODE" -e "process.stdout.write(String(Object.keys(require('$APP_ROOT/data/dsh-home/profiles/web/package.json').dependencies||{}).length))")"
chk "bundles 行数" "$(val bundles)"     "$("$NODE" -e "const p=require('$APP_ROOT/data/dsh-home/profiles/web/package.json');process.stdout.write(String((((p.dsh||{}).profile||{}).bundles||[]).length))")"
chk "dsh 内核版本" "$(val dshVersion)"  "$("$NODE" -e "process.stdout.write(require('$APP_ROOT/app/node_modules/@deepseek-ai/dsh/package.json').version)")"
chk "raw-html 字体数" "$(val fonts)"    "$(ls "$APP_ROOT/data/dsh-home/profiles/web/node_modules/dsh-raw-html-v2/assets/fonts" 2>/dev/null | grep -c '\.woff2$' || true)"
chk "pnpm 版本"   "$(val pnpmVersion)"  "$(sed -n 's/.*pnpm@\([0-9][0-9.]*\).*/\1/p' "$APP_ROOT/container/Dockerfile" | head -1)"

# 文档里写死的补丁数（当前口径统一写成「现 **N 条**」或「为 **N 条**」；历史订正句不带星号，不会误抓）
doc_check() {
  f="$1"
  [ -f "$f" ] || { echo "  ✗ 文档不存在: $f"; fail=1; return; }
  hits=$(grep -oE '(现|为) \*\*[0-9]+ 条\*\*' "$f" | grep -oE '[0-9]+' | sort -u | tr '\n' ' ')
  if [ -z "$hits" ]; then
    echo "  ✗ $(basename "$f")：找不到「现/为 **N 条**」口径的补丁数（文档可能被改写，请统一口径）"; fail=1; return
  fi
  bad=0
  for n in $hits; do [ "$n" = "$(val patches)" ] || bad=1; done
  if [ "$bad" = 0 ]; then printf '  ✓ %-22s %s\n' "$(basename "$f") 补丁数" "$hits"
  else printf '  ✗ %-22s 文档写的是 [%s]，VERSION.json 是 %s\n' "$(basename "$f") 补丁数" "$hits" "$(val patches)"; fail=1; fi
}
doc_check "$APP_ROOT/README-OFFLINE.txt"
doc_check "$APP_ROOT/dsh-shutup/PORTABLE-NOTES.md"

if [ "$fail" = 0 ]; then
  echo "[consistency] 全部一致 ✓"
else
  echo "[consistency] 有不一致项 —— 改文档或重跑 container/gen-version-json.sh 后重试"
fi
exit "$fail"
