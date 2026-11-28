`timescale 1ns/1ps

// timer.sv — single programmable 32-bit timer APB slave.
//
// Functionality modelled after the PULP test-soc APB timer
//   work/miriscv/testsoc/apb_timer/timer.sv
// Copyright 2017 ETH Zurich and University of Bologna (reference, interface &
// register map), licensed under the Solderpad Hardware License v0.51
// (http://solderpad.org/licenses/SHL-0.51). This file is an independent clean
// implementation written for the 004-apb-timer task; it keeps the reference
// behaviour but restructures the combinational paths and adds an optional
// programmable PREADY wait-state so the master can be backpressured.
//
// Register map (word index = PADDR[3:2]; byte addresses 0x00/0x04/0x08):
//   0x00 REG_TIMER      RW  32-bit free-running counter
//   0x04 REG_TIMER_CTRL RW  bit0 ENABLE, bits[5:3] PRESCALER[2:0]
//   0x08 REG_CMP        RW  compare register (writing resets TIMER)
//
// irq_o:
//   [0] overflow  : TIMER == 32'hFFFF_FFFF
//   [1] compare   : CMP != 0 && TIMER == CMP

module timer
#(
    parameter APB_ADDR_WIDTH = 12,

    // Number of APB wait-states inserted before PREADY after an access in
    // the ACCESS phase. 0 => always ready (reference behaviour PREADY=1).
    // >0 models a slow slave so the master BFM can be backpressured. This is
    // a simulation helper; it is left at 0 during synthesis/power-on.
    parameter PREADY_WAIT = 0
)
(
    input  logic                      HCLK,
    input  logic                      HRESETn,
    input  logic [APB_ADDR_WIDTH-1:0] PADDR,
    input  logic               [31:0] PWDATA,
    input  logic                      PWRITE,
    input  logic                      PSEL,
    input  logic                      PENABLE,
    output logic               [31:0] PRDATA,
    output logic                      PREADY,
    output logic                      PSLVERR,

    output logic                [1:0] irq_o
);

    localparam int REG_TIMER      = 0;
    localparam int REG_TIMER_CTRL = 1;
    localparam int REG_CMP        = 2;

    localparam int ENABLE_BIT         = 0;
    localparam int PRESCALER_STARTBIT = 3;
    localparam int PRESCALER_STOPBIT  = 5;

    logic [31:0] regs_q[3];
    logic [31:0] prescaler_q;

    // Word-aligned APB register index.
    logic [1:0] reg_idx;
    assign reg_idx = PADDR[3:2];

    // ------------------------------------------------------------------
    // PREADY wait-state generation.
    // The slave inserts PREADY_WAIT cycles of PREADY=0 once per access,
    // then completes with PREADY=1. PSEL&&PENABLE is held by the master
    // throughout (standard APB), so the mux/read/write logic below uses
    // PSEL&&PENABLE as the enable.
    // ------------------------------------------------------------------
    logic [7:0] remain;
    logic       serving;

    always_ff @(posedge HCLK, negedge HRESETn) begin
        if (!HRESETn) begin
            serving <= 1'b0;
            remain  <= 8'h00;
        end else if (PREADY) begin
            serving <= 1'b0;
            remain  <= 8'h00;
        end else if (PSEL && PENABLE && !serving) begin
            // Enter ACCESS phase: reserve wait states for this access.
            serving <= 1'b1;
            remain  <= PREADY_WAIT;
        end else if (serving && |remain) begin
            // Count down the inserted wait states.
            remain <= remain - 1;
        end
    end

    assign PREADY  = (PREADY_WAIT == 0) ? 1'b1 : (~serving || (|remain == 0));
    assign PSLVERR = 1'b0;

    // ------------------------------------------------------------------
    // Interrupt generation (combinational, from current register values).
    // ------------------------------------------------------------------
    always_comb begin
        irq_o = 2'b0;
        if (regs_q[REG_TIMER] == 32'hFFFF_FFFF)
            irq_o[0] = 1'b1;
        if (regs_q[REG_CMP] != 32'b0 && regs_q[REG_TIMER] == regs_q[REG_CMP])
            irq_o[1] = 1'b1;
    end

    // ------------------------------------------------------------------
    // Counter advance + register writes.
    // ------------------------------------------------------------------
    wire [2:0] prescaler_val = regs_q[REG_TIMER_CTRL][PRESCALER_STOPBIT:PRESCALER_STARTBIT];
    wire enable = regs_q[REG_TIMER_CTRL][ENABLE_BIT];
    wire presc  = prescaler_val != 3'd0;

    always_ff @(posedge HCLK, negedge HRESETn) begin
        if (!HRESETn) begin
            regs_q[REG_TIMER]      <= '0;
            regs_q[REG_TIMER_CTRL] <= '0;
            regs_q[REG_CMP]        <= '0;
            prescaler_q            <= '0;
        end else begin
            // APB write takes priority: perform it first (registered).
            if (PSEL && PENABLE && PWRITE && PREADY) begin
                case (reg_idx)
                    2'd0: regs_q[REG_TIMER] <= PWDATA;
                    2'd1: regs_q[REG_TIMER_CTRL] <= PWDATA;
                    2'd2: begin
                        regs_q[REG_CMP]   <= PWDATA;
                        regs_q[REG_TIMER] <= '0;
                    end
                    default: ;
                endcase
            end

            // Counter advance unless an interrupt resets it this cycle.
            if (irq_o[0] || irq_o[1]) begin
                regs_q[REG_TIMER] <= '0;
            end else if (enable) begin
                if (presc) begin
                    if (prescaler_q == prescaler_val) begin
                        regs_q[REG_TIMER] <= regs_q[REG_TIMER] + 1;
                        prescaler_q <= '0;
                    end else begin
                        prescaler_q <= prescaler_q + 1;
                    end
                end else begin
                    regs_q[REG_TIMER] <= regs_q[REG_TIMER] + 1;
                end
            end
        end
    end

    // ------------------------------------------------------------------
    // Read mux.
    // ------------------------------------------------------------------
    always_comb begin
        PRDATA = '0;
        if (PSEL && PENABLE && !PWRITE && PREADY) begin
            case (reg_idx)
                2'd0: PRDATA = regs_q[REG_TIMER];
                2'd1: PRDATA = regs_q[REG_TIMER_CTRL];
                2'd2: PRDATA = regs_q[REG_CMP];
                default: ;
            endcase
        end
    end

endmodule