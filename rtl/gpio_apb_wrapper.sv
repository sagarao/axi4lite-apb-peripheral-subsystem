`timescale 1ns / 1ps
module gpio_apb_wrapper (
    input  logic clk,
    input  logic rst,
    input  logic psel,
    input  logic penable,
    input  logic [31:0] paddr,
    input  logic [31:0] pwdata,
    input  logic pwrite,
    output logic [31:0] prdata,
    output logic pready,
    output logic pslverr,
    input  logic [7:0] pin_in,
    output logic [7:0] dout
);

    localparam logic [1:0] ADDR_DIR = 2'b00;  // 0x00
    localparam logic [1:0] ADDR_OUT = 2'b01;  // 0x04
    localparam logic [1:0] ADDR_IN = 2'b10;  // 0x08
    wire [1:0] reg_sel = paddr[3:2];
    wire valid_reg = (paddr[7:0] == 8'h00) || (paddr[7:0] == 8'h04) || (paddr[7:0] == 8'h08);
    logic [7:0] dir_reg;
    logic [7:0] dout_reg;
    logic [7:0] din;
    assign pready = 1'b1;
    wire write_commit = psel && penable && pwrite;
    always_ff @(posedge clk) begin
        if (rst) begin
            dir_reg <= 8'd0;
            dout_reg <= 8'd0;
        end
        else if (write_commit && valid_reg && (reg_sel == ADDR_DIR)) begin
            dir_reg <= pwdata[7:0];
        end
        else if (write_commit && valid_reg && (reg_sel == ADDR_OUT)) begin
            dout_reg <= pwdata[7:0];
        end
    end

    assign pslverr = psel && penable && !valid_reg;

    always_comb begin
        if (!valid_reg) begin
            prdata = 32'd0;
        end
        else begin
            case (reg_sel)
                ADDR_DIR: prdata = {24'd0, dir_reg};
                ADDR_OUT: prdata = {24'd0, dout_reg};
                ADDR_IN: prdata = {24'd0, din};
                default: prdata = 32'd0;
            endcase
        end
    end

    gpio_core u_gpio_core (
        .clk (clk),
        .rst (rst),
        .dir_in (dir_reg),
        .dout_in (dout_reg),
        .dout (dout),
        .din (din),
        .pin_in (pin_in)
    );

endmodule
