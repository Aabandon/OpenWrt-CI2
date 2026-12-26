#!/usr/bin/env bash
# 禁用天邑 TYFZA1 的 FTTR 下行光与 CANE FPGA。
# 上游 master 已将 target/linux/rtl9617c 改名为 target/linux/taurus，
# 这里按文本内容定位并替换，不依赖行号或固定目录名，且可重复执行。
set -euo pipefail

DTS=""
for d in target/linux/taurus/dts target/linux/rtl9617c/dts; do
  f="$d/rtl9617c-tianyi-tyfza1-2p5g.dts"
  if [ -f "$f" ]; then
    DTS="$f"
    break
  fi
done

if [ -z "$DTS" ]; then
  echo "::error::找不到 TYFZA1 DTS（target/linux/{taurus,rtl9617c}/dts/rtl9617c-tianyi-tyfza1-2p5g.dts）"
  exit 1
fi

python3 - "$DTS" <<'PY'
import sys

path = sys.argv[1]
with open(path, encoding="utf-8") as f:
    s = f.read()

orig = s

def patch_once(old, new, name):
    global s
    if new in s:
        return
    assert s.count(old) == 1, f"{name} 未唯一匹配"
    s = s.replace(old, new)

# 1. 关闭 fttr0 下行网口
old = '\t\tport@6 {\n\t\t\treg = <6>;\n\t\t\tlabel = "fttr0";\n\t\t\tphy-mode = "2500base-x";\n\t\t\tphys = <&serdes_p6>;\n'
new = old + '\t\t\t/* FTTR unused: disable fttr0 downstream port */\n\t\t\tstatus = "disabled";\n'
patch_once(old, new, "port@6 (fttr0)")

# 2. 关闭 serdes_p6 PHY（同时不再按 CANE FPGA 模式配置 P6）
old = '&serdes_p6 {\n\trealtek,sds-cane-fpga;\n};\n'
new = '&serdes_p6 {\n\t/* FTTR unused: disable SDS P6 PHY (CANE FPGA downstream optical) */\n\tstatus = "disabled";\n};\n'
patch_once(old, new, "&serdes_p6")

# 3. 关闭 CANE FPGA（不加载 bitstream、不拉使能 GPIO）
old = '&soc {\n\tcane_fpga: cane-fpga@4f4329600 {\n'
new = old + '\t\t/* FTTR unused: disable CANE FPGA bitstream load (load/heat) */\n\t\tstatus = "disabled";\n'
patch_once(old, new, "cane_fpga")

if s != orig:
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write(s)
    print(f"[TYFZA1] 已禁用 fttr0 / serdes_p6 / cane_fpga: {path}")
else:
    print(f"[TYFZA1] 已是禁用状态，无需修改: {path}")
PY
