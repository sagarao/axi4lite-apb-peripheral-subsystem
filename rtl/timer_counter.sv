`timescale 1ns / 1ps
module timer_counter (
    input  logic clk,
    input  logic rst,
    input  logic start,
    input  logic [31:0] reload_val,
    output logic [31:0] count,
    output logic expired
);

    typedef enum logic [1:0] {IDLE, RUNNING, DONE} state_t;
    state_t state;
    logic [31:0] next_count;
    assign next_count = count - 32'd1;

    always_ff @(posedge clk) begin
        if (rst) begin
            count <= 32'd0;
            expired <= 1'b0;
            state <= IDLE;
        end
        else if (start) begin
            if (reload_val == 32'd0) begin
                count <= 32'd0;
                expired <= 1'b1;
                state <= DONE;
            end
            else begin
                count <= reload_val;
                expired <= 1'b0;
                state <= RUNNING;
            end
        end
        else begin
            case (state)
                RUNNING: begin
                    if (next_count == 32'd0) begin
                        count <= 32'd0;
                        expired <= 1'b1;
                        state <= DONE;
                    end
                    else begin
                        count <= next_count;
                    end
                end

                IDLE: ;

                DONE: ;

                default: state <= IDLE;
            endcase
        end
    end

endmodule
