#!/usr/bin/env bash
set -euo pipefail

BIN="$1"
SHIFT=1

# 绑定到 CPU0，减少调度波动（2C 环境尤其重要）
PIN="taskset -c 0"

# 重复次数（建议 10~30；程序要足够“跑得久”）
REPEAT="${REPEAT:-15}"

# 输出 CSV，方便导入表格
OUT="${OUT:-out/logs/$(basename "$BIN").perf.csv}"
mkdir -p "$(dirname "$OUT")"

$PIN perf stat -r "$REPEAT" \
  -e task-clock,cycles,instructions,branch-misses,branch-loads,branch-load-misses,cache-references,cache-misses \
  -x, -- \
  "$BIN" "${@:2}" 2> "$OUT"

echo "Saved: $OUT"