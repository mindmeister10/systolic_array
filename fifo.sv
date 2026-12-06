`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Author          : Ahmad Ramadhan
//
// Design Name     : systolic_array
// Module Name     : fifo
// Project Name    : Matrix multiplication for transformer architecture
// Tool Versions   : Vivado2023.2
// Description     : FIFO sinkron first-word-fall-through (rdata_o = elemen terdepan).
//                   Dipakai sebagai FIFO addr_local: mencatat tujuan lokal setiap read
//                   yang sudah di-grant, di-pop saat r_valid datang (respons in-order).
//
// Dependencies    : -
//////////////////////////////////////////////////////////////////////////////////

module fifo #(
    parameter int unsigned WIDTH = 8,
    parameter int unsigned DEPTH = 8,               // harus pangkat 2
    localparam int unsigned PW   = $clog2(DEPTH)
)(
    input  logic                clk_i,
    input  logic                rst_ni,

    input  logic                push_i,
    input  logic [WIDTH-1:0]    wdata_i,
    output logic                full_o,

    input  logic                pop_i,
    output logic [WIDTH-1:0]    rdata_o,
    output logic                empty_o
);

    logic [WIDTH-1:0]   mem_q [DEPTH];
    logic [PW:0]        wr_ptr_q, rd_ptr_q;     // +1 bit untuk membedakan full / empty

    assign empty_o = (wr_ptr_q == rd_ptr_q);
    assign full_o  = (wr_ptr_q[PW-1:0] == rd_ptr_q[PW-1:0]) && (wr_ptr_q[PW] != rd_ptr_q[PW]);
    assign rdata_o = mem_q[rd_ptr_q[PW-1:0]];

    always_ff @(posedge clk_i) begin : fifo_ram
        if (push_i && !full_o) mem_q[wr_ptr_q[PW-1:0]] <= wdata_i;
    end

    always_ff @(posedge clk_i or negedge rst_ni) begin : fifo_ptr
        if (!rst_ni) begin
            wr_ptr_q <= '0;
            rd_ptr_q <= '0;
        end else begin
            if (push_i && !full_o)  wr_ptr_q <= wr_ptr_q + 1'b1;
            if (pop_i  && !empty_o) rd_ptr_q <= rd_ptr_q + 1'b1;
        end
    end

    // synthesis translate_off
    always @(posedge clk_i) begin
        if (rst_ni && push_i && full_o)  $error("[%m] push saat FIFO penuh");
        if (rst_ni && pop_i  && empty_o) $error("[%m] pop saat FIFO kosong");
    end
    // synthesis translate_on

endmodule
