// Synchronous write, same-cycle readable storage for the queue body.
//
// Same-address / same-cycle collision discipline (读写在同址同拍撞车):
//   COLL_POLICY = COLL_RD_OLD (0)  见旧:
//       rdata in the collision cycle is the pre-collision stored word;
//       the freshly written word is only visible to later reads.
//   COLL_POLICY = COLL_WR_WIN (1)  见新:
//       rdata in the collision cycle is the word written that very cycle.
// Addresses that differ never take the bypass, so the ordinary
// same-cycle-read behaviour of this queue is untouched.
module fifo_mem #(
    parameter integer DATA_W      = 8,
    parameter integer DEPTH       = 16,
    parameter integer ADDR_W      = 4,
    parameter integer COLL_POLICY = 0,
    parameter integer COLL_RD_OLD = 0,
    parameter integer COLL_WR_WIN = 1
) (
    input  wire                 clk,
    input  wire                 we,
    input  wire [ADDR_W-1:0]    waddr,
    input  wire [DATA_W-1:0]    wdata,
    input  wire [ADDR_W-1:0]    raddr,
    output wire [DATA_W-1:0]    rdata
);
    reg [DATA_W-1:0] mem [0:DEPTH-1];
    integer i;

    initial begin
        for (i = 0; i < DEPTH; i = i + 1)
            mem[i] = {DATA_W{1'b0}};
    end

    always @(posedge clk) begin
        if (we)
            mem[waddr] <= wdata;
    end

    wire coll_win  = (COLL_POLICY == COLL_WR_WIN);
    wire same_addr = (waddr == raddr);

    // Pure combinational mux: no storage element, no latch.
    assign rdata = (coll_win && we && same_addr) ? wdata : mem[raddr];
endmodule
