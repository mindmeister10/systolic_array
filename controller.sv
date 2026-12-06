`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Author          : Ahmad Ramadhan
//
// Design Name     : systolic_array
// Module Name     : controller
// Project Name    : Matrix multiplication for transformer architecture
// Tool Versions   : Vivado2023.2
// Description     : FSM utama:  IDLE -> LOAD -> LOAD_W -> STREAM -> DRAIN -> STORE -> IDLE
//
//   LOAD   : AGU membaca W dan A dari memori ke Buffer W / Buffer A
//   LOAD_W : baris k Buffer W dimuat ke baris PE k (K cycle)
//   STREAM : baris m Buffer A di-stream ke array (M cycle)
//   DRAIN  : tunggu M baris C keluar dan ditulis ke Buffer C
//   STORE  : AGU menulis Buffer C ke memori
//
//   Start dengan konfigurasi tidak valid -> err_o (pulse), tidak menjalankan apa pun.
//
// Dependencies    : systolic_array_pkg.sv
//////////////////////////////////////////////////////////////////////////////////

module controller
    import systolic_array_pkg::*;
(
    input  logic                    clk_i,
    input  logic                    rst_ni,

    // Dari reg file
    input  logic                    start_i,
    input  logic                    cfg_ok_i,
    input  logic [M_WIDTH-1:0]      cfg_m_i,
    input  logic [CFG_WIDTH-1:0]    cfg_k_i,
    output logic                    busy_o,
    output logic                    done_o,         // pulse
    output logic                    err_o,          // pulse

    // AGU
    output logic                    agu_load_start_o,
    output logic                    agu_store_start_o,
    input  logic                    agu_done_i,

    // Buffer W -> weight load
    output logic                    bufw_rd_en_o,
    output logic [BANK_W-1:0]       bufw_rd_idx_o,
    output logic [MAX_SIZE-1:0]     w_load_row_o,

    // Buffer A -> stream
    output logic                    bufa_rd_en_o,
    output logic [IDX_W-1:0]        bufa_rd_idx_o,
    output logic                    a_valid_o,      // sejajar dengan data Buffer A

    // Output array -> Buffer C
    input  logic                    c_valid_i,
    output logic                    bufc_wr_en_o,
    output logic [IDX_W-1:0]        bufc_wr_idx_o
);

    typedef enum logic [2:0] {
        S_IDLE,
        S_LOAD,
        S_LOAD_W,
        S_STREAM,
        S_DRAIN,
        S_STORE
    } state_e;

    state_e                 state_q;
    logic [M_WIDTH-1:0]     cnt_q;          // index baris W (LOAD_W) / baris A (STREAM)
    logic [M_WIDTH-1:0]     out_cnt_q;      // jumlah baris C yang sudah diterima
    logic                   w_pending_q;    // data Buffer W tersedia cycle ini
    logic [BANK_W-1:0]      w_row_q;
    logic                   a_valid_q;

    logic                   last_w, last_a, out_done;

    assign last_w   = (cnt_q == M_WIDTH'(cfg_k_i) - 1'b1);
    assign last_a   = (cnt_q == cfg_m_i - 1'b1);
    assign out_done = (out_cnt_q == cfg_m_i);

    assign busy_o           = (state_q != S_IDLE);

    assign bufw_rd_en_o     = (state_q == S_LOAD_W);
    assign bufw_rd_idx_o    = BANK_W'(cnt_q);
    assign w_load_row_o     = w_pending_q ? (MAX_SIZE'(1) << w_row_q) : '0;

    assign bufa_rd_en_o     = (state_q == S_STREAM);
    assign bufa_rd_idx_o    = IDX_W'(cnt_q);
    assign a_valid_o        = a_valid_q;

    assign bufc_wr_en_o     = c_valid_i && ((state_q == S_STREAM) || (state_q == S_DRAIN));
    assign bufc_wr_idx_o    = IDX_W'(out_cnt_q);

    always_ff @(posedge clk_i or negedge rst_ni) begin : ctrl_fsm
        if (!rst_ni) begin
            state_q           <= S_IDLE;
            cnt_q             <= '0;
            out_cnt_q         <= '0;
            w_pending_q       <= 1'b0;
            w_row_q           <= '0;
            a_valid_q         <= 1'b0;
            agu_load_start_o  <= 1'b0;
            agu_store_start_o <= 1'b0;
            done_o            <= 1'b0;
            err_o             <= 1'b0;
        end else begin
            agu_load_start_o  <= 1'b0;
            agu_store_start_o <= 1'b0;
            done_o            <= 1'b0;
            err_o             <= 1'b0;

            // Buffer W / A punya latency baca 1 cycle
            w_pending_q <= bufw_rd_en_o;
            w_row_q     <= bufw_rd_idx_o;
            a_valid_q   <= bufa_rd_en_o;

            if (bufc_wr_en_o) out_cnt_q <= out_cnt_q + 1'b1;

            unique case (state_q)
                S_IDLE: if (start_i) begin
                    if (cfg_ok_i) begin
                        agu_load_start_o <= 1'b1;
                        state_q          <= S_LOAD;
                    end else begin
                        err_o            <= 1'b1;
                    end
                end

                S_LOAD: if (agu_done_i) begin
                    cnt_q   <= '0;
                    state_q <= S_LOAD_W;
                end

                S_LOAD_W: begin
                    if (last_w) begin
                        cnt_q     <= '0;
                        out_cnt_q <= '0;
                        state_q   <= S_STREAM;
                    end else begin
                        cnt_q <= cnt_q + 1'b1;
                    end
                end

                S_STREAM: begin
                    if (last_a) state_q <= S_DRAIN;
                    else        cnt_q   <= cnt_q + 1'b1;
                end

                S_DRAIN: if (out_done) begin
                    agu_store_start_o <= 1'b1;
                    state_q           <= S_STORE;
                end

                S_STORE: if (agu_done_i) begin
                    done_o  <= 1'b1;
                    state_q <= S_IDLE;
                end

                default: state_q <= S_IDLE;
            endcase
        end
    end

endmodule
