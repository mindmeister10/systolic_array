`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Module Name     : tb_delay_var
// Description     : Self-checking testbench untuk delay_var.
//
//   Untuk setiap nilai runtime delay_i = 0..MAX_DELAY (port, tanpa elaborasi ulang):
//     - kosongkan line (valid_i = 0), set delay_i
//     - kirim data acak dengan valid acak dan ena acak
//     - model referensi: shift register MAX_DELAY dengan tap delay_i
//     - ff_o hanya dicek saat valid_o = 1
//
//   Jalankan dengan MAX_DELAY lain: vsim -gMAX_DELAY=4 ... (lihat run_tb_delay_var.sh)
//
// Dependencies    : systolic_array_pkg.sv, delay_var.sv
//////////////////////////////////////////////////////////////////////////////////

module tb_delay_var;
    import systolic_array_pkg::*;

    parameter  int unsigned MAX_DELAY = 15;
    parameter  int unsigned N_RANDOM  = 300;
    localparam int unsigned SEL_W     = (MAX_DELAY > 0) ? $clog2(MAX_DELAY + 1) : 1;
    localparam time         CLK_PER   = 10ns;

    logic             clk_i = 1'b0;
    logic             rst_ni;
    logic             ena;
    logic [SEL_W-1:0] delay_i;
    logic             valid_i, valid_o;
    data_t            ff_i, ff_o;

    delay_var #(.MAX_DELAY(MAX_DELAY)) dut (
        .clk_i   (clk_i),
        .rst_ni  (rst_ni),
        .ena     (ena),
        .delay_i (delay_i),
        .valid_i (valid_i),
        .ff_i    (ff_i),
        .ff_o    (ff_o),
        .valid_o (valid_o)
    );

    always #(CLK_PER/2) clk_i = ~clk_i;

    // Model referensi: shift register MAX_DELAY+1 (index 0 = 1 cycle)
    data_t ref_pipe  [MAX_DELAY+1];
    logic  ref_vpipe [MAX_DELAY+1];
    data_t ff_o_exp;
    logic  valid_o_exp;

    always_ff @(posedge clk_i or negedge rst_ni) begin
        if (!rst_ni) begin
            foreach (ref_vpipe[k]) ref_vpipe[k] <= 1'b0;
        end else if (ena) begin
            ref_vpipe[0] <= valid_i;
            for (int k = 1; k <= MAX_DELAY; k++) ref_vpipe[k] <= ref_vpipe[k-1];
        end
    end

    always_ff @(posedge clk_i) begin
        if (ena) begin
            ref_pipe[0] <= ff_i;
            for (int k = 1; k <= MAX_DELAY; k++) ref_pipe[k] <= ref_pipe[k-1];
        end
    end

    always_comb begin
        if (delay_i == 0) begin
            ff_o_exp    = ff_i;
            valid_o_exp = valid_i;
        end else begin
            ff_o_exp    = ref_pipe [delay_i - 1];
            valid_o_exp = ref_vpipe[delay_i - 1];
        end
    end

    // Scoreboard di negedge (input stabil, setelah NBA)
    int unsigned n_checks = 0, n_errors = 0;

    always @(negedge clk_i) begin
        if (rst_ni) begin
            n_checks++;
            if (valid_o !== valid_o_exp) begin
                n_errors++;
                if (n_errors <= 10)
                    $error("[%0t] delay=%0d valid_o=%b, expected %b", $time, delay_i, valid_o, valid_o_exp);
            end else if (valid_o_exp && ff_o !== ff_o_exp) begin
                n_errors++;
                if (n_errors <= 10)
                    $error("[%0t] delay=%0d ff_o=%h, expected %h", $time, delay_i, ff_o, ff_o_exp);
            end
        end
    end

    // Input diubah di setelah posedge
    task automatic drive(input logic v, input data_t d, input logic e);
        @(posedge clk_i); #1;
        valid_i = v; ff_i = d; ena = e;
    endtask

    initial begin
        rst_ni = 1'b0; ena = 1'b0; valid_i = 1'b0; ff_i = '0; delay_i = '0;
        repeat (3) @(posedge clk_i);
        #1 rst_ni = 1'b1;

        for (int d = 0; d <= MAX_DELAY; d++) begin
            // Kosongkan line lalu ganti panjang delay (seperti ganti konfigurasi saat idle)
            repeat (MAX_DELAY + 2) drive(1'b0, '0, 1'b1);
            delay_i = SEL_W'(d);
            // Aliran kontinu (ena = 1)
            for (int t = 0; t < N_RANDOM / 2; t++)
                drive($urandom_range(1, 0), data_t'($urandom), 1'b1);
            // ena acak (stall)
            for (int t = 0; t < N_RANDOM / 2; t++)
                drive($urandom_range(1, 0), data_t'($urandom), ($urandom_range(3, 0) != 0));
        end
        repeat (MAX_DELAY + 2) drive(1'b0, '0, 1'b1);

        $display("==== tb_delay_var MAX_DELAY=%0d : %0d checks, %0d errors -> %s ====",
                 MAX_DELAY, n_checks, n_errors, (n_errors == 0) ? "PASS" : "FAIL");
        $finish;
    end

endmodule
