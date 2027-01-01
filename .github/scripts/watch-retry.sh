#!/usr/bin/env bash
# 看门狗重试：命令超过 IDLE 秒没有任何输出就判定卡住，终止进程组后重试。
# 用法：watch-retry.sh --idle 180 --retries 2 --label "apt" [--cleanup-apt] [--on-retry CMD] -- COMMAND...
set -uo pipefail
# 关闭 job control，保证 setsid 直接 exec 到目标命令，$! 就是进程组 leader
set +m

IDLE=180
RETRIES=2
LABEL="command"
CLEANUP_APT=0
ON_RETRY=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --idle)       IDLE="$2"; shift 2 ;;
    --retries)    RETRIES="$2"; shift 2 ;;
    --label)      LABEL="$2"; shift 2 ;;
    --cleanup-apt) CLEANUP_APT=1; shift ;;
    --on-retry)   ON_RETRY="$2"; shift 2 ;;
    --)           shift; break ;;
    *)            echo "::error::watch-retry: 未知参数 $1" >&2; exit 2 ;;
  esac
done

[ "$#" -gt 0 ] || { echo "::error::watch-retry: 缺少要执行的命令" >&2; exit 2; }

cleanup_apt() {
  echo "::warning::[watch-retry] 清理 apt/dpkg 残留状态" >&2
  sudo dpkg --configure -a >/dev/null 2>&1 || true
  sudo rm -f /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock \
             /var/cache/apt/archives/lock >/dev/null 2>&1 || true
}

run_once() {
  local tmp log stuck pid wpid rc last_size cur_size last_mtime now
  tmp="$(mktemp -d)"
  log="$tmp/out.log"
  stuck="$tmp/stuck"
  : > "$log"
  rc=0

  if command -v setsid >/dev/null 2>&1; then
    setsid "$@" >"$log" 2>&1 &
  else
    "$@" >"$log" 2>&1 &
  fi
  pid=$!

  (
    last_size=0
    while kill -0 "$pid" 2>/dev/null; do
      sleep 5
      cur_size="$(stat -c %s "$log" 2>/dev/null || echo 0)"
      if [ "$cur_size" -gt "$last_size" ]; then
        tail -c "+$((last_size + 1))" "$log"
        last_size="$cur_size"
      fi
      now="$(date +%s)"
      last_mtime="$(stat -c %Y "$log" 2>/dev/null || echo "$now")"
      if [ "$((now - last_mtime))" -ge "$IDLE" ]; then
        kill -0 "$pid" 2>/dev/null || break
        echo "::warning::[watch-retry] $LABEL 连续 ${IDLE}s 无输出，判定卡住，终止并重试" >&2
        : > "$stuck"
        if command -v setsid >/dev/null 2>&1; then
          kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
          sleep 5
          kill -KILL -- "-$pid" 2>/dev/null || true
        else
          kill -TERM "$pid" 2>/dev/null || true
          sleep 5
          kill -KILL "$pid" 2>/dev/null || true
        fi
        break
      fi
    done
    cur_size="$(stat -c %s "$log" 2>/dev/null || echo 0)"
    if [ "$cur_size" -gt "$last_size" ]; then
      tail -c "+$((last_size + 1))" "$log"
    fi
  ) &
  wpid=$!

  wait "$pid" || rc=$?
  # 等看门狗把最后一段日志打印完（最多一个 sleep 周期）再收尾
  wait "$wpid" 2>/dev/null || true

  if [ "$rc" -ne 0 ] && [ -f "$stuck" ]; then
    rc=124
  fi
  rm -rf "$tmp"
  return "$rc"
}

attempt=1
while [ "$attempt" -le "$RETRIES" ]; do
  echo "::group::[watch-retry] $LABEL 第 $attempt/$RETRIES 次" >&2
  if run_once "$@"; then
    echo "::endgroup::" >&2
    exit 0
  fi
  echo "::endgroup::" >&2
  if [ "$attempt" -eq "$RETRIES" ]; then
    echo "::error::[watch-retry] $LABEL 重试 $RETRIES 次仍失败/卡住" >&2
    exit 1
  fi
  echo "::warning::[watch-retry] $LABEL 本轮失败，准备第 $((attempt + 1)) 次" >&2
  [ "$CLEANUP_APT" = "1" ] && cleanup_apt
  if [ -n "$ON_RETRY" ]; then
    bash -c "$ON_RETRY" || true
  fi
  sleep 3
  attempt=$((attempt + 1))
done
