`timescale 1ns/1ps
`include "../rtl/fifo_params.vh"

// Queue-level regression: two whole queues share one stimulus, one of them
// (甲) takes its collision discipline from `COLL_PRIMARY while 乙 keeps the
// opposite discipline fixed. All traffic here is different-address, so both
// queues must produce exactly the same dequeue words, in order, at every
// occupancy level. Flipping 甲's discipline must not disturb 乙 or the
// different-address conclusion.
module tb_coll_queue;
    localparam integer DATA_W = `FIFO_DATA_W;
    localparam integer DEPTH  = `FIFO_DEPTH;
    localparam integer ADDR_W = `FIFO_ADDR_W;
    localparam integer AF_LVL = `FIFO_AF_LEVEL;
    localparam integer AE_LVL = `FIFO_AE_LEVEL;

`ifdef COLL_PRIMARY
    localparam integer PRIMARY = `COLL_PRIMARY;
`else
    localparam integer PRIMARY = `FIFO_COLL_RD_OLD;
`endif
    localparam integer B_POLICY = (PRIMARY == `FIFO_COLL_RD_OLD) ? `FIFO_COLL_WR_WIN
                                                                 : `FIFO_COLL_RD_OLD;

    reg                  clk;
    reg                  rst_n;
    reg                  wr_en;
    reg  [DATA_W-1:0]    wr_data;
    reg                  rd_en;
    wire [DATA_W-1:0]    rd_a;
    wire [DATA_W-1:0]    rd_b;
    wire                 full_a;
    wire                 empty_a;
    wire                 full_b;
    wire                 empty_b;
    wire [ADDR_W:0]      level_a;
    wire [ADDR_W:0]      level_b;

    integer errors;
    integer i;
    integer scenario;
    reg [DATA_W-1:0] expect_q [0:4095];
    integer q_head;
    integer q_tail;
    integer q_count;
    reg [DATA_W-1:0] saw_a;
    reg [DATA_W-1:0] saw_b;

    sync_fifo #(
        .DATA_W(DATA_W), .DEPTH(DEPTH), .ADDR_W(ADDR_W),
        .AF_LEVEL(AF_LVL), .AE_LEVEL(AE_LVL), .COLL_POLICY(PRIMARY)
    ) u_a (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .wr_data(wr_data), .rd_en(rd_en),
        .rd_data(rd_a), .full(full_a), .empty(empty_a),
        .almost_full(), .almost_empty(), .level(level_a)
    );

    sync_fifo #(
        .DATA_W(DATA_W), .DEPTH(DEPTH), .ADDR_W(ADDR_W),
        .AF_LEVEL(AF_LVL), .AE_LEVEL(AE_LVL), .COLL_POLICY(B_POLICY)
    ) u_b (
        .clk(clk), .rst_n(rst_n), .wr_en(wr_en), .wr_data(wr_data), .rd_en(rd_en),
        .rd_data(rd_b), .full(full_b), .empty(empty_b),
        .almost_full(), .almost_empty(), .level(level_b)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    task automatic clear_scoreboard;
        begin
            q_head = 0;
            q_tail = 0;
            q_count = 0;
        end
    endtask

    task automatic push_byte(input [DATA_W-1:0] d);
        begin
            @(posedge clk); #1;
            if (full_a) begin
                wr_en = 1'b0;
            end else begin
                wr_en   = 1'b1;
                wr_data = d;
                @(posedge clk); #1;
                wr_en = 1'b0;
                expect_q[q_tail] = d;
                q_tail  = q_tail + 1;
                q_count = q_count + 1;
            end
        end
    endtask

    task automatic pop_check;
        begin
            @(posedge clk); #1;
            if (empty_a) begin
                rd_en = 1'b0;
            end else begin
                saw_a = rd_a;
                saw_b = rd_b;
                rd_en = 1'b1;
                @(posedge clk); #1;
                rd_en = 1'b0;
                if (saw_a !== expect_q[q_head] || saw_b !== expect_q[q_head]) begin
                    $display("QUEUE_FAIL mismatch a=%02h b=%02h exp=%02h level=%0d",
                             saw_a, saw_b, expect_q[q_head], level_a);
                    errors = errors + 1;
                end
                if (saw_a !== saw_b) begin
                    $display("QUEUE_FAIL a/b diverge a=%02h b=%02h", saw_a, saw_b);
                    errors = errors + 1;
                end
                q_head  = q_head + 1;
                q_count = q_count - 1;
            end
        end
    endtask

    task automatic both_cycle(input [DATA_W-1:0] d);
        begin
            @(posedge clk); #1;
            wr_data = d;
            wr_en   = ~full_a;
            rd_en   = ~empty_a;
            if (wr_en) begin
                expect_q[q_tail] = d;
                q_tail  = q_tail + 1;
                q_count = q_count + 1;
            end
            if (rd_en) begin
                saw_a = rd_a;
                saw_b = rd_b;
                if (saw_a !== expect_q[q_head] || saw_b !== expect_q[q_head]) begin
                    $display("QUEUE_FAIL both a=%02h b=%02h exp=%02h level=%0d",
                             saw_a, saw_b, expect_q[q_head], level_a);
                    errors = errors + 1;
                end
                if (saw_a !== saw_b) begin
                    $display("QUEUE_FAIL both a/b diverge a=%02h b=%02h", saw_a, saw_b);
                    errors = errors + 1;
                end
                q_head  = q_head + 1;
                q_count = q_count - 1;
            end
            @(posedge clk); #1;
            wr_en = 1'b0;
            rd_en = 1'b0;
        end
    endtask

    initial begin
        errors   = 0;
        scenario = 0;
        wr_en    = 1'b0;
        rd_en    = 1'b0;
        wr_data  = 0;
        clear_scoreboard();
        rst_n = 0;
        repeat (4) @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // Walk every occupancy level with different-address traffic; the two
        // queues must agree cycle for cycle regardless of their disciplines.
        for (scenario = 0; scenario < 2; scenario = scenario + 1) begin
            for (i = 1; i <= DEPTH; i = i + 1) begin
                push_byte((i + scenario * 8'h40) ^ 8'hA5);
                if ((i % 3) == 1)
                    pop_check();
            end
            if (level_a !== level_b) begin
                $display("QUEUE_FAIL level diverge a=%0d b=%0d", level_a, level_b);
                errors = errors + 1;
            end
            while (q_count > 0)
                pop_check();
            @(posedge clk); #1;
            $display("QUEUE_LEVEL policy=%0d scenario=%0d drain=%0d empty=%b",
                     PRIMARY, scenario, level_a, empty_a);
        end

        // Same-cycle push+pop at assorted occupancies.
        for (i = 0; i < 4; i = i + 1)
            push_byte(8'h80 + i[7:0]);
        for (i = 0; i < 40; i = i + 1)
            both_cycle(8'h90 + i[7:0]);
        while (q_count > 0)
            pop_check();
        @(posedge clk); #1;
        if (!empty_a || !empty_b) begin
            $display("QUEUE_FAIL drain empty a=%b b=%b", empty_a, empty_b);
            errors = errors + 1;
        end

        if (errors == 0) begin
            $display("QUEUE_PASS policy=%0d pair=ok levels=%0d", PRIMARY, DEPTH);
        end else begin
            $display("QUEUE_FAIL_BANNER policy=%0d errors=%0d", PRIMARY, errors);
        end
        $finish;
    end
endmodule
