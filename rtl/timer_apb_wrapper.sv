`timescale 1ns / 1ps
module timer_apb_wrapper (
    input  logic clk,
    input  logic rst,
    input  logic psel,
    input  logic penable,
    input  logic [31:0] paddr,
    input  logic [31:0] pwdata,
    input  logic pwrite,
    output logic [31:0] prdata,
    output logic pready,
    output logic pslverr
);

    localparam logic [1:0] ADDR_CTRL = 2'b00;  // 0x00
    localparam logic [1:0] ADDR_RELOAD = 2'b01;  // 0x04
    localparam logic [1:0] ADDR_COUNT = 2'b10;  // 0x08
    localparam logic [1:0] ADDR_STATUS = 2'b11;  // 0x0C

    wire [1:0] reg_sel = paddr[3:2];

    wire valid_reg = (paddr[7:0] == 8'h00) || (paddr[7:0] == 8'h04) ||
                      (paddr[7:0] == 8'h08) || (paddr[7:0] == 8'h0C);

    logic [31:0] reload_val_reg;
    logic start;
    logic [31:0] count;
    logic expired;

    assign pready = 1'b1;
    wire write_commit = psel && penable && pwrite;

    always_ff @(posedge clk) begin
        if (rst) begin
            reload_val_reg <= 32'd0;
        end
        else if (write_commit && valid_reg && (reg_sel == ADDR_RELOAD)) begin
            reload_val_reg <= pwdata;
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
                ADDR_RELOAD: prdata = reload_val_reg;
                ADDR_COUNT: prdata = count;
                ADDR_STATUS: prdata = {31'd0, expired};
                default: prdata = 32'd0;
            endcase
        end
    end

    timer_counter u_timer_counter (
        .clk (clk),
        .rst (rst),
        .start (start),
        .reload_val (reload_val_reg),
        .count (count),
        .expired (expired)
    );

endmodule
