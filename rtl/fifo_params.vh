// Shared sizing for the synchronous queue stack.
`ifndef FIFO_PARAMS_VH
`define FIFO_PARAMS_VH
`define FIFO_DATA_W   8
`define FIFO_DEPTH    16
`define FIFO_ADDR_W   4
`define FIFO_AF_LEVEL 12
`define FIFO_AE_LEVEL 4
// Same-address / same-cycle collision discipline.
//   0 = 见旧 (read-old): collision read sees the pre-write word
//   1 = 见新 (write-win): collision read sees the word written that cycle
// Default keeps the original queue semantics: read-old.
`define FIFO_COLL_RD_OLD 0
`define FIFO_COLL_WR_WIN 1
`define FIFO_COLL_POLICY `FIFO_COLL_RD_OLD
`endif
