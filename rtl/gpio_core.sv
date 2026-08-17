`timescale 1ns / 1ps
module gpio_core (
    input  logic clk,
    input  logic rst,
    input  logic [7:0] dir_in,
    input  logic [7:0] dout_in,
    output logic [7:0] dout,
    output logic [7:0] din,
    input  logic [7:0] pin_in
);

    assign dout = dir_in & dout_in;
    logic [7:0] sync0, sync1;
    always_ff @(posedge clk) begin
        if (rst) begin
            sync0 <= 8'd0;
            sync1 <= 8'd0;
        end
        else begin
            sync0 <= pin_in;
            sync1 <= sync0;
        end
    end
    assign din = sync1;

endmodule
