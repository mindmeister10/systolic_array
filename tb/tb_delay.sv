`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name     : tb_delay
// Description     : Self-checking testbench for module delay.
//
//   Expected behaviour (reference model):
//     - ff_o is ff_i delayed by DELAY clock cycles (shift register / delay line)
//     - the line only shifts when ena = 1 (ena = 0 holds its contents)
//     - DELAY = 0 -> ff_o = ff_i (combinational passthrough)
//     - valid_i travels alongside the data; only the valid line is reset
//       (async, active-low). ff_o is only checked while valid_o = 1
//
//   Run with a different delay: vsim -gDELAY=4 ...  /  iverilog -Ptb_delay.DELAY=4
//
// Dependencies    : systolic_array_pkg.sv, delay.sv
//////////////////////////////////////////////////////////////////////////////////

module tb_delay;
    import systolic_array_pkg::*;

    parameter int unsigned DELAY    = 3;
    parameter int unsigned N_RANDOM = 500;
    localparam time        CLK_PER  = 10ns;

    // ------------------------------------------------------------------
    // DUT signals
    // ------------------------------------------------------------------
    logic  clk_i = 1'b0;   // init at declaration: no spurious x->0 negedge at t=0
    logic  rst_ni;
    logic  ena;
    logic  valid_i;
    data_t ff_i;
    logic  valid_o;
    data_t ff_o;

    delay #(.DELAY(DELAY)) dut (
        .clk_i   (clk_i),
        .rst_ni  (rst_ni),
        .ena     (ena),
        .valid_i (valid_i),
        .ff_i    (ff_i),
        .ff_o    (ff_o),
        .valid_o (valid_o)
    );

    // ------------------------------------------------------------------
    // Clock
    // ------------------------------------------------------------------
    always #(CLK_PER/2) clk_i = ~clk_i;

    // ------------------------------------------------------------------
    // Reference model: DELAY-deep shift register with enable.
    // Only the valid pipeline is reset; data is don't-care when !valid.
    // ------------------------------------------------------------------
    data_t ref_pipe  [DELAY+1];  // +1 so the array is never zero-sized
    logic  ref_vpipe [DELAY+1];
    data_t ff_o_exp;
    logic  valid_o_exp;

    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            foreach (ref_vpipe[k]) ref_vpipe[k] <= 1'b0;
        end else if (ena) begin
            ref_vpipe[0] <= valid_i;
            for (int k = 1; k <= DELAY; k++) ref_vpipe[k] <= ref_vpipe[k-1];
        end
    end

    always_ff @(posedge clk_i) begin
        if (ena) begin
            ref_pipe[0] <= ff_i;
            for (int k = 1; k <= DELAY; k++) ref_pipe[k] <= ref_pipe[k-1];
        end
    end

    assign ff_o_exp    = (DELAY == 0) ? ff_i    : ref_pipe [DELAY-1];
    assign valid_o_exp = (DELAY == 0) ? valid_i : ref_vpipe[DELAY-1];

    // ------------------------------------------------------------------
    // Scoreboard: compare on the falling edge (inputs stable, after NBA)
    //   - valid_o is checked every cycle (incl. during reset)
    //   - ff_o is checked only when valid_o is expected to be 1
    // ------------------------------------------------------------------
    int unsigned n_checks = 0;
    int unsigned n_valid  = 0;
    int unsigned n_errors = 0;

    always @(negedge clk_i) begin
        n_checks++;
        if (valid_o !== valid_o_exp) begin
            n_errors++;
            if (n_errors <= 20)
                $error("[%0t] valid mismatch: rst_ni=%b ena=%b valid_i=%b | valid_o=%b expected=%b",
                       $time, rst_ni, ena, valid_i, valid_o, valid_o_exp);
        end else if (valid_o_exp === 1'b1) begin
            n_valid++;
            if (ff_o !== ff_o_exp) begin
                n_errors++;
                if (n_errors <= 20)
                    $error("[%0t] data mismatch: ena=%b ff_i=%h | ff_o=%h expected=%h",
                           $time, ena, ff_i, ff_o, ff_o_exp);
            end
        end
    end

    // ------------------------------------------------------------------
    // Stimulus helpers (drive away from the sampling edges)
    // ------------------------------------------------------------------
    task automatic drive(input logic e, input logic v, input data_t d);
        @(posedge clk_i); #1;
        ena     = e;
        valid_i = v;
        ff_i    = d;
    endtask

    task automatic apply_reset(input int unsigned cycles = 3);
        #1 rst_ni = 1'b0;
        repeat (cycles) @(posedge clk_i);
        #1 rst_ni = 1'b1;
    endtask

    // ------------------------------------------------------------------
    // Test sequence
    // ------------------------------------------------------------------
    initial begin
        $display("==== tb_delay : DELAY = %0d ====", DELAY);
        rst_ni  = 1'b0;
        ena     = 1'b0;
        valid_i = 1'b0;
        ff_i    = '0;
        apply_reset();

        // 1) Single valid beat -> must appear (with valid_o) after DELAY cycles
        $display("[T1] impulse response");
        drive(1'b1, 1'b1, 16'hABCD);
        repeat (DELAY + 4) drive(1'b1, 1'b0, 16'hFFFF);

        // 2) Incrementing ramp, continuous enable, all valid
        $display("[T2] ramp, ena = 1");
        for (int i = 1; i <= 2*DELAY + 8; i++) drive(1'b1, 1'b1, data_t'(i));

        // 3) Stall (ena = 0) in the middle of a stream -> contents must hold
        $display("[T3] stall with ena = 0");
        for (int i = 0; i < 4; i++) drive(1'b1, 1'b1, data_t'(16'h1000 + i));
        repeat (5) drive(1'b0, 1'b1, 16'hDEAD);     // garbage while stalled
        for (int i = 4; i < 8 + DELAY; i++) drive(1'b1, 1'b1, data_t'(16'h1000 + i));

        // 4) Reset mid-stream -> valid must clear, stale data must not reappear as valid
        $display("[T4] reset mid-stream");
        for (int i = 0; i < DELAY + 2; i++) drive(1'b1, 1'b1, data_t'(16'h2000 + i));
        apply_reset(2);
        repeat (DELAY + 3) drive(1'b1, 1'b1, 16'h3333);

        // 5) Long run
        $display("[T5] long run (%0d cycles)", 150);
        for (int i = 0; i < 150; i++) drive(1'b1, 1'b1, data_t'(i * 7 + 3));

        // 6) Constrained random: ena ~80%, valid_i ~70%, random data
        $display("[T6] random, %0d cycles", N_RANDOM);
        for (int i = 0; i < N_RANDOM; i++)
            drive(($urandom_range(0, 9) < 8), ($urandom_range(0, 9) < 7), data_t'($urandom));

        repeat (DELAY + 2) drive(1'b1, 1'b0, '0);

        // ------------------------------------------------------------------
        $display("==== DELAY=%0d : %0d checks (%0d valid beats), %0d errors -> %s ====",
                 DELAY, n_checks, n_valid, n_errors, (n_errors == 0) ? "PASS" : "FAIL");
        $finish;
    end

    // Watchdog
    initial begin
        #(CLK_PER * (N_RANDOM + 2000));
        $fatal(1, "Timeout");
    end

endmodule
