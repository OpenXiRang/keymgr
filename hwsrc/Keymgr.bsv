package Keymgr;

import Vector::*;
import ConfigReg::*;
import RegIf::*;
import KeymgrRegs::*;

typedef struct {
  Bool dice;
} KeymgrCfg;

interface KeymgrIfc#(numeric type aw, numeric type dw, numeric type slots);
  interface RegIf#(aw, dw) regs;
  (* always_ready *) method Bool irq;
endinterface

function Bit#(32) rotMix(Bit#(32) a, Bit#(32) b, Bit#(3) st);
  Bit#(32) x = a ^ b ^ { 29'h15A2_4B0, st };
  Bit#(32) r = { x[18:0], x[31:19] };
  return (r ^ (x >> 7)) + 32'h9E37_79B9;
endfunction

module mkKeymgr#(KeymgrCfg cfg)(KeymgrIfc#(aw, dw, slots))
    provisos (Mul#(TDiv#(dw, 8), 8, dw), Add#(_a, 8, aw), Add#(_w0, 32, dw));

  KeymgrRegsIfc#(aw, dw) r <- mkKeymgrRegs;

  Integer nSlots = valueOf(slots);
  Vector#(slots, Reg#(Bit#(32))) keySlots <- replicateM(mkConfigReg(0));
  Reg#(Bit#(3))  stateR    <- mkConfigReg(0);
  Reg#(Bit#(32)) rootKeyR  <- mkConfigReg(32'h524F_5431);
  Reg#(Bool)     disabledR <- mkConfigReg(False);
  Reg#(Bool)     wipedR    <- mkConfigReg(False);
  Reg#(Bool)     doneR     <- mkConfigReg(False);

  Reg#(Bool)     cmdP[2]   <- mkCReg(2, False);
  Reg#(Bit#(8))  cmdV[2]   <- mkCReg(2, 0);

  Bit#(32) curSlot = 0;
  if (!disabledR) begin
    for (Integer i = 0; i < nSlots; i = i + 1)
      if (r.slot_sel == fromInteger(i)) curSlot = keySlots[i];
  end
  Bit#(3) effState = disabledR ? 3'd5 : stateR;

  (* no_implicit_conditions, fire_when_enabled *)
  rule drive_regs;
    Bit#(16) ns16 = fromInteger(nSlots);
    r.arch_id_in(32'h0600_0065);
    r.cap_in({ 15'b0, pack(cfg.dice), ns16 });
    r.version_in(32'h0001_0000);
    r.sideload_val_in(curSlot);
    r.sts_in({ 27'b0, pack(wipedR), pack(doneR), effState });
  endrule

  rule step_km;
    if (cmdP[0]) begin
      cmdP[0] <= False;
      Bit#(8) c = cmdV[0];
      if (!disabledR) begin
        if (c == 8'h1) begin
          if (stateR < 3'd4) begin
            Bit#(32) diceIn = cfg.dice ? (r.salt ^ r.sw_bind) : 32'h0;
            rootKeyR <= rotMix(rootKeyR, diceIn, stateR + 1);
            stateR   <= stateR + 1;
          end
          doneR <= True;
        end else if (c == 8'h2 && stateR != 0 && stateR < 3'd5) begin
          Bit#(32) diceIn = cfg.dice ? (r.salt ^ r.sw_bind) : r.salt;
          Bit#(32) drv = rotMix(rootKeyR, diceIn ^ r.slot_sel, stateR);
          for (Integer i = 0; i < nSlots; i = i + 1)
            if (r.slot_sel == fromInteger(i)) keySlots[i] <= drv;
          doneR <= True;
        end
      end
    end
  endrule

  interface RegIf regs;
    method ActionValue#(RegRsp#(dw)) access(RegReq#(aw, dw) req);
      Bit#(8) a = truncate(req.addr);
      if (req.write) begin
        Bit#(32) v = truncate(req.wdata);
        if (a == 8'h04) begin
          if (v[7:0] == 8'h3 || v[7:0] == 8'h4) begin
            disabledR <= True;
            wipedR    <= True;
            doneR     <= True;
          end else if (v[7:0] != 0) begin
            cmdP[1] <= True;
            cmdV[1] <= v[7:0];
          end
        end
      end
      let rsp <- r.regs.access(req);
      return rsp;
    endmethod
  endinterface

  method Bool irq = doneR && (r.ctrl[0] == 1'b1);
endmodule

endpackage
