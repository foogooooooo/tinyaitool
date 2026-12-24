#!/usr/bin/env bash
# 离屏截图：屏幕锁着也能用，看布局和文字（系统玻璃画不出来）。
# 用法：scripts/snapshot.sh <场景> <时刻,时刻…> <输出目录> [light|dark]
set -euo pipefail
cd "$(dirname "$0")/.."
# SKIP_BUILD=1 时不碰 SwiftPM，可以好几个场景同时跑
[[ "${SKIP_BUILD:-}" == "1" ]] || swift build -c release 2>&1 | grep -E 'error:|Build complete' || true
BIN=".build/release/TinyAITool"
DATA="$(mktemp -d)"
LAST="${2##*,}"
TINYAI_DEMO=1 TINYAI_DEMO_SCENE="$1" TINYAI_DEMO_THEME="${4:-light}" TINYAI_DATA_DIR="$DATA" \
  TINYAI_SNAPSHOT="$3" TINYAI_SNAPSHOT_AT="$2" TINYAI_DEMO_SECONDS="$(python3 -c "print($LAST + 0.6)")" \
  "$BIN"
rm -rf "$DATA"
