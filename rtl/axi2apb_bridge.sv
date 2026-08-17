`timescale 1ns / 1ps
module axi2apb_bridge (
    input  logic clk,
    input  logic rst,
    input  logic [31:0] awaddr,
    input  logic awvalid,
    output logic awready,
    input  logic [31:0] wdata,
    input  logic [3:0] wstrb,
    input  logic wvalid,
    output logic wready,
    output logic [1:0] bresp,
    output logic bvalid,
    input  logic bready,
    input  logic [31:0] araddr,
    input  logic arvalid,
    output logic arready,
    output logic [31:0] rdata,
    output logic [1:0] rresp,
    output logic rvalid,
    input  logic rready,
    output logic [31:0] paddr,
    output logic [31:0] pwdata,
    output logic pwrite,
    output logic psel,
    output logic penable,
    input  logic [31:0] prdata,
    input  logic pready,
    input  logic pslverr
);

    typedef enum logic [2:0] {
        IDLE, WAIT_DATA, WAIT_ADDR, APB_SETUP, APB_ACCESS, WRITE_RESP, READ_SEND
    } state_t;
    state_t state;

    logic [31:0] awaddr_reg, araddr_reg, wdata_reg;
    logic is_write;
    logic pslverr_reg;
    logic [31:0] prdata_reg;

    localparam logic [1:0] RESP_OKAY = 2'b00;
    localparam logic [1:0] RESP_SLVERR = 2'b10;

    assign awready = (state == IDLE) || (state == WAIT_ADDR);
    assign wready = (state == IDLE) || (state == WAIT_DATA);
    assign arready = (state == IDLE) && !awvalid && !wvalid;
    assign paddr = is_write ? awaddr_reg : araddr_reg;
    assign pwdata = wdata_reg;
    assign pwrite = is_write;
    assign psel = (state == APB_SETUP) || (state == APB_ACCESS);
    assign penable = (state == APB_ACCESS);
    assign bresp = pslverr_reg ? RESP_SLVERR : RESP_OKAY;
    assign rresp = pslverr_reg ? RESP_SLVERR : RESP_OKAY;
    assign rdata = prdata_reg;

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            awaddr_reg <= '0;
            araddr_reg <= '0;
            wdata_reg <= '0;
            is_write <= 1'b0;
            pslverr_reg <= 1'b0;
            prdata_reg <= '0;
            bvalid <= 1'b0;
            rvalid <= 1'b0;
        end
        else begin
            case (state)
                IDLE: begin
                    if (awvalid && wvalid) begin
                        awaddr_reg <= awaddr;
                        wdata_reg <= wdata;
                        is_write <= 1'b1;
                        state <= APB_SETUP;
                    end
                    else if (awvalid) begin
                        awaddr_reg <= awaddr;
                        state <= WAIT_DATA;
                    end
                    else if (wvalid) begin
                        wdata_reg <= wdata;
                        state <= WAIT_ADDR;
                    end
                    else if (arvalid) begin
                        araddr_reg <= araddr;
                        is_write <= 1'b0;
                        state <= APB_SETUP;
                    end
                end

                WAIT_DATA: begin
                    if (wvalid) begin
                        wdata_reg <= wdata;
                        is_write <= 1'b1;
                        state <= APB_SETUP;
                    end
                end

                WAIT_ADDR: begin
                    if (awvalid) begin
                        awaddr_reg <= awaddr;
                        is_write <= 1'b1;
                        state <= APB_SETUP;
                    end
                end

                APB_SETUP: state <= APB_ACCESS;

                APB_ACCESS: begin
                    if (pready) begin
                        pslverr_reg <= pslverr;
                        if (!is_write) prdata_reg <= prdata;
                        if (is_write) begin
                            state <= WRITE_RESP;
                            bvalid <= 1'b1;
                        end
                        else begin
                            state <= READ_SEND;
                            rvalid <= 1'b1;
                        end
                    end
                end

                WRITE_RESP: begin
                    if (bready) begin
                        state <= IDLE;
                        bvalid <= 1'b0;
                    end
                end

                READ_SEND: begin
                    if (rready) begin
                        state <= IDLE;
                        rvalid <= 1'b0;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule
