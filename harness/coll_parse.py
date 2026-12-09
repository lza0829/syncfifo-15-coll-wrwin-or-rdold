"""Parse same-address collision fixture logs and policy descriptors."""

from __future__ import annotations

import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RUNS = ROOT / "data" / "runs"
POLICIES = ROOT / "harness" / "policies"

RD_OLD = "coll_rd_old"
WR_WIN = "coll_wr_win"

_PIN = re.compile(
    r"COLL_PIN level=(\d+) addr=(\d+) old=([0-9a-fx]+) new=([0-9a-fx]+) "
    r"rd_old=([0-9a-fx]+) rd_new=([0-9a-fx]+)"
)
_FLIP = re.compile(r"COLL_FLIP policy=(\d+) level=(\d+) rd_primary=([0-9a-fx]+) rd_partner=([0-9a-fx]+)")


def policy_meta(name: str) -> dict:
    """Read the per-discipline descriptor, with a built-in fallback."""
    fallback = (
        {"name": "见旧", "coll_policy": 0, "compile_flag": ""}
        if name == RD_OLD
        else {"name": "见新", "coll_policy": 1, "compile_flag": "-DCOLL_PRIMARY=1"}
    )
    path = POLICIES / name / "policy.json"
    if not path.is_file():
        return fallback
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (json.JSONDecodeError, OSError):
        return fallback
    meta = dict(fallback)
    meta.update({k: data[k] for k in ("name", "coll_policy", "compile_flag") if k in data})
    return meta


def _log(name: str) -> str:
    path = RUNS / f"{name}.log"
    return path.read_text(encoding="utf-8", errors="replace") if path.is_file() else ""


def parse_pins(name: str) -> list[dict]:
    rows: list[dict] = []
    for ln in _log(name).splitlines():
        m = _PIN.search(ln)
        if not m:
            continue
        rows.append(
            {
                "level": int(m.group(1)),
                "addr": int(m.group(2)),
                "old": m.group(3),
                "new": m.group(4),
                "rd_old": m.group(5),
                "rd_new": m.group(6),
            }
        )
    return rows


def parse_flips(name: str) -> list[dict]:
    rows: list[dict] = []
    for ln in _log(name).splitlines():
        m = _FLIP.search(ln)
        if not m:
            continue
        rows.append(
            {
                "policy": int(m.group(1)),
                "level": int(m.group(2)),
                "rd_primary": m.group(3),
                "rd_partner": m.group(4),
            }
        )
    return rows


def _xor_all(a: str, b: str, width: int) -> bool:
    try:
        return (int(a, 16) ^ int(b, 16)) == (1 << width) - 1
    except ValueError:
        return False


def fixture_levels() -> list[int]:
    """Occupied slot list every conflict run must cover."""
    path = ROOT / "data" / "fixtures" / "coll_levels.txt"
    levels: list[int] = []
    if not path.is_file():
        return levels
    for ln in path.read_text(encoding="utf-8").splitlines():
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        parts = ln.split()
        if not parts:
            continue
        try:
            levels.append(int(parts[0]))
        except ValueError:
            continue
    return levels


