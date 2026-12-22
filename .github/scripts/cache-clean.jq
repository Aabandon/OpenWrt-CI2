# cache-clean.jq —— 从 gh cache list 的 JSON 挑出「该删的旧缓存」
#
# 用法：gh cache list -R <repo> --limit 200 --json id,key,createdAt > all.json
#       jq -r -f .github/scripts/cache-clean.jq all.json   → 每行 "<id>\t<key>"
#
# key 分类与分组：
#   工具链旧版  toolchain-v1-/v2-...        → 全部删（key 已作废，不会被新代码命中）
#   工具链 v3   toolchain-v3-<平台标识>-<16位hash>
#                                          → 同前缀保留最近 2 代（前缀回退需要上一代）
#   dl 缓存     dl-<target>-<branch>-<6位年周>
#                                          → 只留最新 1 代（新一代是旧一代超集）
#   其它 key（如 ponwrt-* 历史残留）         → 不碰
# =============================================================
[
  .[]
  | select(.key | test("^(toolchain-v[0-9]-|dl-)"))
  | . + {
      group: (
        if (.key | startswith("toolchain-v1-") or startswith("toolchain-v2-")) then
          "OLD-" + (.key | sub("^toolchain-v[12]-"; "") | sub("-[0-9a-f]{16}$"; ""))
        elif (.key | startswith("toolchain-v3-")) then
          # 正式 key 与 -early 早期缓存归同一组（各留最新，避免 early 无限累积）
          (.key | sub("-early$"; "") | sub("-[0-9a-f]{16}$"; ""))
        else
          (.key | sub("-[0-9]{6}$"; ""))
        end
      ),
      keep: (
        if (.key | test("^toolchain-v[12]-")) then 0
        # 旧格式 v3（无 host_fp 段，形如 toolchain-v3-<平台>-<16位hash>）：
        #   新 key 已改为 toolchain-v3-<平台>-<host_fp8>-<commit16>，
        #   旧格式缓存会被 restore-keys 前缀回退命中但戳名不匹配，
        #   留着只占配额，直接全删。
        elif (.key | test("^toolchain-v3-.*-[0-9a-f]{8}-[0-9a-f]{16}$")) then 2
        elif (.key | test("^toolchain-v3-.*-[0-9a-f]{16}$")) then 0
        elif (.key | startswith("toolchain-v3-")) then 2
        else 1
        end
      )
    }
]
| group_by(.group)
| map(
    (sort_by(.createdAt) | reverse) as $g
    | $g[($g[0].keep):]
  )
| flatten
| .[] | [.id, .key] | @tsv
