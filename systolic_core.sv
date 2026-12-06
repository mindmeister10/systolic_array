`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Author          : Ahmad Ramadhan
//
// Create Date     : 02.12.2026 21:53:03
// Design Name     : systolic_array
// Module Name     : systolic_core
// Project Name    : Matrix multiplication for transformer architecture
// Target Devices  :
// Tool Versions   : Vivado2023.2
// Description     : Grid MAX_SIZE x MAX_SIZE PE (weight-stationary).
//                   Semua index di sini adalah baris/kolom FISIK.
//                   - psum mengalir ke bawah (baris 0 -> MAX_SIZE-1), hasil kolom j
//                     selalu keluar dari baris paling bawah (MAX_SIZE-1)
//                   - K baris aktif = K baris paling BAWAH: baris i aktif jika
//                     i >= MAX_SIZE - K. Baris di atasnya nonaktif dan mengeluarkan
//                     psum = 0, sehingga baris aktif pertama menerima psum awal 0.
//                   - kolom j aktif jika j < cfg_col_i (N)
//                   - pemetaan baris logis k -> baris fisik MAX_SIZE-K+k (A dan W)
//                     dilakukan di systolic_array; a_vec_i sudah di-skew
//                   - weight di-load per baris: w_load_row_i[i] memuat w_row_i ke baris i
//
// Dependencies    : systolic_array_pkg.sv, pe.sv
//////////////////////////////////////////////////////////////////////////////////

module systolic_core
    import systolic_array_pkg::*;
(
    input  logic                    clk_i,
    input  logic                    rst_ni,

    // Configuration
    input  logic [CFG_WIDTH-1:0]    cfg_row_i,      // K: jumlah baris aktif
    input  logic [CFG_WIDTH-1:0]    cfg_col_i,      // N: jumlah kolom aktif

    // Weight load (satu baris per cycle)
    input  logic [MAX_SIZE-1:0]     w_load_row_i,
    input  row_t                    w_row_i,

    // Data A (sudah di-skew)
    input  logic [MAX_SIZE-1:0]     valid_a_i,
    input  row_t                    a_vec_i,

    // Output per kolom (belum di-deskew)
    output logic [MAX_SIZE-1:0]     valid_col_o,
    output psum_row_t               column_o
);

    psum_t  psum_w       [MAX_SIZE+1][MAX_SIZE];
    logic   valid_psum_w [MAX_SIZE+1][MAX_SIZE];
    data_t  a_w          [MAX_SIZE][MAX_SIZE+1];
    logic   valid_a_w    [MAX_SIZE][MAX_SIZE+1];

    for (genvar i = 0; i < MAX_SIZE; ++i) begin : g_row
        logic row_enable;
        assign row_enable    = ((CFG_WIDTH+1)'(i) + cfg_row_i >= (CFG_WIDTH+1)'(MAX_SIZE));
        assign a_w[i][0]       = a_vec_i[i];
        assign valid_a_w[i][0] = valid_a_i[i];

        for (genvar j = 0; j < MAX_SIZE; ++j) begin : g_col
            logic col_enable;
            assign col_enable = (j < cfg_col_i);

            pe u_pe (
                .clk_i          (clk_i),
                .rst_ni         (rst_ni),
                .row_ena_i      (row_enable),
                .col_ena_i      (col_enable),
                .w_load_i       (w_load_row_i[i]),
                .w_data_i       (w_row_i[j]),
                .valid_data_i   (valid_a_w[i][j]),
                .a_i            (a_w[i][j]),
                .valid_data_o   (valid_a_w[i][j+1]),
                .a_o            (a_w[i][j+1]),
                .valid_psum_i   (valid_psum_w[i][j]),
                .psum_i         (psum_w[i][j]),
                .valid_psum_o   (valid_psum_w[i+1][j]),
                .psum_o         (psum_w[i+1][j])
            );
        end
    end

    // Baris paling atas: psum awal = 0
    // Output selalu dari baris paling bawah (selalu aktif karena K >= 1)
    for (genvar j = 0; j < MAX_SIZE; ++j) begin : g_edge
        assign psum_w[0][j]       = '0;
        assign valid_psum_w[0][j] = 1'b0;
        assign column_o[j]        = psum_w[MAX_SIZE][j];
        assign valid_col_o[j]     = valid_psum_w[MAX_SIZE][j];
    end

endmodule
