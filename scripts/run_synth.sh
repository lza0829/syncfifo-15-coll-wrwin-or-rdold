#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
cd "$ROOT"

RTL="rtl/fifo_mem.v rtl/fifo_ptr.v rtl/fifo_flags.v rtl/sync_fifo.v"

# 见旧: the default discipline (collision bypass folds away to a plain read).
yosys -Q -p "
  read_verilog -I rtl $RTL
  hierarchy -check -top sync_fifo
  proc; opt; fsm; opt; memory; opt
  check -assert
  stat
" 2>&1 | tee "$OUT/synth_rd_old.log"

# 见新: force the write-win discipline so the bypass mux is genuinely in
# the gate netlist, then prove it is still latch-free.
yosys -Q -p "
  read_verilog -I rtl $RTL
  chparam -set COLL_POLICY 1 sync_fifo
  hierarchy -check -top sync_fifo
  proc; opt; fsm; opt; memory; opt
  check -assert
  stat
" 2>&1 | tee "$OUT/synth_wr_win.log"

if grep -E "\\$_DLATCH|\\$dlatch" "$OUT/synth_rd_old.log" "$OUT/synth_wr_win.log" >/dev/null 2>&1; then
  echo "SYNTH_FAIL latch_markers_present" | tee -a "$OUT/synth.log"
  exit 1
fi

# Positive latch wording without an explicit zero-latch excuse.
if grep -Ei "inferred latch|latches were inferred" "$OUT/synth_rd_old.log" "$OUT/synth_wr_win.log" >/dev/null 2>&1; then
  echo "SYNTH_FAIL inferred_latch_wording" | tee -a "$OUT/synth.log"
  exit 1
fi

if grep -q "SYNTH_FAIL" "$OUT/synth_rd_old.log" "$OUT/synth_wr_win.log"; then
  echo "SYNTH_FAIL synth_error" | tee -a "$OUT/synth.log"
  exit 1
fi

cat "$OUT/synth_rd_old.log" "$OUT/synth_wr_win.log" > "$OUT/synth.log"
echo "SYNTH_PASS no_latch_markers both_policies" | tee -a "$OUT/synth.log"
