`timescale 1ns / 1ps
module apb_addr_decoder (
    input  logic clk,
    input  logic rst,
    input  logic bridge_psel,
    input  logic [31:0] paddr,
    input  logic [31:0] pwdata,
    input  logic pwrite,
    input  logic penable,
    output logic psel_timer,
    output logic psel_gpio,
    output logic psel_pwm,
    input  logic pready_timer,
    input  logic pready_gpio,
    input  logic pready_pwm,
    input  logic [31:0] prdata_timer,
    input  logic [31:0] prdata_gpio,
    input  logic [31:0] prdata_pwm,
    input  logic pslverr_timer,
    input  logic pslverr_gpio,
    input  logic pslverr_pwm,
    output logic pready,
    output logic [31:0] prdata,
    output logic pslverr
);

    logic default_sel;

    assign psel_timer = bridge_psel && (paddr[9:8] == 2'b00);
    assign psel_gpio = bridge_psel && (paddr[9:8] == 2'b01);
    assign psel_pwm = bridge_psel && (paddr[9:8] == 2'b10);
    assign default_sel = bridge_psel && (paddr[9:8] == 2'b11);
    
    assign pready = psel_timer ? pready_timer :
                     psel_gpio ? pready_gpio :
                     psel_pwm ? pready_pwm :
                     default_sel ? 1'b1 : 1'b0;

    assign prdata = psel_timer ? prdata_timer :
                     psel_gpio ? prdata_gpio :
                     psel_pwm ? prdata_pwm : 32'd0;

    assign pslverr = psel_timer ? pslverr_timer :
                      psel_gpio ? pslverr_gpio :
                      psel_pwm ? pslverr_pwm :
                      default_sel ? 1'b1 : 1'b0;

endmodule
