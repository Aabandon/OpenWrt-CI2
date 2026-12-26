#!/usr/bin/env bash
# =============================================================
# setup-ccache.sh —— 显式启用 ccache，让 target 包编译对象可被缓存复用
#
# 为什么需要这一步：
#   pbs05/ponwrt 等源码的 configs/*.config 默认是
#   `# CONFIG_CCACHE is not set`，于是 .ccache 目录虽然被缓存打包，
#   里面却是空的 —— 二次编译只能真编所有 target 包。
#   参考仓库（qwe-qaq/Actions-OpenWrt-AN758X）缓存 795MB 的差额，
#   主要就是 .ccache 里长期累积的 target 编译对象。
#
# 做法（参考仓库 Setup ccache 步骤 + 上限保护）：
#   1) 不重跑 defconfig：rules.mk 直接读 .config 的 CONFIG_CCACHE
#   2) ccache 二进制缺失就补装 tools/ccache（首次多花几分钟）
#   3) 仍不可用则自动关闭，绝不让 TARGET_CC 报 Error 127 弄挂构建
#   4) 限制缓存上限，避免无限膨胀撑爆 Release 单资产 2GiB 上限
#
# 全部软失败：任何一步不support都只 warning，不阻断构建。
# 用法: bash setup-ccache.sh [openwrt_dir]
# =============================================================

set -uo pipefail

OW="${1:-$PWD}"
cd "$OW" || { echo "::error::setup-ccache.sh: 无法进入 $OW"; exit 0; }

REPORT_DIR="${GITHUB_WORKSPACE:-$OW}/build-reports"
mkdir -p "$REPORT_DIR"

# 1) 无条件写入 CONFIG_CCACHE=y（不要检查 .config 里是否已有该符号）
#    老树（ponwrt）Kconfig 里定义了 config CCACHE，defconfig 会输出该行；
#    新树（ImmortalWrt）Kconfig 已移除该符号，但 rules.mk 仍读 CONFIG_CCACHE 变量，
#    手动写进 .config 一样生效。写未知符号对 make 无害。
sed -i '/^CONFIG_CCACHE=/d; /^# CONFIG_CCACHE is not set$/d' .config
printf 'CONFIG_CCACHE=y\n' >> .config

# 2) 二进制缺失就补上（正常路径：defconfig 后已启用，tools/install 会编好）
#    ★ 不能用 make tools/ccache/install 当主路径：
#      a) 缓存命中时 Build Toolchain 被跳过，tools 根本不跑；
#      b) 部分源码树（如 Enceka/ponwrt）没有 tools/ccache 包，
#         make 会报 No rule to make target。
#    依赖安装步骤已 apt install ccache，直接软链 runner 的 /usr/bin/ccache，
#    与源码树无关；OpenWrt 的 CCACHE_DIR 由 rules.mk 导出，指向 .ccache 照常工作。
if [ ! -x staging_dir/host/bin/ccache ]; then
  if command -v ccache >/dev/null 2>&1; then
    mkdir -p staging_dir/host/bin
    ln -sf "$(command -v ccache)" staging_dir/host/bin/ccache
    echo "已软链系统 ccache：$(command -v ccache) -> staging_dir/host/bin/ccache"
  else
    echo "::warning::系统无 ccache，尝试从源码补装 tools/ccache ..."
    if ! make -j1 V=s tools/ccache/install; then
      echo "::warning::tools/ccache 安装失败，自动关闭 ccache 继续编译"
      sed -i 's/^CONFIG_CCACHE=y/# CONFIG_CCACHE is not set/' .config
      echo "ccache: disabled (install failed)" > "$REPORT_DIR/ccache-setup.txt"
      exit 0
    fi
  fi
fi

# 3) 老骨架（OpenWrt 21.02，如 hanwckf/immortalwrt-mt798x）的 rules.mk 用
#    TARGET_CC := ccache_cc 包装脚本，而不只是 `ccache $(TARGET_CC)` 前缀。
#    冷编时 tools/ccache 会把 ccache_cc/ccache_cxx 装进 staging_dir/host/bin，
#    但「缓存命中 + 旧缓存缺文件」时这套脚本可能缺失 → Error 127。
#    检测 rules.mk 是否引用 ccache_cc，缺了就用系统 ccache 现场补建包装脚本。
if grep -q 'ccache_cc' rules.mk 2>/dev/null; then
  for wrapper in ccache_cc ccache_cxx; do
    [ -e "staging_dir/host/bin/$wrapper" ] && continue
    # 优先从源码树复制现成脚本（适配各版本的 NOCACHE 变量命名）
    if [ -f "tools/ccache/files/$wrapper" ]; then
      cp "tools/ccache/files/$wrapper" "staging_dir/host/bin/$wrapper"
      chmod +x "staging_dir/host/bin/$wrapper"
      echo "已从源码复制老式 ccache 包装脚本: $wrapper"
    else
      # 兜底：ccache_cc 用 TARGET_CC_NOCACHE，ccache_cxx 用 TARGET_CXX_NOCACHE
      case "$wrapper" in
        ccache_cxx) nocache='TARGET_CXX_NOCACHE' ;;
        *)          nocache='TARGET_CC_NOCACHE' ;;
      esac
      printf '#!/bin/sh\nexec ccache "${%s:-cc}" "$@"\n' "$nocache" \
        > "staging_dir/host/bin/$wrapper"
      chmod +x "staging_dir/host/bin/$wrapper"
      echo "已补建老式 ccache 包装脚本: $wrapper (via \$$nocache)"
    fi
  done
fi

# 4) 最终确认：仍不可用就彻底关掉，避免 rules.mk 的 TARGET_CC Error 127
if [ ! -x staging_dir/host/bin/ccache ]; then
  echo "::warning::ccache 二进制仍缺失，强制关闭"
  sed -i 's/^CONFIG_CCACHE=y/# CONFIG_CCACHE is not set/' .config
  echo "ccache: disabled (binary missing)" > "$REPORT_DIR/ccache-setup.txt"
  exit 0
fi

# 5) 限制缓存上限并落一份统计报告
#    5G 足够覆盖多轮 target 编译对象，同时给 Release 单资产 2GiB 留余量
staging_dir/host/bin/ccache -M 5G >/dev/null 2>&1 || true
{
  echo "ccache: enabled"
  staging_dir/host/bin/ccache --version 2>/dev/null | head -1
  echo "max size: 5G"
  staging_dir/host/bin/ccache -s 2>/dev/null | head -14
} | tee "$REPORT_DIR/ccache-setup.txt"

echo "✅ ccache 已启用：$("$PWD/staging_dir/host/bin/ccache" --version 2>/dev/null | head -1)"
exit 0
