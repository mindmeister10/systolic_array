`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Author          : Ahmad Ramadhan
//
// Design Name     : systolic_array
// Module Name     : systolic_array_pkg
// Project Name    : Matrix multiplication for transformer architecture
// Description     : Parameter, tipe, dan register map bersama.
//
//   Operasi:  C[M x N] = round_sat( A[M x K] * W[K x N] >>> SHIFT )
//     - A, W, C   : signed DW-bit, row-major di memori (byte address, little-endian)
//     - alamat elemen [r][c] = base + r*ld + c*EB   (base, ld dalam byte, kelipatan EB)
//     - K, N      : 1 .. MAX_SIZE   (baris / kolom PE yang aktif)
//     - M         : 1 .. MAX_M      (jumlah baris A yang di-stream)
//////////////////////////////////////////////////////////////////////////////////

package systolic_array_pkg;

    // ------------------------------------------------------------------
    // Datapath
    // ------------------------------------------------------------------
    parameter int unsigned DW        = 16;                          // lebar elemen A, W, C
    parameter int unsigned MAX_SIZE  = 16;                          // array PE MAX_SIZE x MAX_SIZE
    parameter int unsigned MAX_M     = 64;                          // kedalaman Buffer A / C
    parameter int unsigned PSUM_W    = 2*DW + $clog2(MAX_SIZE);     // akumulasi MAX_SIZE produk tanpa overflow
    parameter int unsigned CFG_WIDTH = $clog2(MAX_SIZE+1);          // menampung nilai 1..MAX_SIZE
    parameter int unsigned M_WIDTH   = $clog2(MAX_M+1);             // menampung nilai 1..MAX_M
    parameter int unsigned SHIFT_W   = 5;                           // shift output 0..31
    parameter int unsigned BANK_W    = $clog2(MAX_SIZE);            // index bank (16 bank)
    parameter int unsigned IDX_W     = $clog2(MAX_M);               // index entri di dalam bank

    typedef logic [DW-1:0]     data_t;
    typedef logic [PSUM_W-1:0] psum_t;
    typedef data_t [MAX_SIZE-1:0] row_t;                            // satu baris / vektor 16 elemen
    typedef psum_t [MAX_SIZE-1:0] psum_row_t;

    // ------------------------------------------------------------------
    // Memory interface
    // ------------------------------------------------------------------
    parameter int unsigned AW         = 32;                         // byte address
    parameter int unsigned EB         = DW / 8;                     // byte per elemen
    parameter int unsigned EB_SHIFT   = $clog2(EB);
    parameter int unsigned FIFO_DEPTH = 8;                          // maksimum read outstanding

    // Alamat lokal tujuan data hasil read (disimpan di FIFO addr_local)
    typedef struct packed {
        logic              is_w;    // 1: Buffer W, 0: Buffer A
        logic [BANK_W-1:0] bank;
        logic [IDX_W-1:0]  idx;
    } laddr_t;

    // ------------------------------------------------------------------
    // Register map (byte address, register 32-bit)
    // ------------------------------------------------------------------
    parameter int unsigned REG_AW = 8;

    localparam logic [REG_AW-1:0] REG_CTRL   = 8'h00;  // [0] start (W1, self-clear)
    localparam logic [REG_AW-1:0] REG_STATUS = 8'h04;  // [0] busy [1] done [2] err (RO)
    localparam logic [REG_AW-1:0] REG_CFG_M  = 8'h08;  // 1..MAX_M
    localparam logic [REG_AW-1:0] REG_CFG_K  = 8'h0C;  // 1..MAX_SIZE
    localparam logic [REG_AW-1:0] REG_CFG_N  = 8'h10;  // 1..MAX_SIZE
    localparam logic [REG_AW-1:0] REG_SHIFT  = 8'h14;  // 0..31
    localparam logic [REG_AW-1:0] REG_ADDR_A = 8'h18;  // base address A (byte, kelipatan EB)
    localparam logic [REG_AW-1:0] REG_ADDR_W = 8'h1C;  // base address W (byte, kelipatan EB)
    localparam logic [REG_AW-1:0] REG_ADDR_C = 8'h20;  // base address C (byte, kelipatan EB)
    localparam logic [REG_AW-1:0] REG_LD_A   = 8'h24;  // stride baris A (byte, kelipatan EB)
    localparam logic [REG_AW-1:0] REG_LD_W   = 8'h28;  // stride baris W (byte, kelipatan EB)
    localparam logic [REG_AW-1:0] REG_LD_C   = 8'h2C;  // stride baris C (byte, kelipatan EB)
    localparam logic [REG_AW-1:0] REG_CYCLES = 8'h30;  // jumlah cycle run terakhir (RO)

endpackage
