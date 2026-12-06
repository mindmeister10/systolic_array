`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Author          : Ahmad Ramadhan
//
// Design Name     : systolic_array
// Module Name     : buffer_out
// Project Name    : Matrix multiplication for transformer architecture
// Tool Versions   : Vivado2023.2
// Description     : Buffer C ber-bank (bank = n, idx = m).
//                   - Tulis : satu baris C per cycle (semua bank, idx sama, dengan mask)
//                   - Baca  : satu elemen per cycle (bank, idx) untuk store ke memori
//                             (latency 1 cycle, output tetap jika rd_en_i = 0)
//
// Dependencies    : systolic_array_pkg.sv
//////////////////////////////////////////////////////////////////////////////////

module buffer_out
    import systolic_array_pkg::*;
#(
    parameter int unsigned DEPTH = MAX_M,
    localparam int unsigned IW   = (DEPTH > 1) ? $clog2(DEPTH) : 1
)(
    input  logic                clk_i,

    input  logic                wr_en_i,
    input  logic [IW-1:0]       wr_idx_i,
    input  logic [MAX_SIZE-1:0] wr_mask_i,
    input  row_t                wr_vec_i,

    input  logic                rd_en_i,
    input  logic [BANK_W-1:0]   rd_bank_i,
    input  logic [IW-1:0]       rd_idx_i,
    output data_t               rd_data_o
);

    row_t               rd_q;
    logic [BANK_W-1:0]  rd_bank_q;

    for (genvar b = 0; b < MAX_SIZE; ++b) begin : g_bank
        data_t mem_q [DEPTH];

        always_ff @(posedge clk_i) begin : bank_ram
            if (wr_en_i && wr_mask_i[b]) mem_q[wr_idx_i] <= wr_vec_i[b];
            if (rd_en_i) rd_q[b] <= mem_q[rd_idx_i];
        end
    end

    always_ff @(posedge clk_i) begin : bank_sel
        if (rd_en_i) rd_bank_q <= rd_bank_i;
    end

    assign rd_data_o = rd_q[rd_bank_q];

endmodule
