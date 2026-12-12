#!/usr/bin/env bash
# =============================================================
# build-cache.sh —— 整体构建缓存助手（参考 qwe-qaq/Actions-OpenWrt-AN758X）
#
# 缓存对象（与 workflow 的 with.path 逐字一致）：
#   staging_dir/host*    host + hostpkg（ccache / go / rust 软链在这）
#   staging_dir/tool*    交叉编译器
#   .ccache              target 包编译对象缓存
#
# 关键机制：build_dir/host 里的 .built/.configured/.prepared 戳【不在】缓存
# 路径里，恢复后 installed 戳在但 built 戳没了 → make 认为没编过 →
# installed←built←configured←prepared 整条链重做。把这些空戳镜像到
# staging_dir/host/.builddir-stamps（在缓存路径内），恢复时还原即可跳过。
#
# 子命令：
#   key <dir>          算 CACHE_PREFIX / CACHE_KEY（写 GITHUB_OUTPUT）
#   freeze <dir>       工具链编完后冻结 build_dir host 戳
#   prepare <dir>      缓存恢复后还原戳、刷新非 target stamp、自检
#   pack <dir> <file>  打包缓存（Release 备份通道，与 with.path 一致）
#   unpack <dir> <file> 解开 Release 备份
#   status <dir>       体积与工具链版本报告（写 $REPORT_DIR）
#
# 环境变量：CACHE_BOARD / CACHE_SUBTARGET / CACHE_SOURCE / CACHE_BRANCH /
#           CACHE_EXACT / GITHUB_OUTPUT / GITHUB_ENV / REPORT_DIR
# =============================================================

set -u

CMD="${1:-}"
OW="${2:-$PWD}"

out() {
  echo "$1"
  [ -n "${GITHUB_OUTPUT:-}" ] && echo "$1" >> "$GITHUB_OUTPUT"
  return 0
}
env_out() {
  [ -n "${GITHUB_ENV:-}" ] && echo "$1" >> "$GITHUB_ENV"
  return 0
}

slug() { printf '%s' "${1:-unknown}" | tr -c 'A-Za-z0-9._-' '-'; }

HOST_STAMP_MIRROR="staging_dir/host/.builddir-stamps"

# ---------------------------------------------------------------
# key —— 平台标识 + 上游提交号（16 位十六进制，兼容 cache-clean.jq 分组正则）
#   ★ 前缀直接用 CI 平台标识（op-an758x-pbs05 / op-rtl9617c-crysister）：
#     一个标识唯一对应「源码 + 分支 + Config」，天然隔离缓存线。
#     旧的 board/subtarget 方案会让 pbs05 与 enceka（同为 airoha/an7581）
#     经 restore-keys 互相回退命中，误判「非精确命中」而重编工具链。
#   刻意不把 .config / 插件脚本算进 key：那些只影响 target 侧，
#   算进去会让缓存退化成「指纹一变就全量重编」。
# ---------------------------------------------------------------
cmd_key() {
  cd "$OW" || { echo "::error::无法进入 $OW"; exit 1; }

  local commit prefix key target
  commit=$(git rev-parse HEAD 2>/dev/null | cut -c1-16) || commit=unknown
  target=${CACHE_TARGET:-}
  if [ -z "$target" ]; then
    # 兼容旧调用方：未传平台标识时退回 board/subtarget 组合
    target="$(slug "${CACHE_BOARD:-unknown}")-$(slug "${CACHE_SUBTARGET:-generic}")"
  fi
  prefix="toolchain-v3-$(slug "$target")"
  # 用提交号代替原来的 Makefile 哈希：源码没变时 key 不变，
  # 提交变了靠 restore-keys=prefix- 回退命中上一代再补编。
  #
  # ★ host 配置指纹：tools_compile 戳的文件名由 tools-y 决定，而 tools-y 受
  #   CONFIG_CCACHE / CONFIG_USE_RUST_* / CONFIG_SDK 等符号影响（例如
  #   CONFIG_CCACHE=y 会往 tools-y 加 ccache+xxhash，戳名随之改变）。
  #   若这些符号变了而 key 不变，会「精确命中」了一个戳名不匹配的缓存 →
  #   make 判定 tools 过期，重编全部工具链（实测 +26 分钟）。
  #   把这些符号的哈希放进 key（放在 commit 前，保持末尾仍是 16 位 hash，
  #   兼容 cache-clean.jq 的分组正则），让 host 配置变化直接换一代缓存。
  local host_fp
  host_fp="$(grep -E '^CONFIG_(CCACHE|SDK|USE_RUST_TOOLCHAIN|USE_RUST_BUILD|USE_RUST_PREBUILT|USE_RUST_HOST|RUST_TOOLCHAIN_HOST_PATH|RUST_SCCACHE|USE_LLVM_BUILD|USE_CBINDGEN|USE_CORROSION|BUILD_BINDGEN)=' .config 2>/dev/null \
    | sort | md5sum | cut -c1-8)"
  [ -n "$host_fp" ] || host_fp="none"
  key="${prefix}-${host_fp}-${commit}"

  out "commit=$commit"
  out "prefix=$prefix"
  out "key=$key"
  env_out "CACHE_PREFIX=$prefix"
  env_out "CACHE_KEY=$key"

  echo "========================================"
  echo "平台    : ${CACHE_TARGET:-?}"
  echo "提交    : $commit"
  echo "前缀    : $prefix"
  echo "本次 key: $key"
  echo "========================================"
}

