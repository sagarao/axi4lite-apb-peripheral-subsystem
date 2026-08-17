`timescale 1ns / 1ps
module pwm_core (
    input  logic clk,
    input  logic rst,
    input  logic start,
    input  logic [31:0] period,
    input  logic [31:0] duty,
    output logic pwm_out,
    output logic running
);

    logic [31:0] counter;
    logic [31:0] eff_duty;
    assign eff_duty = (duty > period) ? period : duty;
    assign pwm_out = running && (counter < eff_duty);
    always_ff @(posedge clk) begin
        if (rst) begin
            counter <= 32'd0;
            running <= 1'b0;
        end
        else if (start) begin
            if (period != 32'd0) begin
                counter <= 32'd0;
                running <= 1'b1;
            end
            else begin
                counter <= 32'd0;
                running <= 1'b0;
            end
        end
        else if (running) begin
            if (counter == period - 32'd1) begin
                counter <= 32'd0;
            end
            else begin
                counter <= counter + 32'd1;
            end
        end
    end

endmodule
