`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Author          : Ahmad Ramadhan
//
// Design Name     : systolic_array
// Module Name     : reg_file
// Project Name    : Matrix multiplication for transformer architecture
// Tool Versions   : Vivado2023.2
// Description     : Register konfigurasi + status (map: lihat systolic_array_pkg).
//
//   Reg bus sederhana: transaksi saat reg_req_i = 1; tulis diterapkan di clock edge,
//   data baca dan reg_ack_o tersedia satu cycle kemudian.
//   Register konfigurasi tidak boleh diubah selama busy (tulisan diabaikan).
//
// Dependencies    : systolic_array_pkg.sv
//////////////////////////////////////////////////////////////////////////////////

module reg_file
    import systolic_array_pkg::*;
(
    input  logic                    clk_i,
    input  logic                    rst_ni,

    // Reg bus
    input  logic                    reg_req_i,
    input  logic                    reg_we_i,
    input  logic [REG_AW-1:0]       reg_addr_i,
    input  logic [31:0]             reg_wdata_i,
    output logic                    reg_ack_o,
    output logic [31:0]             reg_rdata_o,

    // Ke controller / datapath
    output logic                    start_o,        // pulse
    output logic                    cfg_ok_o,
    output logic [M_WIDTH-1:0]      cfg_m_o,
    output logic [CFG_WIDTH-1:0]    cfg_k_o,
    output logic [CFG_WIDTH-1:0]    cfg_n_o,
    output logic [SHIFT_W-1:0]      shift_o,
    output logic [AW-1:0]           addr_a_o,
    output logic [AW-1:0]           addr_w_o,
    output logic [AW-1:0]           addr_c_o,
    output logic [AW-1:0]           ld_a_o,
    output logic [AW-1:0]           ld_w_o,
    output logic [AW-1:0]           ld_c_o,

    // Dari controller
    input  logic                    busy_i,
    input  logic                    done_i,         // pulse
    input  logic                    err_i           // pulse
);

    logic [31:0] cfg_m_q, cfg_k_q, cfg_n_q, shift_q;
    logic [31:0] addr_a_q, addr_w_q, addr_c_q, ld_a_q, ld_w_q, ld_c_q;
    logic        done_q, err_q;
    logic [31:0] cycles_q;
    logic        wr, rd;

    assign wr = reg_req_i &&  reg_we_i;
    assign rd = reg_req_i && !reg_we_i;

    // Konfigurasi sah: 1 <= M <= MAX_M, 1 <= K, N <= MAX_SIZE,
    // base address dan stride rata ke ukuran elemen (EB byte)
    logic aligned;
    if (EB_SHIFT > 0) begin : g_align
        assign aligned = ~|{addr_a_q[EB_SHIFT-1:0], addr_w_q[EB_SHIFT-1:0], addr_c_q[EB_SHIFT-1:0],
                            ld_a_q[EB_SHIFT-1:0],   ld_w_q[EB_SHIFT-1:0],   ld_c_q[EB_SHIFT-1:0]};
    end else begin : g_no_align
        assign aligned = 1'b1;
    end

    assign cfg_ok_o = (cfg_m_q >= 1) && (cfg_m_q <= MAX_M)
                   && (cfg_k_q >= 1) && (cfg_k_q <= MAX_SIZE)
                   && (cfg_n_q >= 1) && (cfg_n_q <= MAX_SIZE)
                   && aligned;

    assign cfg_m_o  = M_WIDTH'(cfg_m_q);
    assign cfg_k_o  = CFG_WIDTH'(cfg_k_q);
    assign cfg_n_o  = CFG_WIDTH'(cfg_n_q);
    assign shift_o  = SHIFT_W'(shift_q);
    assign addr_a_o = AW'(addr_a_q);
    assign addr_w_o = AW'(addr_w_q);
    assign addr_c_o = AW'(addr_c_q);
    assign ld_a_o   = AW'(ld_a_q);
    assign ld_w_o   = AW'(ld_w_q);
    assign ld_c_o   = AW'(ld_c_q);

    always_ff @(posedge clk_i or negedge rst_ni) begin : regs
        if (!rst_ni) begin
            cfg_m_q  <= 32'd1;
            cfg_k_q  <= 32'd1;
            cfg_n_q  <= 32'd1;
            shift_q  <= '0;
            addr_a_q <= '0;
            addr_w_q <= '0;
            addr_c_q <= '0;
            ld_a_q   <= 32'(EB);
            ld_w_q   <= 32'(EB);
            ld_c_q   <= 32'(EB);
            start_o  <= 1'b0;
            done_q   <= 1'b0;
            err_q    <= 1'b0;
            cycles_q <= '0;
        end else begin
            start_o <= 1'b0;

            if (wr && !busy_i) begin
                unique case (reg_addr_i)
                    REG_CTRL: if (reg_wdata_i[0]) begin
                        start_o  <= 1'b1;
                        done_q   <= 1'b0;
                        err_q    <= 1'b0;
                        cycles_q <= '0;
                    end
                    REG_CFG_M:  cfg_m_q  <= reg_wdata_i;
                    REG_CFG_K:  cfg_k_q  <= reg_wdata_i;
                    REG_CFG_N:  cfg_n_q  <= reg_wdata_i;
                    REG_SHIFT:  shift_q  <= reg_wdata_i;
                    REG_ADDR_A: addr_a_q <= reg_wdata_i;
                    REG_ADDR_W: addr_w_q <= reg_wdata_i;
                    REG_ADDR_C: addr_c_q <= reg_wdata_i;
                    REG_LD_A:   ld_a_q   <= reg_wdata_i;
                    REG_LD_W:   ld_w_q   <= reg_wdata_i;
                    REG_LD_C:   ld_c_q   <= reg_wdata_i;
                    default: ;
                endcase
            end

            if (busy_i) cycles_q <= cycles_q + 1'b1;
            if (done_i) done_q   <= 1'b1;
            if (err_i)  err_q    <= 1'b1;
        end
    end

    // Read data (registered)
    always_ff @(posedge clk_i or negedge rst_ni) begin : rdata
        if (!rst_ni) begin
            reg_ack_o   <= 1'b0;
            reg_rdata_o <= '0;
        end else begin
            reg_ack_o <= reg_req_i;
            if (rd) begin
                unique case (reg_addr_i)
                    REG_STATUS: reg_rdata_o <= {29'b0, err_q, done_q, busy_i};
                    REG_CFG_M:  reg_rdata_o <= cfg_m_q;
                    REG_CFG_K:  reg_rdata_o <= cfg_k_q;
                    REG_CFG_N:  reg_rdata_o <= cfg_n_q;
                    REG_SHIFT:  reg_rdata_o <= shift_q;
                    REG_ADDR_A: reg_rdata_o <= addr_a_q;
                    REG_ADDR_W: reg_rdata_o <= addr_w_q;
                    REG_ADDR_C: reg_rdata_o <= addr_c_q;
                    REG_LD_A:   reg_rdata_o <= ld_a_q;
                    REG_LD_W:   reg_rdata_o <= ld_w_q;
                    REG_LD_C:   reg_rdata_o <= ld_c_q;
                    REG_CYCLES: reg_rdata_o <= cycles_q;
                    default:    reg_rdata_o <= '0;
                endcase
            end
        end
    end

endmodule