# ---------------------------------------------------------------
# freeze —— 把 build_dir 的 host 戳镜像进缓存路径
#   只在 staging_dir/host/.builddir-stamps 留 0 字节空文件，
#   不把 13GB 的 build_dir 整个塞进缓存。
# ---------------------------------------------------------------
cmd_freeze() {
  cd "$OW" || { echo "::error::无法进入 $OW"; exit 1; }

  rm -rf "$HOST_STAMP_MIRROR"
  mkdir -p "$HOST_STAMP_MIRROR"

  local n=0 rel
  while IFS= read -r -d '' f; do
    rel="${f#./}"
    mkdir -p "$HOST_STAMP_MIRROR/$(dirname "$rel")"
    cp -a "$f" "$HOST_STAMP_MIRROR/$rel" 2>/dev/null || continue
    n=$((n + 1))
  done < <(find build_dir/host build_dir/hostpkg -maxdepth 2 -type f \
             \( -name '.prepared*' -o -name '.configured' -o -name '.built' \) \
             -print0 2>/dev/null)

  echo "已冻结 build_dir host 戳 $n 个（$(du -sh "$HOST_STAMP_MIRROR" 2>/dev/null | cut -f1)）"
  [ "$n" -gt 0 ] || echo "::warning::一个 host 戳都没找到，下一轮仍可能重跑 host 包"
}

thaw_host_stamps() {
  [ -d "$HOST_STAMP_MIRROR" ] || { echo "缓存里没有 host 戳镜像（旧缓存正常）"; return 0; }

  local n=0 rel
  while IFS= read -r -d '' f; do
    rel="${f#./}"
    mkdir -p "$(dirname "$rel")"
    cp -a "$HOST_STAMP_MIRROR/$rel" "$rel" 2>/dev/null || continue
    n=$((n + 1))
  done < <(cd "$HOST_STAMP_MIRROR" && find . -type f -print0)
  echo "已还原 build_dir host 戳 $n 个 —— host 包会跳过整条链"
}

