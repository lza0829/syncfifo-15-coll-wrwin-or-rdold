"""Multi-goal gate: wave sim pass AND synth latch-free AND scoreboard/lamps agree."""

from __future__ import annotations

import subprocess
from pathlib import Path
from typing import List

from harness import coll_parse, level_table, synth_parse, wave_parse

ROOT = Path(__file__).resolve().parents[1]
RUNS = ROOT / "data" / "runs"


def _run(script: str) -> tuple[bool, str]:
    path = ROOT / "scripts" / script
    RUNS.mkdir(parents=True, exist_ok=True)
    proc = subprocess.run(
        ["sh", str(path)],
        cwd=str(ROOT),
        capture_output=True,
        text=True,
        timeout=180,
    )
    text = ((proc.stdout or "") + "\n" + (proc.stderr or "")).strip()
    return proc.returncode == 0, text


def run_simulation(words: dict | None = None) -> dict:
    ok, log = _run("run_sim.sh")
    # Fresh snapshot after the run; a caller-supplied snapshot is only
    # an override for views built from an already-played run.
    fresh = coll_parse.collision_words()
    words = fresh if words is None else words
    pin_line = coll_parse.pin_text(words)
    lines = [ln for ln in log.splitlines() if ln.strip()][-14:]
    if pin_line not in lines:
        lines = lines[-13:] + [pin_line]
    return {
        "title": "波形节选",
        "summary": "六组激励、水位刻度与冲突拍均已通过" if ok else "波形节选未通过",
        "lines": lines or ["（无输出）"],
        "table": {
            "headers": ["项", "结果"],
            "rows": [
                ["主激励", "通过" if ok else "失败"],
                ["水位刻度激励", "通过" if ok else "失败"],
                ["同址冲突拍", "通过" if words["ok"] else "未通过"],
                ["标记", wave_parse.sim_banner()],
            ],
        },
        "ok": ok,
        "log": log,
    }


def run_synth() -> dict:
    ok, log = _run("run_synth.sh")
    status = synth_parse.synth_status()
    # Prefer live log when just ran
    latch_hit = synth_parse.latch_hit(log) if log else status["latch_hit"]
    ok = ok and (not latch_hit) and ("SYNTH_PASS" in log)
    lines = [ln for ln in log.splitlines() if ln.strip()][-12:] or status["lines"]
    return {
        "title": "综合体检",
        "summary": "未发现锁存器痕迹" if ok else "综合体检未通过",
        "lines": lines or ["（无输出）"],
        "table": {
            "headers": ["项", "结果"],
            "rows": [
                ["综合脚本", "通过" if ok else "失败"],
                ["锁存器痕迹", "有" if latch_hit else "无"],
            ],
        },
        "ok": ok,
        "log": log,
    }


def scoreboard_view(words: dict | None = None) -> dict:
    rows = wave_parse.scenario_rows()
    if words is None:
        words = coll_parse.collision_words()
    queue = wave_parse.queue_rows()
    ok = (all(r[2] == "过" for r in rows) if rows else False) and words["ok"]
    banner = wave_parse.sim_banner()
    pin_line = coll_parse.pin_text(words)
    return {
        "title": "读写对拍",
        "summary": "激励与期望队列对齐，冲突拍两档字面相反" if ok else "尚未通过对拍（请先跑波形节选）",
        "lines": [
            "对拍内容覆盖顺序灌排、交替读写、空读满写、中途复位、阈值灯位与同拍读写。",
            f"最近仿真标记：{banner}",
            pin_line,
            f"冲突拍覆盖水位 {len(words['levels_rd_old'])} 档；翻面后甲读口对调，乙异址对拍不被动。",
        ],
        "table": {
            "headers": ["序号", "用例", "状态"],
            "rows": rows
            + [
                [str(len(rows) + i + 1), f"{q[0]}·甲乙异址对拍", q[2]]
                for i, q in enumerate(queue)
            ],
        },
        "ok": ok,
    }


def flags_view() -> dict:
    ok = level_table.marks_ok()
    return {
        "title": "满空灯位",
        "summary": "满/空/将满/将空与水位自洽" if ok else "灯位尚未由仿真确认",
        "lines": [
            "满灯：水位到顶时应亮，不能再写入。",
            "空灯：水位归零时应亮，不能再读出。",
            "将满/将空：按阈值点亮，主激励与刻度激励都会走一遍。",
        ],
        "table": {
            "headers": ["灯位", "含义"],
            "rows": [
                ["满", "不能再写入"],
                ["空", "不能再读出"],
                ["将满", "水位高于或等于阈值"],
                ["将空", "水位低于或等于阈值"],
            ],
        },
        "ok": ok,
    }


def level_view() -> dict:
    rows = level_table.truth_rows()
    ok = level_table.marks_ok() and bool(rows)
    return {
        "title": "水位刻度",
        "summary": f"对照表共 {len(rows)} 档水位" if rows else "缺少水位对照表",
        "lines": [
            "刻度从空到满逐档列出空灯、将空、将满、满灯的期望。",
            "跑完波形节选后，刻度激励会核对这些期望。",
        ],
        "table": {
            "headers": ["水位", "空", "将空", "将满", "满"],
            "rows": rows,
        },
        "ok": ok,
    }


