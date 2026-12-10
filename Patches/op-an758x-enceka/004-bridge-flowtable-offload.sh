#!/bin/sh
# Bridge flowtable / L2 forward offload (bridge-mode PPPoE acceleration).
# Enceka/ponwrt@wifi/offload-fixes already carries the whole upstream chain.
# This script only pins that chain at build time and installs a hotplug hook
# so fw4 rebuilds "flowtable bridge fw4 fb" when bridge ports appear late.
set -e

GEN_DIR=target/linux/generic/pending-6.18
[ -d "$GEN_DIR" ] || GEN_DIR=$(find target/linux/generic -maxdepth 1 -type d -name 'pending-*' 2>/dev/null | head -1)
AR_DIR=target/linux/airoha/patches-6.18
[ -d "$AR_DIR" ] || AR_DIR=$(find target/linux/airoha -maxdepth 1 -type d -name 'patches-*' 2>/dev/null | head -1)
FW4_DIR=package/network/config/firewall4/patches

missing=0
need_pattern() {
	desc="$1"
	pattern="$2"
	dir="$3"
	if [ -z "$dir" ] || [ ! -d "$dir" ] || ! grep -Rqs -- "$pattern" "$dir"; then
		echo "::error::bridge fastpath 缺失: $desc (在 ${dir:-未找到目录} 中找不到 $pattern)"
		missing=1
	fi
}

need_pattern "bridge flowtable type / NFPROTO_BRIDGE (675-08)" 'flowtable_bridge' "$GEN_DIR"
need_pattern "bridge flow init + PPPoE path (675-11)" 'flow_offload_bridge_init' "$GEN_DIR"
need_pattern "hw_ifidx for PPE redirect (675-13)" 'hw_ifidx' "$GEN_DIR"
need_pattern "bridge conntrack PPPoE (675-02)" 'pppoe_sid' "$GEN_DIR"
need_pattern "airoha bridge slave port resolve (932)" 'resolve_bridge_port' "$AR_DIR"
need_pattern "preserve bridge TTL/hop limit (951-01/02)" 'is_bridge' "$AR_DIR"
need_pattern "fw4 bridge flowtable fb" 'flowtable fb' "$FW4_DIR"

if [ "$missing" -ne 0 ]; then
	echo "::error::bridge flowtable / L2 forward offload 补丁链不完整，停止编译以免产出不带桥接加速的固件"
	exit 1
fi

HOTPLUG=target/linux/airoha/an7581/base-files/etc/hotplug.d/net/50-fw4-bridge-reload
mkdir -p "$(dirname "$HOTPLUG")"
cat > "$HOTPLUG" <<'EOF'
#!/bin/sh
# Keep the bridge flowtable in sync with bridge ports that appear after fw4.
[ "$ACTION" = "add" ] || exit 0

case "${DEVICENAME}" in
	phy*-ap*|ap-mld*) ;;
	*)
		[ -d "/sys/class/net/${DEVICENAME}/brport" ] || \
		[ -d "/sys/class/net/${DEVICENAME}/bridge" ] || exit 0
		;;
esac

nft list flowtable bridge fw4 fb 2>/dev/null | grep -qw "\"${DEVICENAME}\"" && exit 0

(
	exec 9>/var/lock/fw4-bridge-reload.lock
	flock -n 9 || exit 0
	sleep 2
	/etc/init.d/firewall reload >/dev/null 2>&1
) &

exit 0
EOF
chmod 755 "$HOTPLUG"

echo "bridge flowtable 补丁链完整，已安装桥端口热插拔 reload: $HOTPLUG"
