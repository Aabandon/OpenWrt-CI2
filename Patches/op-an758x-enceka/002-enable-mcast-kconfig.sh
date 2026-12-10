#!/bin/sh
# 在内核 config 中显式选中补丁新增的组播卸载符号。
# 顶层 .config 不会传递内核符号，必须写进 target/linux/airoha/<subtarget>/config-6.18。
set -e

changed=0
for cfg in target/linux/airoha/*/config-6.18; do
  [ -f "$cfg" ] || continue
  grep -q '^CONFIG_NET_AIROHA=y' "$cfg" || continue

  for line in \
    'CONFIG_NET_AIROHA_MCAST_FOE=y' \
    'CONFIG_NET_AIROHA_MCAST_L3=y' \
    'CONFIG_IP_MROUTE=y'
  do
    key="${line%%=*}"
    if grep -q "^${key}=" "$cfg"; then
      sed -i "s|^${key}=.*|${line}|" "$cfg"
    else
      printf '%s\n' "$line" >> "$cfg"
    fi
    changed=1
  done

  echo "已启用内核组播卸载配置: $cfg"
done

if [ "$changed" -eq 0 ]; then
  echo "::warning::未找到 airoha config-6.18，内核组播符号仍依赖 Kconfig default y"
fi
