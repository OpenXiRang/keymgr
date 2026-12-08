"""Keymgr behavioral testbench: monotone state advance, derivation, and irreversible disable zeroize."""
import json
import pathlib
import sys

out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
out.mkdir(parents=True, exist_ok=True)
cfg = json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}
label = cfg.get("label", "")
k = cfg.get("knobs") or {}
slots = int(k.get("slots", 4))
dice = bool(k.get("dice", True))

(out / f"Keymgr{label}Tb.bsv").write_text(f'''package Keymgr{label}Tb;

import ConfigReg::*;
import RegIf::*;
import Keymgr::*;

(* synthesize *)
module mkKeymgr{label}Tb(Empty);
  KeymgrIfc#(8, 32, {slots}) dut <- mkKeymgr(KeymgrCfg {{ dice: {str(dice).title()} }});
  Reg#(Bit#(8)) step <- mkConfigReg(0);
  Reg#(Bool) bad <- mkReg(False);
  Reg#(Bool) irqObs <- mkConfigReg(False);

  rule obs_irq;
    irqObs <= dut.irq;
  endrule

  rule run;
    Bool failNow = False;
    case (step)
      0: noAction;
      1: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h00, write: True, wdata: 32'h1, wstrb: 4'hF }});
      end
      2: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h08, write: True, wdata: 32'h1122_3344, wstrb: 4'hF }});
      end
      3: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h04, write: True, wdata: 32'h1, wstrb: 4'hF }}); // Reset->Init
      end
      5: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h04, write: True, wdata: 32'h1, wstrb: 4'hF }}); // Init->Creator
      end
      7: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h10, write: True, wdata: 32'd1, wstrb: 4'hF }});
      end
      8: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h04, write: True, wdata: 32'h2, wstrb: 4'hF }}); // derive slot 1
      end
      10: begin
        let kv <- dut.regs.access(RegReq {{ addr: 8'h14, write: False, wdata: 0, wstrb: 4'hF }});
        let st <- dut.regs.access(RegReq {{ addr: 8'h18, write: False, wdata: 0, wstrb: 4'hF }});
        if (!irqObs || kv.rdata == 0 || st.rdata[2:0] != 3'd2) begin
          $display("FAIL derive kv=%08h st=%08h irq=%b", kv.rdata, st.rdata, irqObs);
          failNow = True;
        end
      end
      11: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h04, write: True, wdata: 32'h3, wstrb: 4'hF }}); // disable
      end
      12: begin
        let kv <- dut.regs.access(RegReq {{ addr: 8'h14, write: False, wdata: 0, wstrb: 4'hF }});
        let st <- dut.regs.access(RegReq {{ addr: 8'h18, write: False, wdata: 0, wstrb: 4'hF }});
        if (kv.rdata != 0 || st.rdata[2:0] != 3'd5 || st.rdata[4] != 1'b1) begin
          $display("FAIL disable kv=%08h st=%08h", kv.rdata, st.rdata);
          failNow = True;
        end
      end
      default: if (step >= 14) begin
        if (bad || failNow) $finish(1);
        else begin $display("PASS KeymgrTb"); $finish(0); end
      end
    endcase
    if (failNow) bad <= True;
    step <= step + 1;
  endrule
endmodule

endpackage
''', encoding="utf-8")
