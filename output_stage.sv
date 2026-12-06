`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Author          : Ahmad Ramadhan
//
// Design Name     : systolic_array
// Module Name     : output_stage
// Project Name    : Matrix multiplication for transformer architecture
// Tool Versions   : Vivado2023.2
// Description     : Per kolom: round + saturate (1 register) lalu deskew.
//                   Kolom j keluar dari core j cycle setelah kolom 0, sehingga
//                   ditunda (N-1-j) cycle -> semua kolom aktif keluar bersamaan
//                   dengan kolom N-1 (tanpa delay). Panjang deskew dipilih runtime
//                   lewat port delay_i dari delay_var (SRL alamat dinamis);
//                   kolom j >= N tidak dipakai (delay 0).
//
//                   round_sat(x) = sat_DW( (x + 2^(shift-1)) >>> shift ),  shift = 0 -> tanpa rounding
//
// Dependencies    : systolic_array_pkg.sv, delay_var.sv
//////////////////////////////////////////////////////////////////////////////////

module output_stage
    import systolic_array_pkg::*;
(
    input  logic                clk_i,
    input  logic                rst_ni,
    input  logic [CFG_WIDTH-1:0] cfg_n_i,
    input  logic [SHIFT_W-1:0]  shift_i,

    input  logic [MAX_SIZE-1:0] valid_col_i,
    input  psum_row_t           column_i,

    output logic                valid_o,        // satu baris C sah (semua kolom sejajar)
    output row_t                c_row_o
);

    localparam logic signed [PSUM_W:0] SAT_MAX =  (2**(DW-1)) - 1;
    localparam logic signed [PSUM_W:0] SAT_MIN = -(2**(DW-1));

    function automatic data_t round_sat(input psum_t x, input logic [SHIFT_W-1:0] sh);
        logic signed [PSUM_W:0] y;              // +1 bit untuk penjumlahan rounding
        y = $signed({x[PSUM_W-1], x});
        if (sh != '0) y = y + ($signed({{PSUM_W{1'b0}}, 1'b1}) <<< (sh - 1));
        y = y >>> sh;
        if (y > SAT_MAX)      return SAT_MAX[DW-1:0];
        else if (y < SAT_MIN) return SAT_MIN[DW-1:0];
        else                  return y[DW-1:0];
    endfunction

    logic [MAX_SIZE-1:0]  valid_deskew;
    logic [CFG_WIDTH-1:0] n_eff;

    // N di luar range hanya mungkin pada konfigurasi tidak valid (run ditolak);
    // clamp agar panjang deskew tetap <= maksimum
    assign n_eff = (cfg_n_i > CFG_WIDTH'(MAX_SIZE)) ? CFG_WIDTH'(MAX_SIZE) : cfg_n_i;

    for (genvar j = 0; j < MAX_SIZE; ++j) begin : g_col
        localparam int unsigned MAXD = MAX_SIZE - 1 - j;           // deskew maksimum (N = MAX_SIZE)
        localparam int unsigned SELW = (MAXD > 0) ? $clog2(MAXD + 1) : 1;

        data_t             rs_q;
        logic              rs_valid_q;
        logic [SELW-1:0]   dly_q;                                   // N-1-j, diregister dari cfg_n

        always_ff @(posedge clk_i or negedge rst_ni) begin : deskew_len
            if (!rst_ni)                       dly_q <= '0;
            else if (n_eff > CFG_WIDTH'(j))    dly_q <= SELW'(n_eff - CFG_WIDTH'(j) - 1'b1);
            else                               dly_q <= '0;
        end

        always_ff @(posedge clk_i) begin : round_sat_data
            rs_q <= round_sat(column_i[j], shift_i);
        end

        always_ff @(posedge clk_i or negedge rst_ni) begin : round_sat_valid
            if (!rst_ni) rs_valid_q <= 1'b0;
            else         rs_valid_q <= valid_col_i[j];
        end

        delay_var #(.MAX_DELAY(MAXD)) u_deskew (
            .clk_i   (clk_i),
            .rst_ni  (rst_ni),
            .ena     (1'b1),
            .delay_i (dly_q),
            .valid_i (rs_valid_q),
            .ff_i    (rs_q),
            .ff_o    (c_row_o[j]),
            .valid_o (valid_deskew[j])
        );
    end

    // Kolom 0 selalu aktif (N >= 1) dan setelah deskew sejajar dengan kolom lain
    assign valid_o = valid_deskew[0];

endmodule
