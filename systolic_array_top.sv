`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Author          : Ahmad Ramadhan
//
// Design Name     : systolic_array
// Module Name     : systolic_array_top
// Project Name    : Matrix multiplication for transformer architecture
// Tool Versions   : Vivado2023.2
// Description     : Top level: reg file, controller, AGU, FIFO addr_local,
//                   Buffer A / W / C, dan core systolic array.
//
//   Memory interface (byte address, satu elemen DW-bit per transaksi, alamat rata EB byte):
//     request : mem_req_o, mem_we_o, mem_addr_o, mem_wdata_o -> diterima saat mem_gnt_i = 1
//     respons : mem_rvalid_i, mem_rdata_i  (hanya untuk read, urutan sama dengan request)
//
// Dependencies    : systolic_array_pkg.sv, reg_file.sv, controller.sv, agu.sv, fifo.sv,
//                   buffer_in.sv, buffer_out.sv, systolic_array.sv (+ sub-module)
//////////////////////////////////////////////////////////////////////////////////

module systolic_array_top
    import systolic_array_pkg::*;
(
    input  logic                clk_i,
    input  logic                rst_ni,

    // Reg bus (host / testbench)
    input  logic                reg_req_i,
    input  logic                reg_we_i,
    input  logic [REG_AW-1:0]   reg_addr_i,
    input  logic [31:0]         reg_wdata_i,
    output logic                reg_ack_o,
    output logic [31:0]         reg_rdata_o,

    // Memory
    output logic                mem_req_o,
    output logic                mem_we_o,
    output logic [AW-1:0]       mem_addr_o,
    output data_t               mem_wdata_o,
    input  logic                mem_gnt_i,
    input  logic                mem_rvalid_i,
    input  data_t               mem_rdata_i,

    output logic                busy_o
);

    // ------------------------------------------------------------------
    // Signals
    // ------------------------------------------------------------------
    logic                   start, cfg_ok, done, err;
    logic [M_WIDTH-1:0]     cfg_m;
    logic [CFG_WIDTH-1:0]   cfg_k, cfg_n;
    logic [SHIFT_W-1:0]     shift;
    logic [AW-1:0]          addr_a, addr_w, addr_c, ld_a, ld_w, ld_c;

    logic                   agu_load_start, agu_store_start, agu_done, agu_busy;

    logic                   fifo_push, fifo_full, fifo_empty;
    laddr_t                 fifo_wdata, fifo_rdata;

    logic                   bufw_rd_en;
    logic [BANK_W-1:0]      bufw_rd_idx;
    row_t                   bufw_rd_vec;
    logic [MAX_SIZE-1:0]    w_load_row;

    logic                   bufa_rd_en;
    logic [IDX_W-1:0]       bufa_rd_idx;
    row_t                   bufa_rd_vec;
    logic                   a_valid;
    row_t                   a_row;

    logic                   c_valid;
    row_t                   c_row;
    logic                   bufc_wr_en;
    logic [IDX_W-1:0]       bufc_wr_idx;
    logic [MAX_SIZE-1:0]    col_mask, row_mask;

    logic                   bufc_rd_en;
    logic [BANK_W-1:0]      bufc_rd_bank;
    logic [IDX_W-1:0]       bufc_rd_idx;
    data_t                  bufc_rd_data;

    for (genvar i = 0; i < MAX_SIZE; ++i) begin : g_mask
        assign row_mask[i] = (i < cfg_k);
        assign col_mask[i] = (i < cfg_n);
        // Baris >= K tidak aktif; nolkan agar tidak ada data sampah masuk array
        assign a_row[i]    = row_mask[i] ? bufa_rd_vec[i] : '0;
    end

    // ------------------------------------------------------------------
    // Reg file
    // ------------------------------------------------------------------
    reg_file u_reg_file (
        .clk_i       (clk_i),
        .rst_ni      (rst_ni),
        .reg_req_i   (reg_req_i),
        .reg_we_i    (reg_we_i),
        .reg_addr_i  (reg_addr_i),
        .reg_wdata_i (reg_wdata_i),
        .reg_ack_o   (reg_ack_o),
        .reg_rdata_o (reg_rdata_o),
        .start_o     (start),
        .cfg_ok_o    (cfg_ok),
        .cfg_m_o     (cfg_m),
        .cfg_k_o     (cfg_k),
        .cfg_n_o     (cfg_n),
        .shift_o     (shift),
        .addr_a_o    (addr_a),
        .addr_w_o    (addr_w),
        .addr_c_o    (addr_c),
        .ld_a_o      (ld_a),
        .ld_w_o      (ld_w),
        .ld_c_o      (ld_c),
        .busy_i      (busy_o),
        .done_i      (done),
        .err_i       (err)
    );

    // ------------------------------------------------------------------
    // Controller
    // ------------------------------------------------------------------
    controller u_controller (
        .clk_i             (clk_i),
        .rst_ni            (rst_ni),
        .start_i           (start),
        .cfg_ok_i          (cfg_ok),
        .cfg_m_i           (cfg_m),
        .cfg_k_i           (cfg_k),
        .busy_o            (busy_o),
        .done_o            (done),
        .err_o             (err),
        .agu_load_start_o  (agu_load_start),
        .agu_store_start_o (agu_store_start),
        .agu_done_i        (agu_done),
        .bufw_rd_en_o      (bufw_rd_en),
        .bufw_rd_idx_o     (bufw_rd_idx),
        .w_load_row_o      (w_load_row),
        .bufa_rd_en_o      (bufa_rd_en),
        .bufa_rd_idx_o     (bufa_rd_idx),
        .a_valid_o         (a_valid),
        .c_valid_i         (c_valid),
        .bufc_wr_en_o      (bufc_wr_en),
        .bufc_wr_idx_o     (bufc_wr_idx)
    );

    // ------------------------------------------------------------------
    // Address Generation Unit
    // ------------------------------------------------------------------
    agu u_agu (
        .clk_i          (clk_i),
        .rst_ni         (rst_ni),
        .load_start_i   (agu_load_start),
        .store_start_i  (agu_store_start),
        .done_o         (agu_done),
        .busy_o         (agu_busy),
        .cfg_m_i        (cfg_m),
        .cfg_k_i        (cfg_k),
        .cfg_n_i        (cfg_n),
        .addr_a_i       (addr_a),
        .addr_w_i       (addr_w),
        .addr_c_i       (addr_c),
        .ld_a_i         (ld_a),
        .ld_w_i         (ld_w),
        .ld_c_i         (ld_c),
        .mem_req_o      (mem_req_o),
        .mem_we_o       (mem_we_o),
        .mem_addr_o     (mem_addr_o),
        .mem_wdata_o    (mem_wdata_o),
        .mem_gnt_i      (mem_gnt_i),
        .fifo_push_o    (fifo_push),
        .fifo_wdata_o   (fifo_wdata),
        .fifo_full_i    (fifo_full),
        .fifo_empty_i   (fifo_empty),
        .bufc_rd_en_o   (bufc_rd_en),
        .bufc_rd_bank_o (bufc_rd_bank),
        .bufc_rd_idx_o  (bufc_rd_idx),
        .bufc_rd_data_i (bufc_rd_data)
    );

    // ------------------------------------------------------------------
    // FIFO addr_local: di-pop setiap respons baca datang
    // ------------------------------------------------------------------
    fifo #(
        .WIDTH ($bits(laddr_t)),
        .DEPTH (FIFO_DEPTH)
    ) u_fifo_addr_local (
        .clk_i   (clk_i),
        .rst_ni  (rst_ni),
        .push_i  (fifo_push),
        .wdata_i (fifo_wdata),
        .full_o  (fifo_full),
        .pop_i   (mem_rvalid_i),
        .rdata_o (fifo_rdata),
        .empty_o (fifo_empty)
    );

    // ------------------------------------------------------------------
    // Buffer A (bank = k, idx = m) dan Buffer W (bank = n, idx = k)
    // ------------------------------------------------------------------
    buffer_in #(.DEPTH(MAX_M)) u_buf_a (
        .clk_i     (clk_i),
        .wr_en_i   (mem_rvalid_i && !fifo_rdata.is_w),
        .wr_bank_i (fifo_rdata.bank),
        .wr_idx_i  (fifo_rdata.idx),
        .wr_data_i (mem_rdata_i),
        .rd_en_i   (bufa_rd_en),
        .rd_idx_i  (bufa_rd_idx),
        .rd_vec_o  (bufa_rd_vec)
    );

    buffer_in #(.DEPTH(MAX_SIZE)) u_buf_w (
        .clk_i     (clk_i),
        .wr_en_i   (mem_rvalid_i && fifo_rdata.is_w),
        .wr_bank_i (fifo_rdata.bank),
        .wr_idx_i  (fifo_rdata.idx[BANK_W-1:0]),
        .wr_data_i (mem_rdata_i),
        .rd_en_i   (bufw_rd_en),
        .rd_idx_i  (bufw_rd_idx),
        .rd_vec_o  (bufw_rd_vec)
    );

    // ------------------------------------------------------------------
    // Core systolic array (+ skew, round/sat, deskew)
    // ------------------------------------------------------------------
    systolic_array u_systolic_array (
        .clk_i        (clk_i),
        .rst_ni       (rst_ni),
        .cfg_k_i      (cfg_k),
        .cfg_n_i      (cfg_n),
        .shift_i      (shift),
        .w_load_row_i (w_load_row),
        .w_row_i      (bufw_rd_vec),
        .a_valid_i    (a_valid),
        .a_row_i      (a_row),
        .c_valid_o    (c_valid),
        .c_row_o      (c_row)
    );

    // ------------------------------------------------------------------
    // Buffer C (bank = n, idx = m)
    // ------------------------------------------------------------------
    buffer_out #(.DEPTH(MAX_M)) u_buf_c (
        .clk_i     (clk_i),
        .wr_en_i   (bufc_wr_en),
        .wr_idx_i  (bufc_wr_idx),
        .wr_mask_i (col_mask),
        .wr_vec_i  (c_row),
        .rd_en_i   (bufc_rd_en),
        .rd_bank_i (bufc_rd_bank),
        .rd_idx_i  (bufc_rd_idx),
        .rd_data_o (bufc_rd_data)
    );

endmodule