def collision_words() -> dict:
    """Canonical collision words shared by the scoreboard and the verdict."""
    rd = parse_pins(RD_OLD)
    win = parse_pins(WR_WIN)
    want_levels = fixture_levels()
    out = {
        "rd_old_pass": "COLL_PASS policy=0" in _log(RD_OLD),
        "rd_win_pass": "COLL_PASS policy=1" in _log(WR_WIN),
        "rows": len(rd),
        "levels_rd_old": sorted({r["level"] for r in rd}),
        "levels_rd_win": sorted({r["level"] for r in win}),
        "want_levels": want_levels,
        "fixture_ok": False,
        "first": None,
        "same_fixture": False,
        "flip_ok": False,
        "rd_old_steady": False,
        "rd_win_steady": False,
        "isolation_ok": False,
        "ok": False,
    }
    if not rd or not win:
        return out
    # The two disciplines must be reported on the same conflict fixtures.
    by_level_rd = {(r["level"], r["addr"]): r for r in rd}
    by_level_win = {(r["level"], r["addr"]): r for r in win}
    common = sorted(set(by_level_rd) & set(by_level_win))
    out["same_fixture"] = bool(common) and len(common) == len(by_level_rd) == len(by_level_win)
    # Every level named by the fixture file must have been played, on both
    # disciplines, against the matching slot address.
    out["fixture_ok"] = bool(want_levels) and all(
        (lvl, lvl) in by_level_rd and (lvl, lvl) in by_level_win and lvl in out["levels_rd_old"]
        and lvl in out["levels_rd_win"]
        for lvl in want_levels
    ) and out["levels_rd_old"] == sorted(want_levels) and out["levels_rd_win"] == sorted(want_levels)
    # Per-policy steadiness: 见旧 always shows the old word, 见新 always the new.
    out["rd_old_steady"] = bool(rd) and all(r["rd_old"] == r["old"] and r["rd_new"] == r["new"] for r in rd)
    out["rd_win_steady"] = bool(win) and all(r["rd_old"] == r["old"] and r["rd_new"] == r["new"] for r in win)
    out["opposite"] = all(_xor_all(r["rd_old"], r["rd_new"], 8) for r in rd) if rd else False
    # Flip: the 甲 queue under policy 1 shows the new word, under policy 0 the old.
    fl_old = parse_flips(RD_OLD)
    fl_win = parse_flips(WR_WIN)
    flip_ok = bool(fl_old) and bool(fl_win)
    for f in fl_old:
        flip_ok = flip_ok and (f["policy"] == 0)
    for f in fl_win:
        flip_ok = flip_ok and (f["policy"] == 1)
    if flip_ok and fl_old and fl_win:
        o = {(f["level"]): f["rd_primary"] for f in fl_old}
        w = {(f["level"]): f["rd_primary"] for f in fl_win}
        flip_ok = all(w.get(k) != v for k, v in o.items())
    out["flip_ok"] = flip_ok
    first = min(common) if common else None
    if first is not None:
        r = by_level_rd[first]
        out["first"] = {
            "level": first[0],
            "addr": first[1],
            "old": r["old"],
            "new": r["new"],
            "rd_old": r["rd_old"],
            "rd_new": r["rd_new"],
        }
    out["isolation_ok"] = "isolation=ok" in _log(RD_OLD) and "isolation=ok" in _log(WR_WIN)
    out["ok"] = (
        out["rd_old_pass"]
        and out["rd_win_pass"]
        and out["same_fixture"]
        and out["fixture_ok"]
        and out["opposite"]
        and out["rd_old_steady"]
        and out["rd_win_steady"]
        and out["flip_ok"]
        and out["isolation_ok"]
    )
    return out


def pin_text(words: dict | None = None) -> str:
    """One canonical conflict-pin sentence; every view quotes this verbatim."""
    if words is None:
        words = collision_words()
    pin = words.get("first")
    if not pin:
        return "冲突拍：尚未钉到波形节选"
    return (
        f"冲突拍 level={pin['level']} addr={pin['addr']} 旧={pin['old']} 新={pin['new']}"
        f" 见旧读={pin['rd_old']} 见新读={pin['rd_new']}"
    )


def conflict_rows() -> list[list[str]]:
    """Table-ready rows: one per occupied slot, both disciplines side by side."""
    rd = parse_pins(RD_OLD)
    win = parse_pins(WR_WIN)
    by_level_win = {(r["level"], r["addr"]): r for r in win}
    rows: list[list[str]] = []
    for r in rd:
        key = (r["level"], r["addr"])
        w = by_level_win.get(key, {})
        opp = "是" if w and _xor_all(w.get("rd_old", "0"), w.get("rd_new", "0"), 8) else "否"
        rows.append(
            [
                str(r["level"]),
                str(r["addr"]),
                r["old"],
                r["new"],
                f'{r["rd_old"]}（见旧）',
                f'{w.get("rd_new", "—")}（见新）',
                opp,
            ]
        )
    return rows
