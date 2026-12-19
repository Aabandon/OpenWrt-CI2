# OpenWRT-CI2

基于 GitHub Actions 的 OpenWrt / ImmortalWrt / Uboot 云编译方案：通用核心 + 每平台一个工作流 + 每平台一个配置文件，带**整体构建缓存**（host 工具 + 交叉编译器 + ccache）、Rust 交叉编译自动就绪和构建报告。

参考：[VIKINGYFY/OpenWRT-CI](https://github.com/VIKINGYFY/OpenWRT-CI)、[yhlh9982/Actions-OpenWrt-MT798X](https://github.com/yhlh9982/Actions-OpenWrt-MT798X)

## 平台

| 工作流 | 源码 | 设备 | 分支 |
| --- | --- | --- | --- |
| `op-an758x-pbs05` | [pbs05/ponwrt](https://github.com/pbs05/ponwrt) | Airoha AN7581 PON| `master` |
| `op-an758x-enceka` | [Enceka/ponwrt](https://github.com/Enceka/ponwrt) | Airoha AN7581 PON| `wifi/offload-fixes` |
| `op-rtl9617c-crysister` | [crysister/rtl9617c-immortalwrt](https://github.com/crysister/rtl9617c-immortalwrt) | Realtek RTL9617C| `master` |
| `op-zx279133-fxfall` | [fxfall/ZWRT](https://github.com/fxfall/ZWRT) | ZTE ZX279133/ZX279132 | `master` |
| `op-mt798x-hanwckf` | [hanwckf/immortalwrt-mt798x](https://github.com/hanwckf/immortalwrt-mt798x) | MediaTek MT798X系列 | `openwrt-21.02` |
| `op-mt798x-padavanonly` | [padavanonly/immortalwrt-mt798x-6.6](https://github.com/padavanonly/immortalwrt-mt798x-6.6) | MediaTek MT798X系列（6.6 内核） | `openwrt-24.10-6.6` |
| `op-mt798x-chasey` | [chasey-dev/immortalwrt-mt798x-rebase](https://github.com/chasey-dev/immortalwrt-mt798x-rebase) | MediaTek MT798X系列（6.12 内核） | `25.12` |
| `uboot-an758x-pbs05` | [pbs05/uboot-an758x](https://github.com/pbs05/uboot-an758x) | Airoha AN758X U-Boot | `main` |
| `uboot-rtl9617c-lyq1996` | [lyq1996/rtl9617c-uboot](https://github.com/lyq1996/rtl9617c-uboot) | Realtek RTL9617C U-Boot | `main` |
| `uboot-mt798x-yuzhii` | [Yuzhii0718/bl-mt798x-dhcpd](https://github.com/Yuzhii0718/bl-mt798x-dhcpd) | MediaTek MT798x U-Boot（DHCPd / failsafe Web UI） | `master` |

默认管理地址由各平台入口的 `OpenWrt_IP` 决定，主机名 `ImmortalWrt`，无密码。

## 优化点

- **整体构建缓存（二次编译加速）**：缓存 `staging_dir/host*`（host 工具）+ `staging_dir/tool*`（交叉编译器）+ `.ccache`（target 包编译对象）。核心的 `prepare` 会把 `build_dir/host` 的 `.built/.configured/.prepared` 戳镜像还原——**这是关键**：缺了这些戳，make 会重跑整条链、golang/rust 又自举一遍（+20~40 分钟）。
- **ccache 默认启用**：`setup-ccache.sh` 在编译前显式写入 `CONFIG_CCACHE=y`（源码默认常为 `not set`，不写的话 `.ccache` 一直是空的，二次编译省不下 target 包时间）。缺二进制会自动补装 tools/ccache，失败则软关闭不影响构建；上限 5G，统计落 `build-reports/ccache-setup.txt`。这是缓存能长到数百 MB、二次编译逼近 20 分钟的关键。
- **缓存 key = 平台标识 + 源码提交号**：按平台隔离缓存，各平台不会经 `restore-keys` 互相回退命中。源码没变就精确命中；提交变了靠 `restore-keys=前缀-` 回退命中上一代，只补编差异部分。工具链一编完立刻存 `-early` 缓存（防 350 分钟超时白编），固件编译完成后再存正式缓存（此时 `.ccache` 已非空）。
- **双通道备份**：actions/cache（快，7 天回收）+ `toolchain-cache` Release（永久），`Keep-Toolchain-Cache-Alive.yml` 每 5 天刷新访问时间保活。
- **Rust 交叉编译开箱即用**：`prepare-rust.sh` 从源码 `rust-values.mk` 推导 target 并安装到 runner，同时把 runner 现成 Rust 接入 staging_dir。
- **构建报告**：编译时写入 `BUILD_TIME_LOG`；失败也收集 `.config`、耗时 TSV、缓存体积/工具链版本报告，作为 Artifact 保留 7 天。
- **缓存轮转**：成功构建后只保留当前平台最近 2 代正式缓存 + 1 份 `-early`，避免 actions/cache 10G 配额被旧 key 占满。
- **Release 清理**：按 tag 平台前缀分组，每个平台各保留最近 2 个（含 U-Boot）；新增平台自动纳入，`toolchain-cache` 永不清理。

## 使用

- **编译**：Actions → 选平台工作流 → `Run workflow` → 选 `main` 分支 → 确认。
- **下载**：优先该平台的 Release，没有就看对应 Run 的 Artifacts。刷机前确认机型与分区。

## 目录

```
.github/workflows/
  OpenWrt-CORE.yml     通用编译核心（workflow_call）
  op-*.yml             平台入口，只传参
  Delete-tag-and-release.yml  手动清理旧 Release / 旧 Run
  Uboot-CORE.yml       通用 U-Boot 编译核心（一次编译全部机型）
  uboot-*.yml          U-Boot 平台入口
  Update-Uboot-Boards.yml  定时同步上游 U-Boot 机型名单
.github/scripts/
  prepare-rust.sh      按源码 rust-values.mk 推导 target、安装 runner target、接入 prebuilt Rust
  rust-prebuilt.mk     让 OpenWrt 直接软链 runner 的 cargo/rustc，跳过自举
  build-cache.sh       整体缓存助手：key / freeze / prepare / pack / unpack / status（二次编译加速核心）
  setup-ccache.sh      编译前启用 ccache，让 target 包编译对象跨构建复用
  collect-build-reports.sh  收集耗时、缓存和工具链报告（失败时也执行）
  prune-releases-by-platform.sh  按平台分组清理旧 Release/tag，并删对应 workflow run
Config/<TARGET>.txt    该平台全部配置（插件开关、机型取舍、defconfig 引用）
Config/uboot-*-boards.txt  U-Boot 机型名单
Patches/<平台>/*.sh|*.patch|*.diff  克隆源码后、feeds 前应用（*.sh 直接 bash 执行，按内容改不依赖行号；*.patch/*.diff 用 git apply / patch -p1）
ReplacementFiles/<平台>/<源码相对路径>  供 Settings.sh 覆盖源码（如 op-an758x-pbs05/package/emortal/autocore；.gitkeep 忽略）
Scripts/Settings.sh    feeds install 前：默认主题、IP、主机名、时区，并按平台覆盖文件
Scripts/Plugins.sh     feeds install 前：克隆 feeds 里没有的插件
Scripts/Renames.sh     产物重命名（默认未启用）
```

## 新增平台

1. 新建 `Config/<TARGET>.txt`：`<TARGET>` 沿用 `op-<平台>-<源码维护者>`（如 `op-zx279133-fxfall`）。写完整 `CONFIG_TARGET_*`，或用 `#!DEFCONFIG=configs/xxx.config` 引用源码自带配置；其余行追加插件 `=y`，后写覆盖先写。首行 `#平台名` 用于 Release 说明。
2. 复制一个平台 yml，改 `name` 和 `with:` 参数；核心 `OpenWrt-CORE.yml` 不用动。
3. 需要打补丁时，把 `*.sh` / `*.patch` / `*.diff` 放到 `Patches/<TARGET>/`，核心会在克隆源码后、feeds 更新前按文件名顺序应用：`*.sh` 直接 `bash` 执行（适合按内容查找替换，不依赖行号，源码漂移也不影响）；`*.patch` / `*.diff`（支持 `git diff` 或 `git format-patch` 输出）优先 `git apply`（支持二进制补丁），失败时回退 `patch -p1`；平台目录不存在或目录内没有补丁文件时均跳过。
4. 需要覆盖源码文件时，在 `ReplacementFiles/<TARGET>/` 下按源码内相对路径放同名文件，例如 `ReplacementFiles/op-an758x-pbs05/package/emortal/autocore/files/tempinfo` 对应源码的 `package/emortal/autocore/files/tempinfo`；`Settings.sh` 会在 feeds install 前复制过去。`.gitkeep` 只用于让空目录入库，不会覆盖到源码；平台目录不存在或目录内无覆盖文件时均跳过。
5. 有 feeds 里没有的插件，在 `Scripts/Plugins.sh` 加一条克隆；是否编译由 config 里的 `=y` 决定。

U-Boot 同理：复制一个 `uboot-*.yml`，改源码/分支/构建脚本/机型名单 txt 路径，核心 `Uboot-CORE.yml` 不用动。若源码的构建脚本传参方式或产物布局不同，用核心的可选输入适配：`UBOOT_BUILD_STYLE: env`（`BOARD=xxx ./build.sh`，默认 `arg`）、`UBOOT_OUTPUT_DIR: output`（产物平铺目录，默认 `output/<board>`）、`UBOOT_ARTIFACT_GLOB: 'fip-*.bin,bl2-*.img'`（产物匹配模式）、`UBOOT_EXTRA_PKGS: 'nodejs npm'`（额外 apt 依赖）。机型名单由 `Update-Uboot-Boards.yml` 每周同步上游，也可手动触发。AN758X 签名需在仓库 Secrets 配 `AIROHA_SIGN_KEY`（不配则跳过签名）。

## 自检

```bash
python -c "import yaml,sys;[yaml.safe_load(open(f,encoding='utf-8')) for f in sys.argv[1:]]" .github/workflows/*.yml
bash -n Scripts/*.sh .github/scripts/*.sh
```