# ---------------------------------------------------------------
# prepare —— 缓存恢复后的「让 make 认账」
#   范围只到非 target：target-* 的 stamp 是固件包安装标记，碰了会让
#   target 侧包不重编（源码树每轮都可能是新的）。
# ---------------------------------------------------------------
cmd_prepare() {
  cd "$OW" || { echo "::error::无法进入 $OW"; exit 1; }

  # 顺序不能反：还原的戳要保持旧 mtime，installed 刷成现在，
  # 这样 installed 比 built 新，make 不会重跑 install。
  thaw_host_stamps

  local nstamp=0 d
  while IFS= read -r d; do
    [ -d "$d" ] || continue
    find "$d" -type f -exec touch {} + 2>/dev/null || true
    nstamp=$(( nstamp + $(find "$d" -type f 2>/dev/null | wc -l) ))
  done <<< "$(find staging_dir -type d -name stamp -not -path '*target*' 2>/dev/null)"

  # 绝对不要 touch tools/stamp-compile / toolchain/stamp-compile：
  # 它们是 make 变量不是文件，造同名空文件会被 timestamp.pl 判定源码更新，
  # 导致每轮都重跑 tools/toolchain（实测 +26 分钟）。
  if [ "${CACHE_EXACT:-false}" = "true" ]; then
    echo "精确命中：保留 tools / toolchain 的 compile 戳"
  else
    rm -f staging_dir/host/stamp/.tools_compile* 2>/dev/null || true
    for d in staging_dir/toolchain-*/stamp; do
      [ -d "$d" ] || continue
      rm -f "$d"/.toolchain_compile 2>/dev/null || true
    done
    echo "非精确命中：清掉 tools / toolchain compile 戳，本轮补编（ccache 会加速）"
  fi

  mkdir -p tmp && echo "1" > tmp/.build
  find staging_dir -maxdepth 1 -type d -exec touch {} + 2>/dev/null || true
  echo "已刷新非 target stamp: $nstamp 个；已写入 tmp/.build"

  host_self_check
}

host_self_check() {
  local go_hit rustc_hit cargo_hit ccache_hit
  go_hit=$(find staging_dir -path '*/bin/go'    \( -type f -o -type l \) 2>/dev/null | head -1)
  rustc_hit=$(find staging_dir -path '*/bin/rustc' \( -type f -o -type l \) 2>/dev/null | head -1)
  cargo_hit=$(find staging_dir -path '*/bin/cargo' \( -type f -o -type l \) 2>/dev/null | head -1)
  ccache_hit=$(find staging_dir -path '*/bin/ccache' \( -type f -o -type l \) 2>/dev/null | head -1)

  echo "=== host 工具自检 ==="
  probe_bin() {
    local name="$1" p="$2"
    if [ -z "$p" ]; then echo "  $name : 不存在"; return 0; fi
    if [ -L "$p" ] && [ ! -e "$p" ]; then
      echo "  $name : 悬空符号链接 -> $(readlink "$p")"
    elif [ -L "$p" ]; then
      echo "  $name : 符号链接 -> $(readlink "$p")"
    else
      echo "  $name : 真实文件 $p"
    fi
  }
  probe_bin gcc   "$([ -x staging_dir/host/bin/gcc ] && echo staging_dir/host/bin/gcc)"
  probe_bin go    "$go_hit"
  probe_bin rustc "$rustc_hit"
  probe_bin cargo "$cargo_hit"
  probe_bin ccache "$ccache_hit"

  local nbuilt ninst
  nbuilt=$(find build_dir/host build_dir/hostpkg -maxdepth 2 -type f -name '.built' 2>/dev/null | wc -l)
  ninst=$(find staging_dir/host/stamp staging_dir/hostpkg/stamp -maxdepth 1 -type f -name '*_installed' 2>/dev/null | wc -l)
  echo "  host 戳: installed=$ninst（staging_dir）  built=$nbuilt（build_dir）"
  if [ "$ninst" -gt 0 ] && [ "$nbuilt" -eq 0 ]; then
    echo "::warning::host 包只有 installed 戳、build_dir 的 built 戳为 0 —— make 会重跑整条链"
  elif [ "$nbuilt" -gt 0 ]; then
    echo "✅ build_dir 的 built 戳齐全，host 包会跳过自举"
  fi
  [ -x staging_dir/host/bin/gcc ] || \
    echo "::warning::缓存缺 staging_dir/host/bin/gcc，本次会补编 host 工具链"
}

