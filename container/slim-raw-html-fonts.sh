#!/usr/bin/env bash
# =============================================================================
#  dsh-raw-html-v2 字体瘦身（**幂等**，可反复运行；POSIX 兼容，sh 也能跑）
#
#  为什么需要它
#    dsh-raw-html-v2 内置 26 款中文字体、共约 65MB，是交付镜像体积的大头。
#    本部署只保留覆盖各用途的 6 款（合计约 11MB），其余移到备份目录，随时可还原：
#      Lanxi-HeiTi        正文黑体（最常用无衬线）
#      Lanxi-品宋          衬线 / 宋体（文学正文）
#      Lanxi-鱼尾行书      书法刊头（艺术标题）
#      Lanxi-超粗黑        冲击标题（大字）
#      Lanxi-点黑          现代几何黑体
#      Lanxi-GreatVibes   英文花体
#
#  为什么可以随便删
#    host 半的 list-fonts 是「解析 DESIGN.md 别名表 + 扫目录」，且有 fontExists 检查
#    ⇒ 缺文件只会被标成"未安装"，渲染层自愈会正常回退系统字体，不会报错。
#    （DESIGN.md §0.0 已写入裁剪说明，模型读到就知道哪些可用。）
#
#  用法
#    ./container/slim-raw-html-fonts.sh [备份目录]
#    容器里跑：docker exec <容器> bash <APP>/container/slim-raw-html-fonts.sh [备份目录]
#
#  还原
#    把备份目录里的 *.woff2 拷回
#      <APP>/data/dsh-home/profiles/web/node_modules/dsh-raw-html-v2/assets/fonts/
#    或从交付的插件 tarball / npm 重新解包。
#
#  ⚠️ 重装 / 更新插件（pnpm 重链 node_modules）会把 26 款字体带回来
#     ⇒ **每次装完插件后都要重跑本脚本**（和重跑 apply-local-patches.sh 同理）。
# =============================================================================
set -u

APP="${APP_ROOT:-/data/lxs/DeepSeek-Harness/DSH-Portable-linux-x64/DSH-Portable}"
BK="${1:-/data/lxs/dsh-backups/fonts-$(date +%Y%m%d-%H%M%S)}"
FONTS="$APP/data/dsh-home/profiles/web/node_modules/dsh-raw-html-v2/assets/fonts"
KEEP="Lanxi-HeiTi.woff2 Lanxi-品宋.woff2 Lanxi-鱼尾行书.woff2 Lanxi-超粗黑.woff2 Lanxi-点黑.woff2 Lanxi-GreatVibes.woff2"

[ -d "$FONTS" ] || { echo "  ✗ 字体目录不存在：$FONTS"; exit 1; }
mkdir -p "$BK"

LIST="$BK/.font-list.txt"
find "$FONTS" -type f -name '*.woff2' > "$LIST"

moved=0
kept=0
while IFS= read -r f; do
  [ -n "$f" ] || continue
  base="$(basename "$f")"
  keepit=0
  for k in $KEEP; do
    if [ "$base" = "$k" ]; then keepit=1; fi
  done
  if [ "$keepit" -eq 1 ]; then
    kept=$((kept + 1))
    continue
  fi
  rel="${f#$FONTS/}"
  mkdir -p "$BK/$(dirname "$rel")"
  mv "$f" "$BK/$rel"
  moved=$((moved + 1))
done < "$LIST"
rm -f "$LIST"

find "$FONTS" -type d -empty -delete 2>/dev/null

echo "  dsh-raw-html-v2 字体：保留 $kept 款 / 移走 $moved 款"
echo "  备份位置：$BK（拷回即可还原）"
echo -n "  裁剪后目录体积："
du -sh "$FONTS" 2>/dev/null | cut -f1
