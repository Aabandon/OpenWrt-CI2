#!/usr/bin/env bash
# 初始化 runner 依赖：供 watch-retry.sh 包一层无输出超时重试
set -euo pipefail

sudo apt-get -yqq update
sudo apt-get -yqq autoremove --purge
sudo apt-get -yqq autoclean
sudo apt-get -yqq clean

sudo apt-get install -y --no-install-recommends \
  bc bison build-essential bzip2 ca-certificates ccache clang \
  cmake cpio curl device-tree-compiler dos2unix file flex \
  g++-multilib gawk gcc-multilib genisoimage gettext git jq \
  libbpf-dev libclang-dev libdw-dev libelf-dev libncurses-dev libssl-dev lld \
  llvm ninja-build patch perl pkgconf python3 python3-cryptography \
  python3-dev python3-packaging python3-pyelftools python3-setuptools qemu-utils rsync swig \
  unzip wget xz-utils zlib1g-dev zstd
