`timescale 1ns/1ps
`include "../rtl/fifo_params.vh"

// Same-address / same-cycle read-write collision fixture.
//
// The storage primitive is driven directly so the conflict is a genuine
// same-address conflict (write port and read port on one slot in one cycle),
// not the empty pass-through window or the first-word capture window of a
// non-empty queue.
//
// Four memories share one stimulus:
//   u_old : 见旧 fixed, read returns the pre-collision word
//   u_win : 见新 fixed, read returns the word written this very cycle
//   u_a   : 甲 queue, discipline taken from `COLL_PRIMARY (0 见旧 / 1 见新)
//   u_b   : 乙 queue, discipline fixed at 见新; witness that flipping 甲's
//           discipline never perturbs another queue's different-address
//           read/write results.
//
// Every slot gets the same conflict cycle once, bracketed by
// different-address read/write traffic. The old/new words are bitwise
// opposites so the two policies stay literally opposite on every fixture.
module tb_coll_policy;
    localparam integer DATA_W = `FIFO_DATA_W;
    localparam integer DEPTH  = `FIFO_DEPTH;
    localparam integer ADDR_W = `FIFO_ADDR_W;

`ifdef COLL_PRIMARY
    localparam integer PRIMARY = `COLL_PRIMARY;
`else
    localparam integer PRIMARY = `FIFO_COLL_RD_OLD;
`endif
    localparam integer B_POLICY = `FIFO_COLL_WR_WIN;

    reg                  clk;
    reg                  we;
    reg  [ADDR_W-1:0]    waddr;
    reg  [DATA_W-1:0]    wdata;
    reg  [ADDR_W-1:0]    raddr;
    wire [DATA_W-1:0]    rd_old;
    wire [DATA_W-1:0]    rd_win;
    wire [DATA_W-1:0]    rd_a;
    wire [DATA_W-1:0]    rd_b;

    integer errors;
    integer lvl;
    integer partner;
    reg [DATA_W-1:0] pb;
    reg [DATA_W-1:0] oldw;
    reg [DATA_W-1:0] neww;
    reg [DATA_W-1:0] cross_w;
    reg [DATA_W-1:0] b_cross_rd;
    reg [DATA_W-1:0] b_cross_wr;
    reg [DATA_W-1:0] got_old;
    reg [DATA_W-1:0] got_win;
    reg [DATA_W-1:0] got_a;
    reg [DATA_W-1:0] got_b;
    reg [DATA_W-1:0] later_old;
    reg [DATA_W-1:0] later_win;
    reg [DATA_W-1:0] later_a;
    reg [DATA_W-1:0] later_b;

    fifo_mem #(
        .DATA_W(DATA_W), .DEPTH(DEPTH), .ADDR_W(ADDR_W),
        .COLL_POLICY(`FIFO_COLL_RD_OLD)
    ) u_old (
        .clk(clk), .we(we), .waddr(waddr), .wdata(wdata),
        .raddr(raddr), .rdata(rd_old)
    );

    fifo_mem #(
        .DATA_W(DATA_W), .DEPTH(DEPTH), .ADDR_W(ADDR_W),
        .COLL_POLICY(`FIFO_COLL_WR_WIN)
    ) u_win (
        .clk(clk), .we(we), .waddr(waddr), .wdata(wdata),
        .raddr(raddr), .rdata(rd_win)
    );

    fifo_mem #(
        .DATA_W(DATA_W), .DEPTH(DEPTH), .ADDR_W(ADDR_W),
        .COLL_POLICY(PRIMARY)
    ) u_a (
        .clk(clk), .we(we), .waddr(waddr), .wdata(wdata),
        .raddr(raddr), .rdata(rd_a)
    );

    fifo_mem #(
        .DATA_W(DATA_W), .DEPTH(DEPTH), .ADDR_W(ADDR_W),
        .COLL_POLICY(B_POLICY)
    ) u_b (
        .clk(clk), .we(we), .waddr(waddr), .wdata(wdata),
        .raddr(raddr), .rdata(rd_b)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // One whole cycle. Inputs change just after a posedge, are sampled
    // mid-cycle (before the committing edge), and the write lands on the
    // posedge ending the cycle. The outputs are the words the downstream
    // reader would capture at that edge.
    task automatic cyc(input v_we,
                      input [ADDR_W-1:0] v_waddr,
                      input [DATA_W-1:0] v_wdata,
                      input [ADDR_W-1:0] v_raddr,
                      output [DATA_W-1:0] s_old,
                      output [DATA_W-1:0] s_win,
                      output [DATA_W-1:0] s_a,
                      output [DATA_W-1:0] s_b);
        begin
            @(posedge clk); #1;
            we    = v_we;
            waddr = v_waddr;
            wdata = v_wdata;
            raddr = v_raddr;
            #3;
            s_old = rd_old;
            s_win = rd_win;
            s_a   = rd_a;
            s_b   = rd_b;
            @(posedge clk); #1;
            we = 1'b0;
        end
    endtask

    task automatic fail(input [1023:0] what);
        begin
            $display("COLL_FAIL %0s", what);
            errors = errors + 1;
        end
    endtask

    // Arm the fixture: write one distinct word into every slot up to `lvl`.
    task automatic seed_occupancy(input integer top);
        integer s;
        begin
            for (s = 0; s <= top; s = s + 1)
                cyc(1'b1, s[ADDR_W-1:0], 8'hA5 ^ s[ADDR_W-1:0], s[ADDR_W-1:0],
                    got_old, got_win, got_a, got_b);
        end
    endtask

    initial begin
        errors = 0;
        we     = 1'b0;
        waddr  = 0;
        wdata  = 0;
        raddr  = 0;
        repeat (3) @(posedge clk);
        #1;
        seed_occupancy(0);

        // lvl + 1 occupied slots this round; the conflict lands on slot lvl.
        for (lvl = 0; lvl < DEPTH; lvl = lvl + 1) begin
            partner = (lvl + 1) % DEPTH;
            pb      = 8'h5A ^ lvl[DATA_W-1:0];
            oldw    = 8'hA5 ^ lvl[DATA_W-1:0];
            neww    = ~oldw;                 // literal opposite of the old word
            cross_w = 8'h3C + lvl[DATA_W-1:0];

            if (lvl > 0) begin
                // Grow occupancy by one: slot lvl holds a clean old word.
                cyc(1'b1, lvl[ADDR_W-1:0], oldw, lvl[ADDR_W-1:0],
                    got_old, got_win, got_a, got_b);
            end
            // Different-address read of an occupied slot while writing the
            // partner: no bypass may fire on any queue, occupancy unchanged.
            cyc(1'b1, partner[ADDR_W-1:0], pb, lvl[ADDR_W-1:0],
                got_old, got_win, got_a, got_b);
            if (got_old !== oldw || got_win !== oldw || got_a !== oldw || got_b !== oldw) begin
                $display("COLL_FAIL cross-read level=%0d old=%02h win=%02h a=%02h b=%02h exp=%02h",
                         lvl, got_old, got_win, got_a, got_b, oldw);
                errors = errors + 1;
            end
            b_cross_rd = got_b;
            // Partner write commits for later reads; occupancy unchanged.
            cyc(1'b0, lvl[ADDR_W-1:0], 8'h00, partner[ADDR_W-1:0],
                got_old, got_win, got_a, got_b);
            if (got_old !== pb || got_win !== pb || got_a !== pb || got_b !== pb) begin
                $display("COLL_FAIL cross-commit level=%0d old=%02h win=%02h a=%02h b=%02h exp=%02h",
                         lvl, got_old, got_win, got_a, got_b, pb);
                errors = errors + 1;
            end
            b_cross_wr = got_b;
            $display("COLL_B level=%0d cross=%02h later=%02h succ=%02h",
                     lvl, b_cross_rd, b_cross_wr, 8'h00);

            // The conflict cycle: both ports on the same occupied slot.
            cyc(1'b1, lvl[ADDR_W-1:0], neww, lvl[ADDR_W-1:0],
                got_old, got_win, got_a, got_b);
            $display("COLL_PIN level=%0d addr=%0d old=%02h new=%02h rd_old=%02h rd_new=%02h we=1 rd_en=1",
                     lvl, lvl, oldw, neww, got_old, got_win);
            $display("COLL_FLIP policy=%0d level=%0d rd_primary=%02h rd_partner=%02h",
                     PRIMARY, lvl, got_a, got_b);
            if (got_old !== oldw) begin
                $display("COLL_FAIL rd_old drift level=%0d got=%02h exp=%02h", lvl, got_old, oldw);
                errors = errors + 1;
            end
            if (got_win !== neww) begin
                $display("COLL_FAIL rd_win drift level=%0d got=%02h exp=%02h", lvl, got_win, neww);
                errors = errors + 1;
            end
            if ((got_old ^ got_win) !== {DATA_W{1'b1}}) begin
                $display("COLL_FAIL policies not literal opposites level=%0d rd_old=%02h rd_new=%02h",
                         lvl, got_old, got_win);
                errors = errors + 1;
            end
            if (got_a !== ((PRIMARY == `FIFO_COLL_WR_WIN) ? neww : oldw)) begin
                $display("COLL_FAIL primary drift policy=%0d level=%0d got=%02h",
                         PRIMARY, lvl, got_a);
                errors = errors + 1;
            end
            // 乙 queue is on 见新 and must not be cross-corrupted.
            if (got_b !== neww) begin
                $display("COLL_FAIL b-queue collision level=%0d got=%02h exp=%02h", lvl, got_b, neww);
                errors = errors + 1;
            end

            // Later read of the slot sees the freshly written word under both
            // policies: the new word is postponed, never lost.
            cyc(1'b0, lvl[ADDR_W-1:0], 8'h00, lvl[ADDR_W-1:0],
                later_old, later_win, later_a, later_b);
            if (later_old !== neww || later_win !== neww || later_a !== neww || later_b !== neww) begin
                $display("COLL_FAIL later-read level=%0d old=%02h win=%02h a=%02h b=%02h exp=%02h",
                         lvl, later_old, later_win, later_a, later_b, neww);
                errors = errors + 1;
            end
            $display("COLL_LEVEL level=%0d old=%02h new=%02h rd_old=%02h rd_new=%02h policy=%0d opp=%0d",
                     lvl, oldw, neww, got_old, got_win, PRIMARY,
                     ((got_old ^ got_win) == {DATA_W{1'b1}}) ? 1 : 0);
        end

        if (errors == 0) begin
            $display("COLL_PASS policy=%0d fixtures=%0d flip=ok isolation=ok", PRIMARY, DEPTH);
            $display("COLL_SUM policy=%0d rd_old=见旧 rd_win=见新 levels=%0d", PRIMARY, DEPTH);
        end else begin
            $display("COLL_FAIL_BANNER policy=%0d errors=%0d", PRIMARY, errors);
        end
        $finish;
    end
endmodule
