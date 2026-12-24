#!/usr/bin/env bash
# 录一个演示场景并拼成总览图。窗口压在所有窗口底下，不打扰正在用电脑的人。
# 用法：scripts/scene.sh <场景> <录几秒> <输出目录> [light|dark]
# 产物：<输出目录>/frames/*.png（2x，最高 120fps）、frames/times.txt、sheet.png（每 ~50ms 一格）
set -euo pipefail
cd "$(dirname "$0")/.."
SCENE="$1"; SECS="$2"; OUT="$3"; THEME="${4:-light}"
mkdir -p "$OUT" .build/tools
if [[ scripts/scene-recorder.swift -nt .build/tools/scene-recorder ]]; then
  swiftc -O scripts/scene-recorder.swift -o .build/tools/scene-recorder
fi
[[ "${SKIP_BUILD:-}" == "1" ]] || swift build -c release 2>&1 | grep -E 'error:|Build complete' || true
BIN="$(swift build -c release --show-bin-path)/TinyAITool"
DATA="$(mktemp -d)"
TINYAI_DEMO=1 TINYAI_DEMO_SCENE="$SCENE" TINYAI_DEMO_THEME="$THEME" TINYAI_DATA_DIR="$DATA" \
  TINYAI_DEMO_SECONDS="$(python3 -c "print($SECS + 1.5)")" "$BIN" &
PID=$!
.build/tools/scene-recorder "$PID" "$SECS" "$OUT/frames"
wait "$PID" 2>/dev/null || true
rm -rf "$DATA"
python3 - "$OUT" <<'PY'
import sys, subprocess, os, math
out = sys.argv[1]
rows = [l.split() for l in open(f"{out}/frames/times.txt")]
pick, nxt = [], 0.0
for n, t in rows:
    if float(t) >= nxt:
        pick.append(n); nxt = float(t) + float(os.environ.get("SHEET_STEP", "0.05"))
pick = pick[: int(os.environ.get("SHEET_MAX", "48"))]
lst = f"{out}/list.txt"
open(lst, "w").write("".join(f"file 'frames/{n}'\n" for n in pick))
cols = int(os.environ.get("SHEET_COLS", "8"))
subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "concat", "-i", lst, "-vf",
    f"scale={os.environ.get('SHEET_W', '240')}:-1,tile={cols}x{math.ceil(len(pick)/cols)}", "-frames:v", "1", f"{out}/sheet.png"], check=True)
ts = [float(t) for _, t in rows]
gaps = [b - a for a, b in zip(ts, ts[1:])]
print(f"sheet {len(pick)} 格，共 {len(rows)} 帧；帧间隔 >25ms 的有 {sum(g > .025 for g in gaps)} 处（静止画面不产生新帧，属正常）")
PY
