`timescale 1ns / 1ps
module axi_apb_subsystem (
    input  logic clk,
    input  logic rst,
    input  logic [31:0] awaddr,
    input  logic awvalid,
    output logic awready,
    input  logic [31:0] wdata,
    input  logic [3:0]  wstrb,
    input  logic wvalid,
    output logic wready,
    output logic [1:0]  bresp,
    output logic bvalid,
    input  logic bready,
    input  logic [31:0] araddr,
    input  logic arvalid,
    output logic arready,
    output logic [31:0] rdata,
    output logic [1:0]  rresp,
    output logic rvalid,
    input  logic rready,
    input  logic [7:0]  gpio_pin_in,
    output logic [7:0]  gpio_dout,
    output logic pwm_out
);
// Bridge <-> Decoder APB bus (the single generic bus the bridge drives)
    logic [31:0] apb_paddr;
    logic [31:0] apb_pwdata;
    logic apb_pwrite;
    logic apb_psel;
    logic apb_penable;
    logic [31:0] apb_prdata;
    logic apb_pready;
    logic apb_pslverr;
// Decoder -> per-peripheral select (one-hot, at most one high)
    logic psel_timer;
    logic psel_gpio;
    logic psel_pwm;
// Timer wrapper -> Decoder response
    logic [31:0] prdata_timer;
    logic pready_timer;
    logic pslverr_timer;
// GPIO wrapper -> Decoder response
    logic [31:0] prdata_gpio;
    logic pready_gpio;
    logic pslverr_gpio;
 // PWM wrapper -> Decoder response
    logic [31:0] prdata_pwm;
    logic pready_pwm;
    logic pslverr_pwm;
    
    axi2apb_bridge u_bridge (
        .clk  (clk),
        .rst  (rst),
        .awaddr (awaddr),
        .awvalid (awvalid),
        .awready (awready),
        .wdata (wdata),
        .wstrb (wstrb),
        .wvalid (wvalid),
        .wready (wready),
        .bresp (bresp),
        .bvalid (bvalid),
        .bready (bready),
        .araddr (araddr),
        .arvalid (arvalid),
        .arready (arready),
        .rdata (rdata),
        .rresp (rresp),
        .rvalid (rvalid),
        .rready (rready),
        .paddr (apb_paddr),
        .pwdata (apb_pwdata),
        .pwrite (apb_pwrite),
        .psel (apb_psel),
        .penable (apb_penable),
        .prdata (apb_prdata),
        .pready (apb_pready),
        .pslverr (apb_pslverr)
    );
    
    apb_addr_decoder u_decoder(
    .clk (clk),
    .rst (rst),
    .bridge_psel (apb_psel),
    .paddr (apb_paddr),
    .pwdata (apb_pwdata),
    .pwrite (apb_pwrite),
    .penable (apb_penable),
    .psel_timer (psel_timer),
    .psel_gpio (psel_gpio),
    .psel_pwm (psel_pwm),
    .pready_timer (pready_timer),
    .prdata_timer (prdata_timer),
    .pslverr_timer (pslverr_timer),
    .pready_gpio (pready_gpio),
    .prdata_gpio (prdata_gpio),
    .pslverr_gpio (pslverr_gpio),
    .pready_pwm (pready_pwm),
    .prdata_pwm (prdata_pwm),
    .pslverr_pwm (pslverr_pwm),
    .pready (apb_pready),
    .prdata (apb_prdata),
    .pslverr (apb_pslverr)
    );
    
    timer_apb_wrapper u_twrapper(
    .clk (clk),
    .rst (rst),
    .psel (psel_timer),
    .penable (apb_penable),
    .paddr (apb_paddr),
    .pwdata (apb_pwdata),
    .pwrite (apb_pwrite),
    .prdata (prdata_timer),
    .pready (pready_timer),
    .pslverr (pslverr_timer)
    );
    
    gpio_apb_wrapper u_gpio_wrapper (
        .clk (clk),
        .rst (rst),
        .psel (psel_gpio),
        .penable (apb_penable),
        .paddr (apb_paddr),
        .pwdata (apb_pwdata),
        .pwrite (apb_pwrite),
        .prdata (prdata_gpio),
        .pready (pready_gpio),
        .pslverr (pslverr_gpio),
        .pin_in (gpio_pin_in),   
        .dout (gpio_dout)      
    );
    pwm_apb_wrapper u_pwm_wrapper (
        .clk (clk),
        .rst (rst),
        .psel (psel_pwm),
        .penable (apb_penable),
        .paddr (apb_paddr),
        .pwdata (apb_pwdata),
        .pwrite (apb_pwrite),
        .prdata (prdata_pwm),
        .pready (pready_pwm),
        .pslverr (pslverr_pwm),
        .pwm_out (pwm_out)       
    );
    
endmodule