def catalog_view() -> dict:
    rtl = sorted((ROOT / "rtl").glob("*.v"))
    hdr = sorted((ROOT / "rtl").glob("*.vh"))
    tb = sorted((ROOT / "tb").glob("*.v"))
    rows = (
        [[p.name, "器件"] for p in rtl]
        + [[p.name, "参数头"] for p in hdr]
        + [[p.name, "激励"] for p in tb]
    )
    return {
        "title": "器件一览",
        "summary": f"共 {len(rtl)} 个器件、{len(hdr)} 个参数头、{len(tb)} 套激励",
        "lines": [f"{name}（{kind}）" for name, kind in rows],
        "table": {"headers": ["文件", "类别"], "rows": rows},
        "ok": len(rtl) >= 4 and len(tb) >= 2,
    }


def collision_view(words: dict | None = None) -> dict:
    if words is None:
        words = coll_parse.collision_words()
    rows = coll_parse.conflict_rows()
    pin_line = coll_parse.pin_text(words)
    meta_old = coll_parse.policy_meta(coll_parse.RD_OLD)
    meta_win = coll_parse.policy_meta(coll_parse.WR_WIN)
    return {
        "title": "同址冲突拍",
        "summary": (
            "见旧/见新两档在同一冲突拍上字面相反，翻面可对调，乙队列异址不受串改"
            if words["ok"]
            else "冲突拍尚未全部通过"
        ),
        "lines": [
            "同址同拍：写口与读口落在同一存储字，读口当拍听哪一档由冲突纪律决定。",
            "冲突拍由存储原语双口同址直接驱动，不借用空载直通或非空首拍收字窗。",
            f"甲档 {meta_old['name']}（COLL_POLICY={meta_old['coll_policy']}）：{meta_old.get('summary', '读口当拍等于冲突前旧值')}。",
            f"乙档 {meta_win['name']}（COLL_POLICY={meta_win['coll_policy']}）：{meta_win.get('summary', '读口当拍等于当拍写入')}。",
            "异址读写保持原口径，冲突拍在多水位各打一次并夹异址读写。",
            "翻面纪律后重打同一冲突拍，甲读口字对调，乙队列异址结果不变。",
            pin_line,
        ],
        "table": {
            "headers": ["水位", "地址", "旧字", "新字", "见旧读口", "见新读口", "字面相反"],
            "rows": rows,
        },
        "ok": words["ok"],
    }


def contrast_view() -> dict:
    return {
        "title": "对照说明",
        "summary": "仿真过不等于综合过；两边都要绿才算多项总评完成",
        "lines": [
            "只跑波形、不跑综合：锁存器问题不会暴露。",
            "只跑综合、不跑波形：读写对拍与满空灯位无法核。",
            "同址冲突只看空载直通或首拍收字窗：那不是真正的同址同拍读写撞车。",
            "多项总评要求：波形节选、综合体检、读写对拍、满空灯位、水位刻度与同址冲突同时通过。",
        ],
        "table": {
            "headers": ["只做一半", "后果"],
            "rows": [
                ["只仿真", "可能漏掉锁存器"],
                ["只综合", "可能漏掉功能对拍"],
                ["不看水位刻度", "阈值灯位可能漂"],
            ],
        },
        "ok": True,
    }


def run_suite() -> dict:
    # Play the waveform suite once, then build every view from one snapshot of
    # the logs it produced. The scoreboard and the verdict therefore quote the
    # same conflict-cycle read words by construction.
    sim = run_simulation()
    words = coll_parse.collision_words()
    syn = run_synth()
    board = scoreboard_view(words)
    flags = flags_view()
    levels = level_view()
    coll = collision_view(words)
    pin_text = coll_parse.pin_text(words)
    pin = words.get("first")
    parts: List[str] = [
        f"波形节选：{'过' if sim['ok'] else '否'}",
        f"综合体检：{'过' if syn['ok'] else '否'}",
        f"读写对拍：{'过' if board['ok'] else '否'}",
        f"满空灯位：{'过' if flags['ok'] else '否'}",
        f"水位刻度：{'过' if levels['ok'] else '否'}",
        f"同址冲突：{'过' if coll['ok'] else '否'}",
        f"冲突出字：{pin_text}",
    ]
    ok = bool(
        sim["ok"] and syn["ok"] and board["ok"] and flags["ok"]
        and levels["ok"] and coll["ok"] and pin
    )
    return {
        "title": "合取总评",
        "summary": "全部通过" if ok else "未全部通过",
        "lines": parts,
        "report": "多项总评报告\n" + "\n".join(parts) + ("\n总评：通过" if ok else "\n总评：未通过"),
        "table": {
            "headers": ["门禁", "结果"],
            "rows": [[a.split("：")[0], a.split("：")[1]] for a in parts],
        },
        "ok": ok,
    }
