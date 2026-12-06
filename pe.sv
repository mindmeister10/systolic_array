`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Author          : Ahmad Ramadhan
//
// Create Date     : 30.11.2026 22:15:47
// Design Name     : systolic_array
// Module Name     : pe
// Project Name    : Systolic Array reconfigurable
// Target Devices  :
// Tool Versions   : Vivado2023.2
// Description     : Processing element (weight-stationary).
//                   psum_o = psum_i + W * a_i  (signed), a diteruskan ke kanan.
//                   PE yang tidak aktif (row/col di luar konfigurasi) mem-bypass
//                   psum secara kombinasional ke bawah.
//
// Dependencies    : systolic_array_pkg.sv
//////////////////////////////////////////////////////////////////////////////////

module pe
    import systolic_array_pkg::*;
(
    input  logic    clk_i,
    input  logic    rst_ni,
    input  logic    row_ena_i,
    input  logic    col_ena_i,

    // Weight load
    input  logic    w_load_i,
    input  data_t   w_data_i,

    // Data A (horizontal)
    input  logic    valid_data_i,
    input  data_t   a_i,
    output logic    valid_data_o,
    output data_t   a_o,

    // Partial sum (vertikal)
    input  logic    valid_psum_i,
    input  psum_t   psum_i,
    output logic    valid_psum_o,
    output psum_t   psum_o
);

    logic                       ena;
    data_t                      weight_q;
    data_t                      a_q;
    psum_t                      psum_q;
    logic                       valid_data_q;
    logic                       valid_psum_q;
    logic signed [2*DW-1:0]     prod;
    psum_t                      prod_ext;

    assign ena      = row_ena_i && col_ena_i;
    assign prod     = $signed(weight_q) * $signed(a_i);
    assign prod_ext = {{(PSUM_W-2*DW){prod[2*DW-1]}}, prod};

    // Data path: tanpa reset (yang menentukan data sah adalah valid)
    always_ff @(posedge clk_i) begin : data_regs
        if (w_load_i) weight_q <= w_data_i;
        if (ena) begin
            a_q     <= a_i;
            psum_q  <= psum_i + prod_ext;
        end
    end

    // Valid: dengan reset
    always_ff @(posedge clk_i or negedge rst_ni) begin : valid_regs
        if (!rst_ni) begin
            valid_data_q <= 1'b0;
            valid_psum_q <= 1'b0;
        end else if (ena) begin
            valid_data_q <= valid_data_i;
            // psum hasil PE ini sah jika a yang dikalikan sah. Dalam aliran
            // systolic, psum_i dari atas selalu datang bersamaan dengan a_i.
            valid_psum_q <= valid_data_i;
        end
    end

    assign a_o          = ena ? a_q          : '0;
    assign valid_data_o = ena ? valid_data_q : 1'b0;
    assign psum_o       = ena ? psum_q       : psum_i;
    assign valid_psum_o = ena ? valid_psum_q : valid_psum_i;

endmodule
