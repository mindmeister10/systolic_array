`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Author          : Ahmad Ramadhan
//
// Design Name     : systolic_array
// Module Name     : delay_var
// Project Name    : Matrix multiplication for transformer architecture
// Tool Versions   : Vivado2023.2
// Description     : Delay line dengan panjang runtime.
//                   ff_o = ff_i ditunda delay_i cycle (0 <= delay_i <= MAX_DELAY).
//
//   - MAX_DELAY (parameter) = panjang shift register yang disintesis
//   - delay_i   (port)      = tap yang dipakai saat runtime
//   Data tanpa reset -> dipetakan ke SRL16E/SRLC32E dengan alamat dinamis (A[3:0]),
//   sehingga biayanya sama dengan delay tetap. Valid di-reset (FF biasa).
//   delay_i hanya boleh berubah saat line kosong (tidak ada valid di dalamnya).
//
// Dependencies    : systolic_array_pkg.sv
//////////////////////////////////////////////////////////////////////////////////

module delay_var
    import systolic_array_pkg::data_t;
#(
    parameter  int unsigned MAX_DELAY = 15,
    localparam int unsigned SEL_W     = (MAX_DELAY > 0) ? $clog2(MAX_DELAY + 1) : 1,
    // Panjang shift register data dibulatkan ke 2^SEL_W (semua nilai alamat valid)
    localparam int unsigned DEPTH     = 1 << SEL_W
)(
    input  logic             clk_i,
    input  logic             rst_ni,
    input  logic             ena,
    input  logic [SEL_W-1:0] delay_i,

    input  logic             valid_i,
    input  data_t            ff_i,
    output data_t            ff_o,
    output logic             valid_o
);

    generate
        if (MAX_DELAY == 0) begin : g_pass
            assign ff_o    = ff_i;
            assign valid_o = valid_i;
        end else begin : g_pipe
            logic [SEL_W-1:0]     tap;            // delay_i - 1 (dipakai jika delay_i > 0)
            data_t                tap_data;
            logic [DEPTH-1:0]     pipe_valid_q;   // bit >= MAX_DELAY tidak terbaca -> dibuang synth

            assign tap = delay_i - 1'b1;

            // Data: satu shift register packed per bit, dibaca di alamat tap.
            // Pola ini yang dikenali Vivado sebagai SRL alamat dinamis
            // (array unpacked data_t [DEPTH] dipetakan ke FF + mux).
            for (genvar b = 0; b < $bits(data_t); b++) begin : g_bit
                logic [DEPTH-1:0] sr_q;

                always_ff @(posedge clk_i) begin : data_line
                    if (ena) sr_q <= {sr_q[DEPTH-2:0], ff_i[b]};
                end

                assign tap_data[b] = sr_q[tap];
            end

            // Valid: dengan reset (FF biasa)
            always_ff @(posedge clk_i or negedge rst_ni) begin : valid_line
                if (!rst_ni)  pipe_valid_q <= '0;
                else if (ena) pipe_valid_q <= {pipe_valid_q[DEPTH-2:0], valid_i};
            end

            // delay_i = 0 -> langsung, delay_i = d -> tap d-1
            assign ff_o    = (delay_i == '0) ? ff_i    : tap_data;
            assign valid_o = (delay_i == '0) ? valid_i : pipe_valid_q[tap];

            // synthesis translate_off
            always @(posedge clk_i) begin
                /* verilator lint_off CMPCONST */
                if (rst_ni && int'(delay_i) > int'(MAX_DELAY))
                    $error("delay_var: delay_i = %0d > MAX_DELAY = %0d", delay_i, MAX_DELAY);
                /* verilator lint_on CMPCONST */
            end
            // synthesis translate_on
        end
    endgenerate

endmodule