# ---------------------------------------------------------------
# pack —— 打包缓存（Release 备份通道）
#   ★ 清单与 workflow 的 with.path 逐字一致，哪边先命中都算数；
#     用相对路径打包，不把 workspace 绝对路径腌进 tar。
# ---------------------------------------------------------------
cmd_pack() {
  local out="${1:-}"
  cd "$OW" || { echo "::error::无法进入 $OW"; exit 1; }
  [ -n "$out" ] || { echo "::error::用法: $0 pack <dir> <outfile>"; exit 1; }

  mkdir -p .ccache
  local list; list=$(mktemp)
  {
    echo ".ccache"
    ls -d staging_dir/host staging_dir/hostpkg staging_dir/toolchain* 2>/dev/null
  } > "$list"

  echo "打包清单："
  sed 's/^/  /' "$list"
  mkdir -p "$(dirname "$out")"
  rm -f "$out"
  if tar -I zstdmt -cf "$out" -T "$list" 2>/dev/null \
     || tar -I zstd -cf "$out" -T "$list" 2>/dev/null \
     || tar -cf "$out" -T "$list"; then
    ls -lh "$out"
    rm -f "$list"
    return 0
  fi
  echo "::warning::打包失败"
  rm -f "$out" "$list"
  return 1
}

# ---------------------------------------------------------------
# unpack —— 解开 Release 备份（路径与 with.path 一致）
# ---------------------------------------------------------------
cmd_unpack() {
  local in="${1:-}"
  cd "$OW" || { echo "::error::无法进入 $OW"; exit 1; }
  [ -f "$in" ] || { echo "::warning::$in 不存在"; exit 1; }

  if tar -I unzstd -xf "$in" 2>/dev/null \
     || tar -I zstd -xf "$in" 2>/dev/null \
     || tar -xf "$in"; then
    echo "unpacked=true"
  else
    echo "::warning::解压失败"
    exit 1
  fi
}

# ---------------------------------------------------------------
# status —— 体积与版本报告
# ---------------------------------------------------------------
cmd_status() {
  cd "$OW" || { echo "::warning::无法进入 $OW"; exit 0; }
  local dir="${REPORT_DIR:-/tmp}"
  mkdir -p "$dir"

  {
    echo "=== 缓存体积 ==="
    for d in staging_dir/host staging_dir/hostpkg staging_dir/toolchain* .ccache; do
      [ -e "$d" ] || continue
      printf '%-46s %s\n' "$d" "$(du -sh "$d" 2>/dev/null | cut -f1)"
    done
    echo ""
    echo "=== 版本 ==="
    [ -x staging_dir/host/bin/gcc ] && echo "gcc  : $(staging_dir/host/bin/gcc --version 2>&1 | head -1)"
    probe=$(find staging_dir -path '*/bin/rustc' \( -type f -o -type l \) 2>/dev/null | head -1)
    [ -n "$probe" ] && echo "rust : $($probe --version 2>&1 | head -1)"
    probe=$(find staging_dir -path '*/bin/cargo' \( -type f -o -type l \) 2>/dev/null | head -1)
    [ -n "$probe" ] && echo "cargo: $($probe --version 2>&1 | head -1)"
    echo ""
    echo "=== build_dir（不在缓存里） ==="
    echo ".built 戳: $(find build_dir/host build_dir/hostpkg -maxdepth 2 -type f -name '.built' 2>/dev/null | wc -l) 个"
    echo "戳镜像   : $([ -d "$HOST_STAMP_MIRROR" ] && echo "$(find "$HOST_STAMP_MIRROR" -type f 2>/dev/null | wc -l) 个" || echo 无)"
    echo ""
    echo "=== 提交 ==="
    git rev-parse HEAD 2>/dev/null || echo "（非 git 仓库）"
  } | tee "$dir/build-cache.txt"
}

case "$CMD" in
  key)      cmd_key ;;
  freeze)   cmd_freeze ;;
  prepare)  cmd_prepare ;;
  pack)     cmd_pack   "${3:-}" ;;
  unpack)   cmd_unpack "${3:-}" ;;
  status)   cmd_status ;;
  *)
    echo "用法: $0 {key|freeze|prepare|pack|unpack|status} <openwrt_dir> [file]" >&2
    exit 1
    ;;
esac
