`default_nettype none

// Load-use hazard: the instruction in ID needs a register that the instruction
// in EX (a load) has not read from memory yet.
//
// There used to be a second, jr-specific stall condition here (jr read `rs`
// directly in ID, where no forwarding path exists). It was removed when the
// return-address stack was added (docs/design_notes.md #15): jr's target is now
// predicted at fetch and verified in EX against the forwarded $rs value, so jr
// no longer has to wait for the producing instruction to reach WB.
module hazard_detection_unit (
    input  logic       id_ex_mem_read,
    input  logic [4:0] id_ex_rt,
    input  logic [4:0] if_id_rs,
    input  logic [4:0] if_id_rt,

    output logic       stall
);
    assign stall = id_ex_mem_read &&
                   (id_ex_rt != 5'd0) &&
                   ((id_ex_rt == if_id_rs) || (id_ex_rt == if_id_rt));
endmodule

`default_nettype wire
