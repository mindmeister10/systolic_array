`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Author          : Ahmad Ramadhan
//
// Design Name     : systolic_array
// Module Name     : buffer_in
// Project Name    : Matrix multiplication for transformer architecture
// Tool Versions   : Vivado2023.2
// Description     : Buffer input ber-bank (dipakai untuk Buffer A dan Buffer W).
//                   - Tulis : satu elemen per cycle (bank, idx) dari respons memori
//                   - Baca  : satu vektor per cycle, semua bank pada idx yang sama
//                             (latency 1 cycle, output tetap jika rd_en_i = 0)
//
//                   Buffer A : bank = k, idx = m  -> baca idx m = baris A[m][*]
//                   Buffer W : bank = n, idx = k  -> baca idx k = baris W[k][*]
//
// Dependencies    : systolic_array_pkg.sv
//////////////////////////////////////////////////////////////////////////////////

module buffer_in
    import systolic_array_pkg::*;
#(
    parameter int unsigned DEPTH = MAX_M,
    localparam int unsigned IW   = (DEPTH > 1) ? $clog2(DEPTH) : 1
)(
    input  logic                clk_i,

    input  logic                wr_en_i,
    input  logic [BANK_W-1:0]   wr_bank_i,
    input  logic [IW-1:0]       wr_idx_i,
    input  data_t               wr_data_i,

    input  logic                rd_en_i,
    input  logic [IW-1:0]       rd_idx_i,
    output row_t                rd_vec_o
);

    for (genvar b = 0; b < MAX_SIZE; ++b) begin : g_bank
        data_t mem_q [DEPTH];

        always_ff @(posedge clk_i) begin : bank_ram
            if (wr_en_i && (wr_bank_i == BANK_W'(b))) mem_q[wr_idx_i] <= wr_data_i;
            if (rd_en_i) rd_vec_o[b] <= mem_q[rd_idx_i];
        end
    end

endmodule
