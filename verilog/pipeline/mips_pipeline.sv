`default_nettype none

// Lab #3 - pipelined RISC processor.
// 5 stages: IF, ID, EX, MEM, WB, built on the same instruction set and control
// decoding as the Lab #2 single-cycle processor.
//
// Hazard handling (see the pre-lab: hazard detection + forwarding):
//   - Data hazard (R-type <- R-type/lw): resolved by forwarding from EX/MEM and
//     MEM/WB back to EX (forwarding_unit.sv).
//   - Load-use hazard (value used right after its lw): resolved with a 1-cycle
//     stall (hazard_detection_unit.sv) - PC and IF/ID are frozen and a bubble
//     is inserted into ID/EX.
//   - Control hazard, branches (beq/bne): predicted at fetch by a small BTB
//     (branch_predictor.sv, 2-bit saturating counters), replacing the old
//     static predict-not-taken scheme. The real outcome is only known at the
//     end of EX (from the ALU's Zero flag); a MISPREDICTION flushes the 2
//     younger instructions (in ID and IF) and retrains the predictor. A
//     correct guess costs nothing.
//   - Control hazard, jumps (j/jal/eret): resolved in ID (no register operand
//     needed), flushing the 1 younger instruction (in IF).
//   - Control hazard, jr: predicted at fetch by a small return-address stack
//     (return_address_stack.sv, pushed by jal, peeked/popped by a jr seen in
//     IF) instead of waiting in ID for $rs to be written back. The real target
//     is only known once $rs has been forwarded into EX (over the same
//     forwarding path every other instruction's first ALU operand uses). A
//     mismatch there is handled exactly like a branch misprediction: flush the
//     2 younger instructions and redirect to the real target. A correct RAS
//     prediction costs nothing; a wrong or missing one costs the same 2-cycle
//     flush an unpredicted jump would have to pay anyway, so it is never a
//     correctness bug, only a missed opportunity.
//   - Exceptions (Lab #3, section 5.4 bonus + docs/improvement.md #4): two
//     causes feed the same `exception_ex` mechanism. Arithmetic overflow
//     (R-type add/sub, or addi) is detected at the end of EX from the ALU's
//     overflow flag; illegal instructions (unrecognized opcode, or an R-type
//     funct that is not a known one) are detected in ID and carried into EX.
//     Either way it behaves like a taken branch to a fixed handler address:
//     flush the 2 younger instructions and suppress the offending
//     instruction's own register/memory write, so it never commits a bad
//     result. EPC/Cause are latched so the handler (or a testbench) can see
//     what happened. An `eret` instruction (the real MIPS encoding,
//     32'h42000018) resolves in ID like a jump, redirects to EPC+4 to resume
//     the interrupted program, and clears Cause back to "none".
//   - Structural hazard, data cache miss (data_cache.sv): a load that misses
//     stalls unconditionally. PC, IF/ID, ID/EX and EX/MEM all freeze (hold,
//     not flush: the same request must be presented to the cache every cycle,
//     and nothing waiting in the pipeline may be dropped) until the cache
//     reports ready. Meanwhile MEM/WB receives a bubble every cycle, because
//     MEM has no valid result. This has the highest priority of all: until
//     the resource it is waiting for is ready, nothing else can be trusted to
//     have resolved correctly.
//   - Priority for who drives the next PC: structural mem stall (highest) >
//     exception > misprediction (branch or jr) > stall (hold) > jump >
//     predicted next PC.
module mips_pipeline (
    input  logic        GClock,
    input  logic        GReset,
    input  logic [2:0]  ValueSelect,
    input  logic [2:0]  InstrSelect,
    output logic [31:0] MuxOut,
    output logic [31:0] InstructionOut,
    output logic        BranchOut,
    output logic        ZeroOut,
    output logic        MemWriteOut,
    output logic        RegWriteOut,
    output logic        ExceptionOut,
    output logic [31:0] EPCOut,
    output logic [1:0]  CauseOut,
    output logic        MispredictOut,
    output logic        MemStallOut
);

    // Exception handler address and cause codes (Lab #3 section 5.4 bonus + docs/improvement.md #4)
    localparam logic [31:0] EXC_HANDLER_ADDR = 32'h00000080;
    localparam logic [1:0]  CAUSE_NONE       = 2'b00;
    localparam logic [1:0]  CAUSE_OVERFLOW   = 2'b01;
    localparam logic [1:0]  CAUSE_ILLEGAL    = 2'b10;

    // -----------------------------------------------------------------
    // IF stage
    // -----------------------------------------------------------------
    logic [31:0] pc_curr, pc_next, pc_plus4_if, instr_if;

    pc u_pc (
        .clk(GClock), .rst(GReset), .pc_next(pc_next), .pc(pc_curr)
    );

    assign pc_plus4_if = pc_curr + 32'd4;

    instr_mem u_imem (
        .addr(pc_curr[9:2]), .instr(instr_if)
    );

    logic        stall, flush_ifid, flush_idex, branch_taken_ex, jump_taken_id, exception_ex, mispredict_ex, mem_stall;
    logic        jr_mispredict_ex, combined_mispredict_ex;
    logic [31:0] pc_plus4_id, instr_id;
    logic        ras_hit_id;
    logic [31:0] ras_target_id;

    // Branch predictor lookup (combinational, using this cycle's fetch PC).
    // A miss (a PC never seen before, or aliased away) reports
    // predict_taken=0, which is exactly the old static predict-not-taken
    // behavior: with a cold table the design degrades to that, and it only
    // gets better from there.
    logic        predict_taken_if;
    logic [31:0] predict_target_if, predicted_next_pc_if;
    logic        predicted_taken_id, predicted_taken_ex;

    // Return-address-stack prediction for jr, checked directly on the raw
    // fetched instruction word (opcode/funct sit at fixed bit positions, so
    // there is no need to wait for control_unit to decode it in ID).
    logic        is_jr_if;
    assign is_jr_if = (instr_if[31:26] == 6'b000000) && (instr_if[5:0] == 6'b001000);

    logic        ras_valid;
    logic [31:0] ras_top;
    logic        ras_hit_if;
    assign ras_hit_if = is_jr_if && ras_valid;

    // Priority: a jr with a usable RAS entry beats the branch predictor (in
    // practice the two are mutually exclusive - see docs/design_notes.md #15
    // for why the BTB can never legitimately hit on a jr's address).
    assign predicted_next_pc_if = ras_hit_if        ? ras_top :
                                   predict_taken_if  ? predict_target_if :
                                   pc_plus4_if;

    if_id_reg u_if_id (
        .clk(GClock), .rst(GReset), .hold(mem_stall), .stall(stall), .flush(flush_ifid),
        .pc_plus4_in(pc_plus4_if), .instr_in(instr_if),
        .predicted_taken_in(predict_taken_if),
        .ras_hit_in(ras_hit_if), .ras_target_in(ras_top),
        .pc_plus4_out(pc_plus4_id), .instr_out(instr_id),
        .predicted_taken_out(predicted_taken_id),
        .ras_hit_out(ras_hit_id), .ras_target_out(ras_target_id)
    );

    // -----------------------------------------------------------------
    // ID stage
    // -----------------------------------------------------------------
    logic [4:0] rs_id, rt_id, rd_id;
    logic [5:0] funct_id;
    assign rs_id    = instr_id[25:21];
    assign rt_id    = instr_id[20:16];
    assign rd_id    = instr_id[15:11];
    assign funct_id = instr_id[5:0];

    logic       reg_dst_id, branch_id, branch_ne_id, mem_read_id, mem_to_reg_id,
                mem_write_id, alu_src_id, imm_zero_ext_id, reg_write_id,
                jump_id, jal_id, illegal_id, is_eret_id;
    logic [2:0] alu_op_id;

    control_unit u_ctrl (
        .opcode(instr_id[31:26]), .funct(funct_id),
        .reg_dst(reg_dst_id), .branch(branch_id), .branch_ne(branch_ne_id), .mem_read(mem_read_id),
        .mem_to_reg(mem_to_reg_id), .alu_op(alu_op_id), .mem_write(mem_write_id),
        .alu_src(alu_src_id), .imm_zero_ext(imm_zero_ext_id), .reg_write(reg_write_id),
        .jump(jump_id), .jal(jal_id),
        .illegal(illegal_id), .is_eret(is_eret_id)
    );

    logic [31:0] read_data1_id, read_data2_id, write_back_data_wb;
    logic        reg_write_wb;
    logic [4:0]  write_reg_wb;

    register_file u_regfile (
        .clk(GClock), .rst(GReset),
        .reg_write(reg_write_wb),
        .read_reg1(rs_id), .read_reg2(rt_id),
        .write_reg(write_reg_wb), .write_data(write_back_data_wb),
        .read_data1(read_data1_id), .read_data2(read_data2_id)
    );

    logic [31:0] sign_ext_imm_id, zero_ext_imm_id, ext_imm_id;
    sign_extend u_sext (.in(instr_id[15:0]), .out(sign_ext_imm_id));
    zero_extend u_zext (.in(instr_id[15:0]), .out(zero_ext_imm_id));
    assign ext_imm_id = imm_zero_ext_id ? zero_ext_imm_id : sign_ext_imm_id; // andi/ori vs. every other instruction

    // Gated with !stall: if hazard_detection_unit's deliberately imprecise
    // register-number check (docs/design_notes.md #7) catches the instruction
    // in ID, that instruction has not really "resolved" this cycle.
    // jump_taken_id must not fire (and so flush the wrong-path IF fetch and
    // redirect PC) until the instruction is no longer stalled.
    assign jump_taken_id = jump_id && !stall;
    logic [31:0] jump_target_id, jump_target_id_imm, eret_target_id;
    assign jump_target_id_imm = {pc_plus4_id[31:28], instr_id[25:0], 2'b00};
    assign eret_target_id     = epc_reg + 32'd4; // resume at the instruction after the one that trapped
    assign jump_target_id      = is_eret_id ? eret_target_id : jump_target_id_imm;

    logic       id_ex_mem_read_w;
    logic [4:0] id_ex_rt_w;
    hazard_detection_unit u_hdu (
        .id_ex_mem_read(id_ex_mem_read_w), .id_ex_rt(id_ex_rt_w),
        .if_id_rs(rs_id), .if_id_rt(rt_id),
        .stall(stall)
    );

    assign flush_ifid = combined_mispredict_ex || jump_taken_id || exception_ex;
    assign flush_idex = combined_mispredict_ex || stall || exception_ex;

    // ID/EX pipeline register
    logic       reg_dst_ex, branch_ex, branch_ne_ex, mem_read_ex, mem_to_reg_ex,
                mem_write_ex, alu_src_ex, reg_write_ex, is_jal_ex, illegal_ex;
    logic [2:0] alu_op_ex;
    logic [31:0] pc_plus4_ex, read_data1_ex, read_data2_ex, sign_ext_imm_ex, ext_imm_ex, instr_ex;
    logic [4:0]  rs_ex, rt_ex, rd_ex;
    logic [5:0]  funct_ex;
    logic        ras_hit_ex;
    logic [31:0] ras_target_ex;

    id_ex_reg u_id_ex (
        .clk(GClock), .rst(GReset), .hold(mem_stall), .flush(flush_idex),
        .reg_dst_in(reg_dst_id), .branch_in(branch_id), .branch_ne_in(branch_ne_id), .mem_read_in(mem_read_id),
        .mem_to_reg_in(mem_to_reg_id), .alu_op_in(alu_op_id), .mem_write_in(mem_write_id),
        .alu_src_in(alu_src_id), .reg_write_in(reg_write_id), .is_jal_in(jal_id), .illegal_in(illegal_id),
        .pc_plus4_in(pc_plus4_id), .read_data1_in(read_data1_id), .read_data2_in(read_data2_id),
        .sign_ext_imm_in(sign_ext_imm_id), .ext_imm_in(ext_imm_id), .rs_in(rs_id), .rt_in(rt_id), .rd_in(rd_id),
        .funct_in(funct_id), .instr_in(instr_id), .predicted_taken_in(predicted_taken_id),
        .ras_hit_in(ras_hit_id), .ras_target_in(ras_target_id),

        .reg_dst_out(reg_dst_ex), .branch_out(branch_ex), .branch_ne_out(branch_ne_ex), .mem_read_out(mem_read_ex),
        .mem_to_reg_out(mem_to_reg_ex), .alu_op_out(alu_op_ex), .mem_write_out(mem_write_ex),
        .alu_src_out(alu_src_ex), .reg_write_out(reg_write_ex), .is_jal_out(is_jal_ex), .illegal_out(illegal_ex),
        .pc_plus4_out(pc_plus4_ex), .read_data1_out(read_data1_ex), .read_data2_out(read_data2_ex),
        .sign_ext_imm_out(sign_ext_imm_ex), .ext_imm_out(ext_imm_ex), .rs_out(rs_ex), .rt_out(rt_ex), .rd_out(rd_ex),
        .funct_out(funct_ex), .instr_out(instr_ex), .predicted_taken_out(predicted_taken_ex),
        .ras_hit_out(ras_hit_ex), .ras_target_out(ras_target_ex)
    );

    assign id_ex_mem_read_w = mem_read_ex;
    assign id_ex_rt_w       = rt_ex;

    // -----------------------------------------------------------------
    // EX stage
    // -----------------------------------------------------------------
    logic        mem_read_mem, mem_write_mem, mem_to_reg_mem, reg_write_mem, is_jal_mem;
    logic [31:0] alu_result_mem, mem_write_data_mem, link_addr_mem, instr_mem_stage;
    logic [4:0]  write_reg_mem;

    logic [1:0] forward_a, forward_b;
    forwarding_unit u_fu (
        .id_ex_rs(rs_ex), .id_ex_rt(rt_ex),
        .ex_mem_reg_write(reg_write_mem), .ex_mem_write_reg(write_reg_mem),
        .mem_wb_reg_write(reg_write_wb), .mem_wb_write_reg(write_reg_wb),
        .forward_a(forward_a), .forward_b(forward_b)
    );

    // jal's "result" is its link address, not whatever the (unused) ALU
    // happened to compute. Forwarding from EX/MEM must account for this,
    // otherwise a dependent instruction right after a jal would be forwarded
    // garbage instead of the real value of $ra.
    logic [31:0] ex_mem_forward_value;
    assign ex_mem_forward_value = is_jal_mem ? link_addr_mem : alu_result_mem;

    logic [31:0] alu_op1_ex;
    assign alu_op1_ex =
        (forward_a == 2'b01) ? ex_mem_forward_value :
        (forward_a == 2'b10) ? write_back_data_wb :
        read_data1_ex;

    logic [31:0] alu_op2_pre_ex;
    assign alu_op2_pre_ex =
        (forward_b == 2'b01) ? ex_mem_forward_value :
        (forward_b == 2'b10) ? write_back_data_wb :
        read_data2_ex;

    logic [31:0] alu_b_ex;
    assign alu_b_ex = alu_src_ex ? ext_imm_ex : alu_op2_pre_ex;

    logic [2:0] alu_ctrl_ex;
    alu_control u_alu_ctrl (
        .alu_op(alu_op_ex), .funct(funct_ex), .alu_ctrl(alu_ctrl_ex)
    );

    logic [31:0] alu_result_ex;
    logic        zero_ex, overflow_ex;
    alu u_alu (
        .a(alu_op1_ex), .b(alu_b_ex), .alu_ctrl(alu_ctrl_ex),
        .result(alu_result_ex), .zero(zero_ex), .overflow(overflow_ex)
    );

    logic [4:0]  write_reg_ex;
    logic [31:0] branch_target_ex, pc_ex;
    assign write_reg_ex     = is_jal_ex ? 5'd31 : (reg_dst_ex ? rd_ex : rt_ex);
    assign pc_ex             = pc_plus4_ex - 32'd4; // the PC of the instruction in EX
    assign branch_target_ex = pc_plus4_ex + (sign_ext_imm_ex << 2);
    // beq (branch_ne=0) is taken when zero=1; bne (branch_ne=1) is taken when
    // zero=0 - an XOR covers both cases in a single expression.
    assign branch_taken_ex  = branch_ex & (branch_ne_ex ^ zero_ex);

    // Branch predictor: verify the guess made at fetch against the real
    // outcome; the table is retrained whether the guess was right or wrong.
    assign mispredict_ex = predicted_taken_ex != branch_taken_ex;

    // jr verification: the real target is the forwarded value of $rs, which
    // is exactly `alu_op1_ex`, the signal every other instruction already uses
    // as its first ALU operand, so no new forwarding logic is needed.
    // A missing RAS prediction (ras_hit_ex=0) always counts as a mispredict,
    // which correctly falls back to "resolve it now, just as an unpredicted
    // jump would".
    logic is_jr_ex;
    assign is_jr_ex = (instr_ex[31:26] == 6'b000000) && (funct_ex == 6'b001000);
    assign jr_mispredict_ex = is_jr_ex && (!ras_hit_ex || (ras_target_ex != alu_op1_ex));

    // branch_taken_ex is only meaningful for a real branch (branch_ex=1) and
    // is_jr_ex only for a real jr. Both can never be true for the same
    // instruction, so combining them is unambiguous.
    assign combined_mispredict_ex = mispredict_ex || jr_mispredict_ex;

    logic [31:0] mispredict_redirect_ex;
    assign mispredict_redirect_ex = is_jr_ex ? alu_op1_ex :
                                     (branch_taken_ex ? branch_target_ex : pc_plus4_ex);

    // Return-address stack: pushed by a jal that really resolves in ID this
    // cycle, popped by a jr that is really fetched in IF this cycle. Both are
    // disabled during a structural stall (otherwise mem_stall would repeat the
    // same push/pop in every frozen cycle), and also whenever this cycle's
    // fetch/decode is about to be discarded by an older in-flight control
    // event (a jal on the wrong path of an earlier mispredict/exception must
    // never commit its push, and a wrong-path IF fetch that merely looks like
    // a jr must never commit its pop).
    logic ras_push_en, ras_pop_en;
    assign ras_push_en = jump_taken_id && jal_id && !mem_stall && !combined_mispredict_ex && !exception_ex;
    assign ras_pop_en  = ras_hit_if && !mem_stall && !flush_ifid;

    return_address_stack u_ras (
        .clk(GClock), .rst(GReset),
        .push_en(ras_push_en), .push_addr(pc_plus4_id),
        .pop_en(ras_pop_en),
        .top_addr(ras_top), .valid(ras_valid)
    );

    branch_predictor u_bp (
        .clk(GClock), .rst(GReset),
        .lookup_addr(pc_curr), .predict_taken(predict_taken_if), .predict_target(predict_target_if),
        // Gated with !mem_stall: while EX is frozen (structural stall), the
        // same branch would otherwise "retrain" in every frozen cycle
        // instead of once per actual resolution.
        .update_en(branch_ex && !mem_stall), .update_addr(pc_ex),
        .update_taken(branch_taken_ex), .update_target(branch_target_ex)
    );

    // Two exception causes, one mechanism. R-type add/sub and addi trap on
    // overflow (matching real MIPS: the internal "add" lw/sw use for address
    // calculation and the subtraction in beq/bne, i.e. alu_op==000/001, must
    // never trap; andi/ori, alu_op==011/100, should not either, and cannot
    // overflow anyway). An illegal instruction detected in ID traps
    // unconditionally once it reaches EX.
    assign exception_ex = illegal_ex | (overflow_ex & ((alu_op_ex == 3'b010) | (alu_op_ex == 3'b101)));

    ex_mem_reg u_ex_mem (
        .clk(GClock), .rst(GReset), .stall(mem_stall), .flush(1'b0),
        .mem_read_in(mem_read_ex), .mem_write_in(mem_write_ex & ~exception_ex),
        .mem_to_reg_in(mem_to_reg_ex), .reg_write_in(reg_write_ex & ~exception_ex),
        .is_jal_in(is_jal_ex),
        .alu_result_in(alu_result_ex), .mem_write_data_in(alu_op2_pre_ex), .link_addr_in(pc_plus4_ex),
        .write_reg_in(write_reg_ex), .instr_in(instr_ex),

        .mem_read_out(mem_read_mem), .mem_write_out(mem_write_mem),
        .mem_to_reg_out(mem_to_reg_mem), .reg_write_out(reg_write_mem), .is_jal_out(is_jal_mem),
        .alu_result_out(alu_result_mem), .mem_write_data_out(mem_write_data_mem), .link_addr_out(link_addr_mem),
        .write_reg_out(write_reg_mem), .instr_out(instr_mem_stage)
    );

    // -----------------------------------------------------------------
    // MEM stage
    // -----------------------------------------------------------------
    logic [31:0] mem_read_data_mem;
    logic        cache_ready, cache_hit_mem;
    data_cache u_dcache (
        .clk(GClock), .rst(GReset),
        .addr(alu_result_mem[7:0]),
        .write_data(mem_write_data_mem),
        .mem_read(mem_read_mem), .mem_write(mem_write_mem),
        .read_data(mem_read_data_mem), .ready(cache_ready), .hit(cache_hit_mem)
    );

    // A load stuck on a cache miss is a structural hazard: freeze everything
    // before MEM (see `hold`/`stall` on if_id_reg/id_ex_reg/ex_mem_reg above)
    // and let nothing new into MEM/WB this cycle. The same request is
    // presented again every cycle until ready.
    assign mem_stall = mem_read_mem && !cache_ready;

    logic        mem_to_reg_wb, is_jal_wb;
    logic [31:0] mem_read_data_wb, alu_result_wb, link_addr_wb, instr_wb;

    mem_wb_reg u_mem_wb (
        .clk(GClock), .rst(GReset), .flush(mem_stall),
        .mem_to_reg_in(mem_to_reg_mem), .reg_write_in(reg_write_mem), .is_jal_in(is_jal_mem),
        .mem_read_data_in(mem_read_data_mem), .alu_result_in(alu_result_mem), .link_addr_in(link_addr_mem),
        .write_reg_in(write_reg_mem), .instr_in(instr_mem_stage),

        .mem_to_reg_out(mem_to_reg_wb), .reg_write_out(reg_write_wb), .is_jal_out(is_jal_wb),
        .mem_read_data_out(mem_read_data_wb), .alu_result_out(alu_result_wb), .link_addr_out(link_addr_wb),
        .write_reg_out(write_reg_wb), .instr_out(instr_wb)
    );

    // -----------------------------------------------------------------
    // WB stage
    // -----------------------------------------------------------------
    // jal always writes back its link address, never the ALU result or memory
    // read data (control_unit sets mem_to_reg to 0 for jal, so the only
    // possible conflict here is with the ALU result, and jal takes priority).
    assign write_back_data_wb = is_jal_wb ? link_addr_wb : (mem_to_reg_wb ? mem_read_data_wb : alu_result_wb);

    // -----------------------------------------------------------------
    // Next-PC selection
    // -----------------------------------------------------------------
    // On a misprediction (branch or jr), the correct next PC is wherever the
    // real outcome points, i.e. mispredict_redirect_ex above. A correct
    // prediction needs no fix-up at all, because IF has already fetched from
    // the right address.
    assign pc_next = mem_stall              ? pc_curr           :
                      exception_ex           ? EXC_HANDLER_ADDR :
                      combined_mispredict_ex ? mispredict_redirect_ex :
                      stall                   ? pc_curr           :
                      jump_taken_id           ? jump_target_id    :
                      predicted_next_pc_if;

    // -----------------------------------------------------------------
    // Exception state (Lab #3 section 5.4 bonus): EPC holds the address of
    // the instruction that trapped and Cause records why. Both stay latched
    // (as in the real coprocessor 0) so the handler, or a testbench, can read
    // them at leisure after the trap; EPC lasts until the next exception,
    // while Cause is also cleared by eret.
    // -----------------------------------------------------------------
    logic [31:0] epc_reg;
    logic [1:0]  cause_reg;

    always_ff @(posedge GClock) begin
        if (GReset) begin
            epc_reg   <= 32'd0;
            cause_reg <= CAUSE_NONE;
        end else if (exception_ex && !mem_stall) begin
            epc_reg   <= pc_ex; // PC of the instruction that raised the exception
            cause_reg <= illegal_ex ? CAUSE_ILLEGAL : CAUSE_OVERFLOW;
        end else if (jump_taken_id && is_eret_id && !mem_stall) begin
            // eret really takes effect this cycle (jump_taken_id already implies
            // !stall), so the exception it was handling is over.
            cause_reg <= CAUSE_NONE;
        end
    end

    // Gated with !mem_stall: while a structural stall keeps EX frozen,
    // exception_ex/mispredict_ex compute the same result every cycle. That is
    // harmless internally (the pc_next/flush priority logic ignores them until
    // the stall clears), but these are externally visible status pulses and
    // should report each event only once, in the cycle it takes effect.
    assign ExceptionOut  = exception_ex && !mem_stall;
    assign EPCOut        = epc_reg;
    assign CauseOut      = cause_reg;
    assign MispredictOut = combined_mispredict_ex && !mem_stall; // branch OR jr mispredict
    assign MemStallOut   = mem_stall;

    // -----------------------------------------------------------------
    // Debug/output muxes (tables 1-3 of the Lab #3 handout)
    // -----------------------------------------------------------------
    always_comb begin
        unique case (ValueSelect)
            3'b000:  MuxOut = pc_curr;
            3'b001:  MuxOut = alu_result_ex;
            3'b010:  MuxOut = read_data1_ex;
            3'b011:  MuxOut = read_data2_ex;
            3'b100:  MuxOut = write_back_data_wb;
            default: MuxOut = {24'b0, reg_dst_id, jump_id, mem_read_id, mem_to_reg_id, alu_op_id, alu_src_id};
        endcase
    end

    always_comb begin
        unique case (InstrSelect)
            3'b000:  InstructionOut = instr_if;         // InstructionOut1 - IF
            3'b001:  InstructionOut = instr_id;         // InstructionOut2 - ID
            3'b010:  InstructionOut = instr_ex;         // InstructionOut3 - EX
            3'b011:  InstructionOut = instr_mem_stage;  // InstructionOut4 - MEM
            3'b100:  InstructionOut = instr_wb;         // InstructionOut5 - WB
            default: InstructionOut = 32'b0;
        endcase
    end

    assign BranchOut    = branch_ex;
    assign ZeroOut       = zero_ex;
    assign MemWriteOut   = mem_write_mem;
    assign RegWriteOut   = reg_write_wb;

endmodule

`default_nettype wire
