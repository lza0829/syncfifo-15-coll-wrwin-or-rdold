#!/bin/sh
set -e
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/data/runs"
mkdir -p "$OUT"
cd "$ROOT"

RTL="rtl/fifo_mem.v rtl/fifo_ptr.v rtl/fifo_flags.v rtl/sync_fifo.v"

iverilog -g2012 -I rtl -o "$OUT/tb_sync_fifo.vvp" \
  $RTL tb/tb_sync_fifo.v
vvp "$OUT/tb_sync_fifo.vvp" | tee "$OUT/sim.log"
grep -q "TB_PASS" "$OUT/sim.log"

iverilog -g2012 -I rtl -o "$OUT/tb_level_marks.vvp" \
  $RTL tb/tb_level_marks.v
vvp "$OUT/tb_level_marks.vvp" | tee "$OUT/marks.log"
grep -q "MARKS_PASS" "$OUT/marks.log"

# Same-address same-cycle collision fixture, both disciplines.
iverilog -g2012 -I rtl -o "$OUT/tb_coll_rd_old.vvp" \
  rtl/fifo_mem.v tb/tb_coll_policy.v
vvp "$OUT/tb_coll_rd_old.vvp" | tee "$OUT/coll_rd_old.log"
grep -q "COLL_PASS policy=0" "$OUT/coll_rd_old.log"

iverilog -g2012 -I rtl -DCOLL_PRIMARY=1 -o "$OUT/tb_coll_wr_win.vvp" \
  rtl/fifo_mem.v tb/tb_coll_policy.v
vvp "$OUT/tb_coll_wr_win.vvp" | tee "$OUT/coll_wr_win.log"
grep -q "COLL_PASS policy=1" "$OUT/coll_wr_win.log"

# Queue-level regression: two whole queues, opposite disciplines, all
# different-address traffic. Both must agree; flipping one must not skew the
# other's dequeue stream.
iverilog -g2012 -I rtl -o "$OUT/tb_coll_queue_rd_old.vvp" \
  $RTL tb/tb_coll_queue.v
vvp "$OUT/tb_coll_queue_rd_old.vvp" | tee "$OUT/coll_queue_rd_old.log"
grep -q "QUEUE_PASS policy=0" "$OUT/coll_queue_rd_old.log"

iverilog -g2012 -I rtl -DCOLL_PRIMARY=1 -o "$OUT/tb_coll_queue_wr_win.vvp" \
  $RTL tb/tb_coll_queue.v
vvp "$OUT/tb_coll_queue_wr_win.vvp" | tee "$OUT/coll_queue_wr_win.log"
grep -q "QUEUE_PASS policy=1" "$OUT/coll_queue_wr_win.log"

echo "SIM_SUITE_PASS" | tee -a "$OUT/sim.log"
