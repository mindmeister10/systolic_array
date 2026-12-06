`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Author          : Ahmad Ramadhan
//
// Design Name     : systolic_array
// Module Name     : agu
// Project Name    : Matrix multiplication for transformer architecture
// Tool Versions   : Vivado2023.2
// Description     : Address Generation Unit (read + write).
//
//   LOAD  (load_start_i): baca W lalu A dari memori, satu elemen per request.
//         W[k][n] @ addr_w + k*ld_w + n*EB  -> Buffer W (bank n, idx k)
//         A[m][k] @ addr_a + m*ld_a + k*EB  -> Buffer A (bank k, idx m)
//         Tujuan lokal di-push ke FIFO addr_local saat request di-grant.
//         Request ditahan jika FIFO penuh. Selesai setelah semua respons kembali.
//
//   STORE (store_start_i): baca Buffer C lalu tulis ke memori.
//         C[m][n] -> addr_c + m*ld_c + n*EB   (1 elemen/cycle jika gnt selalu 1)
//
//   Semua alamat dalam byte; base dan stride (ld_*) dalam byte.
//
//   Handshake memori: request diterima pada clock edge saat mem_req_o & mem_gnt_i.
//   Alamat dihitung inkremental (tanpa pengali): alamat baris += ld setiap ganti baris.
//
// Dependencies    : systolic_array_pkg.sv
//////////////////////////////////////////////////////////////////////////////////

module agu
    import systolic_array_pkg::*;
(
    input  logic                    clk_i,
    input  logic                    rst_ni,

    // Command dari controller
    input  logic                    load_start_i,
    input  logic                    store_start_i,
    output logic                    done_o,         // pulse 1 cycle
    output logic                    busy_o,

    // Configuration
    input  logic [M_WIDTH-1:0]      cfg_m_i,
    input  logic [CFG_WIDTH-1:0]    cfg_k_i,
    input  logic [CFG_WIDTH-1:0]    cfg_n_i,
    input  logic [AW-1:0]           addr_a_i,
    input  logic [AW-1:0]           addr_w_i,
    input  logic [AW-1:0]           addr_c_i,
    input  logic [AW-1:0]           ld_a_i,
    input  logic [AW-1:0]           ld_w_i,
    input  logic [AW-1:0]           ld_c_i,

    // Memory request
    output logic                    mem_req_o,
    output logic                    mem_we_o,
    output logic [AW-1:0]           mem_addr_o,
    output data_t                   mem_wdata_o,
    input  logic                    mem_gnt_i,

    // FIFO addr_local
    output logic                    fifo_push_o,
    output laddr_t                  fifo_wdata_o,
    input  logic                    fifo_full_i,
    input  logic                    fifo_empty_i,

    // Buffer C read port
    output logic                    bufc_rd_en_o,
    output logic [BANK_W-1:0]       bufc_rd_bank_o,
    output logic [IDX_W-1:0]        bufc_rd_idx_o,
    input  data_t                   bufc_rd_data_i
);

    typedef enum logic [2:0] {
        S_IDLE,
        S_RD_W,     // request baca W
        S_RD_A,     // request baca A
        S_RD_WAIT,  // tunggu semua respons baca kembali
        S_WR        // store C
    } state_e;

    state_e                 state_q;

    // Walker 2D: (row_q, col_q) di dalam matriks rows_q x cols_q
    logic [M_WIDTH-1:0]     row_q, rows_q;
    logic [CFG_WIDTH-1:0]   col_q, cols_q;
    logic [AW-1:0]          row_addr_q;         // alamat elemen pertama baris saat ini
    logic                   last_elem;
    logic                   last_col;

    // Store path
    logic                   more_q;             // masih ada elemen C yang belum dibaca
    logic                   wr_valid_q;         // ada write request yang menunggu gnt
    logic [AW-1:0]          wr_addr_q;
    logic                   wr_accept;
    logic                   wr_issue;

    logic                   rd_fire;

    assign last_col  = (col_q == cols_q - 1'b1);
    assign last_elem = last_col && (row_q == rows_q - 1'b1);

    // ------------------------------------------------------------------
    // Read path
    // ------------------------------------------------------------------
    logic rd_phase;
    assign rd_phase = (state_q == S_RD_W) || (state_q == S_RD_A);
    assign rd_fire  = rd_phase && !fifo_full_i && mem_gnt_i;

    assign fifo_push_o       = rd_fire;
    assign fifo_wdata_o.is_w = (state_q == S_RD_W);
    // W: bank = n (kolom), idx = k (baris)  |  A: bank = k (kolom), idx = m (baris)
    assign fifo_wdata_o.bank = BANK_W'(col_q);
    assign fifo_wdata_o.idx  = IDX_W'(row_q);

    // ------------------------------------------------------------------
    // Write path
    // ------------------------------------------------------------------
    assign wr_accept = wr_valid_q && mem_gnt_i;
    assign wr_issue  = (state_q == S_WR) && more_q && (!wr_valid_q || wr_accept);

    assign bufc_rd_en_o   = wr_issue;
    assign bufc_rd_bank_o = BANK_W'(col_q);
    assign bufc_rd_idx_o  = IDX_W'(row_q);

    // ------------------------------------------------------------------
    // Memory request mux
    // ------------------------------------------------------------------
    assign mem_req_o   = (rd_phase && !fifo_full_i) || wr_valid_q;
    assign mem_we_o    = wr_valid_q;
    assign mem_addr_o  = wr_valid_q ? wr_addr_q : (row_addr_q + (AW'(col_q) << EB_SHIFT));
    assign mem_wdata_o = bufc_rd_data_i;          // stabil selama menunggu gnt
    assign busy_o      = (state_q != S_IDLE);

    // ------------------------------------------------------------------
    // Walker: maju satu elemen (pindah baris jika kolom terakhir)
    // ------------------------------------------------------------------
    task automatic walker_step(input logic [AW-1:0] ld);
        if (last_col) begin
            col_q      <= '0;
            row_q      <= row_q + 1'b1;
            row_addr_q <= row_addr_q + ld;
        end else begin
            col_q      <= col_q + 1'b1;
        end
    endtask

    task automatic walker_load(input logic [AW-1:0] base,
                               input logic [M_WIDTH-1:0] rows,
                               input logic [CFG_WIDTH-1:0] cols);
        row_q      <= '0;
        col_q      <= '0;
        row_addr_q <= base;
        rows_q     <= rows;
        cols_q     <= cols;
    endtask

    always_ff @(posedge clk_i or negedge rst_ni) begin : agu_fsm
        if (!rst_ni) begin
            state_q    <= S_IDLE;
            row_q      <= '0;
            col_q      <= '0;
            rows_q     <= '0;
            cols_q     <= '0;
            row_addr_q <= '0;
            more_q     <= 1'b0;
            wr_valid_q <= 1'b0;
            wr_addr_q  <= '0;
            done_o     <= 1'b0;
        end else begin
            done_o <= 1'b0;

            unique case (state_q)
                S_IDLE: begin
                    if (load_start_i) begin
                        walker_load(addr_w_i, M_WIDTH'(cfg_k_i), cfg_n_i);
                        state_q <= S_RD_W;
                    end else if (store_start_i) begin
                        walker_load(addr_c_i, cfg_m_i, cfg_n_i);
                        more_q  <= 1'b1;
                        state_q <= S_WR;
                    end
                end

                S_RD_W: if (rd_fire) begin
                    if (last_elem) begin
                        walker_load(addr_a_i, cfg_m_i, cfg_k_i);
                        state_q <= S_RD_A;
                    end else begin
                        walker_step(ld_w_i);
                    end
                end

                S_RD_A: if (rd_fire) begin
                    if (last_elem) state_q <= S_RD_WAIT;
                    else           walker_step(ld_a_i);
                end

                S_RD_WAIT: if (fifo_empty_i) begin
                    done_o  <= 1'b1;
                    state_q <= S_IDLE;
                end

                S_WR: begin
                    if (wr_issue) begin
                        // Buffer C dibaca cycle ini, data valid cycle berikutnya
                        wr_valid_q <= 1'b1;
                        wr_addr_q  <= row_addr_q + (AW'(col_q) << EB_SHIFT);
                        if (last_elem) more_q <= 1'b0;
                        else           walker_step(ld_c_i);
                    end else if (wr_accept) begin
                        wr_valid_q <= 1'b0;
                    end

                    if (!more_q && (!wr_valid_q || wr_accept)) begin
                        done_o  <= 1'b1;
                        state_q <= S_IDLE;
                    end
                end

                default: state_q <= S_IDLE;
            endcase
        end
    end

endmodule
