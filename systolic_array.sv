`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Author          : Ahmad Ramadhan
//
// Design Name     : systolic_array
// Module Name     : systolic_array
// Project Name    : Matrix multiplication for transformer architecture
// Tool Versions   : Vivado2023.2
// Description     : Core systolic array lengkap (satu array fisik MAX_SIZE x MAX_SIZE,
//                   ukuran K x N dipilih runtime lewat port cfg_k_i / cfg_n_i):
//
//                     input skew (baris logis k ditunda k cycle)
//                     -> row map  : baris logis k -> baris fisik MAX_SIZE-K+k (diregister)
//                     -> systolic_core (K baris paling bawah aktif, sisanya psum = 0)
//                     -> output_stage (round/sat + deskew N-1-j)
//
//                   Weight baris logis k juga dimuat ke baris fisik MAX_SIZE-K+k.
//                   Satu baris A (a_row_i, a_valid_i) masuk per cycle; satu baris C
//                   keluar (c_row_o, c_valid_o) dengan latency K + N + 1 cycle.
//
//                   cfg_k_i / cfg_n_i harus stabil selama run (dijamin reg file: tidak
//                   bisa ditulis saat busy). Nilai turunannya diregister di sini.
//
// Dependencies    : systolic_array_pkg.sv, delay.sv, pe.sv, systolic_core.sv, output_stage.sv
//////////////////////////////////////////////////////////////////////////////////

module systolic_array
    import systolic_array_pkg::*;
(
    input  logic                    clk_i,
    input  logic                    rst_ni,

    // Configuration
    input  logic [CFG_WIDTH-1:0]    cfg_k_i,
    input  logic [CFG_WIDTH-1:0]    cfg_n_i,
    input  logic [SHIFT_W-1:0]      shift_i,

    // Weight load
    input  logic [MAX_SIZE-1:0]     w_load_row_i,
    input  row_t                    w_row_i,

    // Input A (satu baris per cycle, belum di-skew)
    input  logic                    a_valid_i,
    input  row_t                    a_row_i,

    // Output C (satu baris per cycle, semua kolom sejajar)
    output logic                    c_valid_o,
    output row_t                    c_row_o
);

    row_t                   a_skew;
    logic [MAX_SIZE-1:0]    a_skew_valid;
    row_t                   a_phys_q;
    logic [MAX_SIZE-1:0]    a_phys_valid_q;
    logic [MAX_SIZE-1:0]    w_load_phys;
    logic [BANK_W-1:0]      row_off_q;          // MAX_SIZE - K: baris fisik dari baris logis 0
    psum_row_t              column;
    logic [MAX_SIZE-1:0]    column_valid;

    // Input skew
    for (genvar i = 0; i < MAX_SIZE; ++i) begin : g_skew
        delay #(.DELAY(i)) u_skew (
            .clk_i   (clk_i),
            .rst_ni  (rst_ni),
            .ena     (1'b1),
            .valid_i (a_valid_i),
            .ff_i    (a_row_i[i]),
            .ff_o    (a_skew[i]),
            .valid_o (a_skew_valid[i])
        );
    end

    // ------------------------------------------------------------------
    // Row map: baris logis k -> baris fisik p = row_off + k
    // ------------------------------------------------------------------
    always_ff @(posedge clk_i or negedge rst_ni) begin : row_off_reg
        if (!rst_ni) row_off_q <= '0;
        else         row_off_q <= BANK_W'(MAX_SIZE - cfg_k_i);
    end

    for (genvar p = 0; p < MAX_SIZE; ++p) begin : g_map
        data_t a_sel;
        logic  v_sel;

        // Baris fisik p menerima baris logis k = p - row_off (jika p >= row_off)
        always_comb begin : sel
            a_sel = '0;
            v_sel = 1'b0;
            for (int k = 0; k <= p; k++) begin
                if (int'(row_off_q) + k == p) begin
                    a_sel = a_skew[k];
                    v_sel = a_skew_valid[k];
                end
            end
        end

        always_ff @(posedge clk_i) begin : a_map_data
            a_phys_q[p] <= a_sel;
        end

        always_ff @(posedge clk_i or negedge rst_ni) begin : a_map_valid
            if (!rst_ni) a_phys_valid_q[p] <= 1'b0;
            else         a_phys_valid_q[p] <= v_sel;
        end
    end

    // Weight load: one-hot baris logis -> baris fisik (data w_row_i per kolom, tidak berubah)
    assign w_load_phys = w_load_row_i << row_off_q;

    systolic_core u_core (
        .clk_i        (clk_i),
        .rst_ni       (rst_ni),
        .cfg_row_i    (cfg_k_i),
        .cfg_col_i    (cfg_n_i),
        .w_load_row_i (w_load_phys),
        .w_row_i      (w_row_i),
        .valid_a_i    (a_phys_valid_q),
        .a_vec_i      (a_phys_q),
        .valid_col_o  (column_valid),
        .column_o     (column)
    );

    output_stage u_out (
        .clk_i       (clk_i),
        .rst_ni      (rst_ni),
        .cfg_n_i     (cfg_n_i),
        .shift_i     (shift_i),
        .valid_col_i (column_valid),
        .column_i    (column),
        .valid_o     (c_valid_o),
        .c_row_o     (c_row_o)
    );

endmodule
