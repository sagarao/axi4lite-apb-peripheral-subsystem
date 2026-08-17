`timescale 1ns / 1ps
module pwm_apb_wrapper (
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
    output logic pwm_out
);

    localparam logic [1:0] ADDR_CTRL = 2'b00;  // 0x00
    localparam logic [1:0] ADDR_PERIOD = 2'b01;  // 0x04
    localparam logic [1:0] ADDR_DUTY = 2'b10;  // 0x08
    localparam logic [1:0] ADDR_STATUS = 2'b11;  // 0x0C

    wire [1:0] reg_sel = paddr[3:2];

    wire valid_reg = (paddr[7:0] == 8'h00) || (paddr[7:0] == 8'h04) ||
                      (paddr[7:0] == 8'h08) || (paddr[7:0] == 8'h0C);

    logic [31:0] period_reg;
    logic [31:0] duty_reg;
    logic start;
    logic running;

    assign pready = 1'b1;

    wire write_commit = psel && penable && pwrite;

    always_ff @(posedge clk) begin
        if (rst) begin
            period_reg <= 32'd0;
            duty_reg <= 32'd0;
        end
        else if (write_commit && valid_reg && (reg_sel == ADDR_PERIOD)) begin
            period_reg <= pwdata;
        end
        else if (write_commit && valid_reg && (reg_sel == ADDR_DUTY)) begin
            duty_reg <= pwdata;
        end
    end

    assign start = write_commit && valid_reg && (reg_sel == ADDR_CTRL) && pwdata[0];

    assign pslverr = psel && penable && !valid_reg;

    always_comb begin
        if (!valid_reg) begin
            prdata = 32'd0;
        end
        else begin
            case (reg_sel)
                ADDR_CTRL: prdata = 32'd0;
                ADDR_PERIOD: prdata = period_reg;
                ADDR_DUTY: prdata = duty_reg;
                ADDR_STATUS: prdata = {31'd0, running};
                default: prdata = 32'd0;
            endcase
        end
    end

    pwm_core u_pwm_core (
        .clk (clk),
        .rst (rst),
        .start (start),
        .period (period_reg),
        .duty (duty_reg),
        .pwm_out (pwm_out),
        .running (running)
    );

endmodule
