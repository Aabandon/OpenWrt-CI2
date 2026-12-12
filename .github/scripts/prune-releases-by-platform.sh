#!/bin/bash
# SPDX-License-Identifier: MIT
# 按 tag 平台前缀（第一个 _ 之前）分组清理旧 Release：每组只保留最近 N 个，新平台自动纳入。
# 删除每个旧 Release/tag 时，顺便删除生成它的那条 workflow run（按构建时间窗口关联）。
set -euo pipefail

KEEP="${1:-2}"
REPO="${GH_REPO:-$GITHUB_REPOSITORY}"
DRY_RUN="${DRY_RUN:-false}"
WINDOW="${WINDOW:-600}"

LIST="$(mktemp)"
DEL="$(mktemp)"
RUNS_CACHE="$(mktemp -d)"
trap 'rm -f "$LIST" "$DEL"; rm -rf "$RUNS_CACHE"' EXIT

# 列出全部 Release，toolchain-cache 这类无平台前缀的不参与清理
gh release list --repo "$REPO" --limit 1000 --json tagName,createdAt > "$LIST"

# 按平台分组，每组按创建时间倒序保留前 KEEP 个，其余列入删除
jq -r --argjson keep "$KEEP" '
  map(select((.tagName | contains("_")) and (.tagName | startswith("toolchain") | not)))
  | group_by(.tagName | split("_")[0])
  | .[]
  | sort_by(.createdAt) | reverse | .[$keep:]
  | .[].tagName
' "$LIST" > "$DEL"

# 取某个平台 workflow 的已完成 run 列表（缓存，避免同一平台重复拉）
get_runs() {
  local workflow="$1"
  local cache="$RUNS_CACHE/$workflow.json"
  [ -f "$cache" ] || gh run list --repo "$REPO" --workflow "$workflow" --limit 100 \
    --json databaseId,createdAt,status > "$cache" 2>/dev/null || : > "$cache"
  printf '%s' "$cache"
}

# 从 tag 末尾解析构建时间 -> UTC epoch（北京时间减 8 小时）。
# 兼容两种格式：OpenWrt 的 YY.MM.DD_HH.MM.SS 和 Uboot 的 YY.MM.DD_HH.MM。
tag_build_epoch() {
  local tag="$1" dp d t yy mm dd hh min ss u
  dp="$(printf '%s\n' "$tag" | grep -oE '[0-9]{2}\.[0-9]{2}\.[0-9]{2}_[0-9]{2}\.[0-9]{2}(\.[0-9]{2})?$' || true)"
  [ -n "$dp" ] || return 1
  d="$(printf '%s' "$dp" | cut -d_ -f1 | tr '.' ' ')"
  t="$(printf '%s' "$dp" | cut -d_ -f2 | tr '.' ' ')"
  read -r yy mm dd <<EOF
$d
EOF
  ss=0
  read -r hh min ss <<EOF
$t
EOF
  [ -n "$ss" ] || ss=0
  u="$(date -u -d "20${yy}-${mm}-${dd} ${hh}:${min}:${ss} UTC" +%s 2>/dev/null || true)"
  [ -n "$u" ] || return 1
  echo $(( u - 28800 ))
}

# 删除旧 Release 及其 tag，并删对应的 workflow run；DRY_RUN=true 只预览
while IFS= read -r tag; do
  [ -z "$tag" ] && continue

  if [ "$DRY_RUN" = "true" ]; then
    echo "[dry-run] 将删除旧 Release/tag: $tag"
  else
    echo "删除旧 Release/tag: $tag"
    gh release delete "$tag" --repo "$REPO" --yes \
      || echo "warning: 无法删除 Release $tag"
    gh api --silent -X DELETE "repos/$REPO/git/refs/tags/$tag" \
      || echo "warning: 无法删除 tag $tag"
  fi

  # ---- 找并删除对应的 workflow run ----
  TARGET="${tag%%_*}"                       # 平台 = 第一个下划线之前
  BUILD_EPOCH="$(tag_build_epoch "$tag" || true)"
  if [ -z "$BUILD_EPOCH" ]; then
    echo "  -> tag 无构建时间，跳过 run 关联: $tag"
    continue
  fi

  RUNS_JSON="$(get_runs "${TARGET}.yml")"
  if [ ! -s "$RUNS_JSON" ]; then
    echo "  -> 无 ${TARGET}.yml 运行记录，跳过 run 关联"
    continue
  fi

  # 取 createdAt 与构建时间最接近、且在窗口内的已完成 run
  BEST="$(jq -r --argjson be "$BUILD_EPOCH" --argjson win "$WINDOW" '
    map(select(.status == "completed"))
    | map(. + {epoch: (.createdAt | fromdateiso8601)})
    | map(. + {diff: ((.epoch - $be) | if . < 0 then - . else . end)})
    | map(select(.diff <= $win))
    | sort_by(.diff)
    | .[0] // empty
    | "\(.databaseId)\t\(.diff)"
  ' "$RUNS_JSON")"

  if [ -z "$BEST" ]; then
    echo "  -> ${WINDOW}s 内无匹配 run，跳过: $tag"
    continue
  fi

  RUN_ID="$(printf '%s' "$BEST" | cut -f1)"
  RUN_DIFF="$(printf '%s' "$BEST" | cut -f2)"
  if [ "$DRY_RUN" = "true" ]; then
    echo "  [dry-run] 将删除对应 workflow run: #$RUN_ID (时间差 ${RUN_DIFF}s)"
  else
    echo "  -> 删除对应 workflow run: #$RUN_ID (时间差 ${RUN_DIFF}s)"
    gh run delete "$RUN_ID" --repo "$REPO" \
      || echo "  warning: 无法删除 run $RUN_ID"
  fi
done < "$DEL"
