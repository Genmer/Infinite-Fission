# -*- coding: utf-8 -*-
"""电池 runner（R294 起用）——统一各批次散装跑法，供门禁 world.run 调用。

枚举 repo/tests 电池套件入口：tests/runner/test_*.gd 与 tests/qa_*.gd
（排除 *_cases.gd / *_body.gd / 下划线或 tmp 前缀），逐套件 godot console
headless 串行运行，单套件超时 420s。汇总行格式：
    [name] EXIT=<n> | <验收汇总/探针汇总 末行>
日志落 workspace/tools/_batt_latest/<name>.log（repo 之外，不进 git）。

对账（基线文件 repo/tools/battery_baseline.txt，--write-baseline 生成）：
  基线绿套件本次红 = REGRESSION（门禁红）
  基线外新套件红   = NEW_RED（门禁红）
  基线套件本次缺席 = MISSING（门禁红，防静默缩表）
基线缺失时自动按本次结果播种基线并放行（首跑自播种；正式门禁前主 Agent 已预跑）。

用法:
    python tools/battery_run.py [--write-baseline] [--only 子串]...
退出码: 0=对账全过；1=有红。
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
WORKSPACE = REPO.parent
GODOT = WORKSPACE / "tools" / "Godot_v4.3-stable_win64_console.exe"
LOG_DIR = WORKSPACE / "tools" / "_batt_latest"
BASELINE = REPO / "tools" / "battery_baseline.txt"
# 单套件超时：须 > play 套件内部硬帽 560s（qa_r255_play_* TIMEOUT_S——低于它则
# 随机构筑坦克局先撞 runner 帽变 124 假超时，R294 修环教训）
# R297：growth_bench 3 跑中位改造（3×180s T1 帽）后抬 600→900 防边距假超时
SUITE_TIMEOUT = 900

# 套件特殊参数（沿用 docs/qa/_r269_batt/battery.sh 既有口径）
SUITE_ARGS = {
    "qa_r228_diagfreeze": ["--", "compare=tests/qa_r228_diagfreeze_before_stripped.txt"],
}

_SUMMARY_RE = re.compile(r"(验收汇总|探针汇总)")
_RESULT_LINE_RE = re.compile(r"^\[(.+?)\] EXIT=(\d+)")


def enumerate_suites():
    """grep 派生套件清单，非手列。"""
    suites = {}
    for pat in ("tests/runner/test_*.gd", "tests/qa_*.gd"):
        for p in sorted(REPO.glob(pat)):
            rel = p.relative_to(REPO).as_posix()
            name = p.stem
            if name.startswith("_") or "tmp" in name.lower():
                continue
            if name.endswith("_cases") or name.endswith("_body"):
                continue
            suites[name] = rel
    return suites


def run_suite(name, rel):
    log_path = LOG_DIR / f"{name}.log"
    cmd = [str(GODOT), "--headless", "--path", str(REPO), "-s", rel]
    cmd += SUITE_ARGS.get(name, [])
    try:
        proc = subprocess.run(
            cmd, cwd=str(REPO), capture_output=True, timeout=SUITE_TIMEOUT
        )
        ec = proc.returncode
        out = (proc.stdout + b"\n" + proc.stderr).decode("utf-8", errors="replace")
    except subprocess.TimeoutExpired as exc:
        ec = 124
        out = (exc.stdout or b"") + (exc.stderr or b"")
        out = out.decode("utf-8", errors="replace") + f"\n[SUITE_TIMEOUT {SUITE_TIMEOUT}s]"
    log_path.write_text(out, encoding="utf-8", errors="replace")
    summaries = [ln for ln in out.splitlines() if _SUMMARY_RE.search(ln)]
    summary = summaries[-1].strip() if summaries else "(无汇总行)"
    return ec, summary


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--write-baseline", action="store_true")
    ap.add_argument("--only", action="append", default=[], help="套件名含子串才跑（可多次）")
    args = ap.parse_args()

    if not GODOT.exists():
        print(f"[battery] godot console exe 不存在: {GODOT}")
        return 1
    LOG_DIR.mkdir(parents=True, exist_ok=True)
    if not args.write_baseline:
        # 上一轮日志转 .prev（QA 对比基线 bench 读数用）；被占用的文件跳过
        for p in list(LOG_DIR.glob("*.log")) + [LOG_DIR / "_results.txt"]:
            try:
                if p.exists() and not p.name.endswith(".prev.log") and not p.name.endswith("_prev.txt"):
                    p.rename(p.with_name(p.stem + (".prev.log" if p.suffix == ".log" else "_prev.txt")))
            except OSError:
                pass

    suites = enumerate_suites()
    if args.only:
        suites = {n: r for n, r in suites.items() if any(s in n for s in args.only)}
    if not suites:
        print("[battery] 枚举结果为空——枚举模式或 tests 目录有变，需人工核对")
        return 1
    print(f"[battery] 套件数={len(suites)} log={LOG_DIR}")

    baseline = {}
    if BASELINE.exists():
        for ln in BASELINE.read_text(encoding="utf-8", errors="replace").splitlines():
            m = _RESULT_LINE_RE.match(ln.strip())
            if m:
                baseline[m.group(1)] = int(m.group(2))
        print(f"[battery] 基线条目={len(baseline)}")
    else:
        print("[battery] 基线缺失——本次结果将播种基线并放行")

    lines, regressions, new_reds, greens = [], [], [], 0
    for name, rel in suites.items():
        ec, summary = run_suite(name, rel)
        lines.append(f"[{name}] EXIT={ec} | {summary}")
        mark = "PASS" if ec == 0 else "FAIL"
        if ec == 0:
            greens += 1
        print(f"[battery] {mark} {name} EXIT={ec}")
        if ec != 0:
            if name in baseline and baseline[name] == 0:
                regressions.append(name)
            elif name not in baseline:
                new_reds.append(name)

    (LOG_DIR / "_results.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    print("\n".join(lines))
    # R299 MISSING 对账（防静默缩表）：仅全量跑（无 --only）对基线差集——--only 增量跑
    # 天然缺席基线套件，不对账；纯增量补丁，不触 regressions/new_reds 既有逻辑。
    missing = []
    if not args.only and baseline:
        missing = [n for n in baseline if n not in suites]
    print(
        f"BATTERY_SUMMARY total={len(suites)} green={greens} "
        f"regressions={len(regressions)} new_red={len(new_reds)} missing={len(missing)}"
    )
    if regressions:
        print("REGRESSION_SUITES " + ",".join(regressions))
    if new_reds:
        print("NEW_RED_SUITES " + ",".join(new_reds))
    if missing:
        print("MISSING_SUITES " + ",".join(missing))

    if args.write_baseline or not baseline:
        (REPO / "tools" / "battery_baseline.txt").write_text(
            "\n".join(lines) + "\n", encoding="utf-8"
        )
        print(f"[battery] 基线已写入 {BASELINE}")

    return 1 if (regressions or new_reds or missing) else 0


if __name__ == "__main__":
    sys.exit(main())
