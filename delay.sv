`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Author          : Ahmad Ramadhan
//
// Create Date     : 01.12.2026 22:03:13
// Design Name     : systolic_array
// Module Name     : delay
// Project Name    : Systolic array for transformer architecture
// Target Devices  : 
// Tool Versions   : Vivado2023.2
// Description     : delay line, ff_o = ff_i delayed by DELAY clock cycles (ena = shift enable)
//
// Dependencies    : systolic_array_pkg.sv
//////////////////////////////////////////////////////////////////////////////////

module delay 
    import systolic_array_pkg::data_t;
#(
    parameter int unsigned DELAY = 0
)(
    input logic clk_i,
    input logic rst_ni,
    input logic ena,
    
    input logic     valid_i,
    input data_t    ff_i,
    output data_t   ff_o,
    output logic valid_o
);
    
    // DELAY-deep shift register (delay line); shifts only when ena = 1
    generate
        if (DELAY == 0) begin : g_pass
            assign ff_o = ff_i;
            assign valid_o = valid_i;
        end else begin : g_pipe
            data_t pipe_q [DELAY];
            logic pipe_valid_q[DELAY];


            always_ff @(posedge clk_i) begin 
                if (ena) begin 
                    pipe_q[0] <= ff_i;
                    for (int k = 1; k < DELAY; ++k)
                        pipe_q[k] <= pipe_q[k-1];
                end 
            end 

            always_ff @(posedge clk_i or negedge rst_ni) begin : delay_line
                if (!rst_ni) begin
                    foreach (pipe_valid_q[k]) pipe_valid_q[k] <= '0;
                end else if (ena) begin
                    pipe_valid_q[0] <= valid_i;
                    for (int k = 1; k < DELAY; k++) 
                        pipe_valid_q[k] <= pipe_valid_q[k-1];
                end
            end

            assign ff_o = pipe_q[DELAY-1];
            assign valid_o = pipe_valid_q[DELAY-1];
        end
    endgenerate

endmodule
