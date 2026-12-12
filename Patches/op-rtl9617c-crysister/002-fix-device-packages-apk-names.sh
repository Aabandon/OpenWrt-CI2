#!/bin/bash
# 修复 DEVICE_PACKAGES 里的过期包名（按内容查找替换，不依赖整行内容）。
# immortalwrt/packages 把 mtr 拆成 mtr-nojson/mtr-json、conntrack-tools
# 拆成 conntrack/conntrackd。这里替换成 mtr-json 和 conntrack。
# 任何异常只 warning（带原因），不中断编译（脚本始终 exit 0）。
set -uo pipefail

MK="target/linux/rtl9617c/image/Makefile"
if [ ! -f "$MK" ]; then
  echo "::warning::跳过包名修复：找不到 $MK（源码结构可能已变）"
  exit 0
fi

# 替换前先看有没有旧包名
HAS_OLD=0
grep -qE '([[:space:]])mtr([[:space:]]|$)|conntrack-tools' "$MK" && HAS_OLD=1

if [ "$HAS_OLD" = "1" ]; then
  # 前后必须是空白（或行尾），避免误伤 mtr-json 里的 mtr；重复执行幂等
  ERR="$(sed -i -E \
      -e 's/([[:space:]])mtr([[:space:]]|$)/\1mtr-json\2/g' \
      -e 's/([[:space:]])conntrack-tools([[:space:]]|$)/\1conntrack\2/g' \
      "$MK" 2>&1)"
  if [ -n "$ERR" ]; then
    echo "::warning::跳过包名修复：sed 报错 — $ERR"
  else
    echo "  已替换: mtr -> mtr-json, conntrack-tools -> conntrack"
  fi
else
  echo "  未发现旧包名 mtr / conntrack-tools，源码可能已修复，跳过"
fi

exit 0
