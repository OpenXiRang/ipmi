"""ipmi behavior testbench: verifies KCS WRITE_START/END, Get Device ID BMC response, ERROR->ABORT recovery, and OBF IRQ."""
import json
import pathlib
import sys

out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".").resolve()
out.mkdir(parents=True, exist_ok=True)
cfg = json.loads(sys.argv[2]) if len(sys.argv) > 2 else {}
label = cfg.get("label", "")
k = cfg.get("knobs") or {}
bmc = bool(k.get("bmc", True))

txt = f'''package Ipmi{label}Tb;

import ConfigReg::*;
import RegIf::*;
import Ipmi::*;

(* synthesize *)
module mkIpmi{label}Tb(Empty);
  IpmiIfc#(8, 32) dut <- mkIpmi(IpmiCfg {{ bmc: {str(bmc).title()} }});
  Reg#(Bit#(12)) cyc <- mkConfigReg(0);
  Reg#(Bool) bad <- mkReg(False);

  rule tick;
    cyc <= cyc + 1;
    if (cyc > 1000) begin $display("TIMEOUT"); $finish(1); end
  endrule

  rule step (cyc >= 2 && cyc[0] == 0);
    Bool failNow = False;
    case (cyc >> 1)
      1: begin
        let x <- dut.regs.access(RegReq {{ addr: 8'hF4, write: False, wdata: 0, wstrb: 4'hF }});
        if (x.rdata != 32'h0600_005D) begin $display("FAIL arch_id=%08h", x.rdata); failNow = True; end
      end
      2: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h1C, write: True, wdata: 32'h1, wstrb: 4'hF }});
      end
      3: begin
        // KCS WRITE_START (0x61)
        let _ <- dut.regs.access(RegReq {{ addr: 8'h04, write: True, wdata: 32'h61, wstrb: 4'hF }});
      end
      5: begin
        let s <- dut.regs.access(RegReq {{ addr: 8'h08, write: False, wdata: 0, wstrb: 4'hF }});
        if (s.rdata[7:6] != 2'b10) begin $display("FAIL KCS WRITE state=%08h", s.rdata); failNow = True; end
      end
      6: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h0C, write: False, wdata: 0, wstrb: 4'hF }}); // clear OBF
      end
      7: begin
        // Write NetFn=App (0x18)
        let _ <- dut.regs.access(RegReq {{ addr: 8'h00, write: True, wdata: 32'h18, wstrb: 4'hF }});
      end
      9: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h0C, write: False, wdata: 0, wstrb: 4'hF }});
      end
      10: begin
        // Write Cmd=Get Device ID (0x01)
        let _ <- dut.regs.access(RegReq {{ addr: 8'h00, write: True, wdata: 32'h01, wstrb: 4'hF }});
      end
      12: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h04, write: True, wdata: 32'h62, wstrb: 4'hF }}); // WRITE_END
      end
      14: begin
        let d0 <- dut.regs.access(RegReq {{ addr: 8'h0C, write: False, wdata: 0, wstrb: 4'hF }});
        if (d0.rdata != 32'h1C) begin $display("FAIL rsp0=%08h", d0.rdata); failNow = True; end
      end
      15: begin
        let _ <- dut.regs.access(RegReq {{ addr: 8'h00, write: True, wdata: 32'h68, wstrb: 4'hF }}); // READ next byte
      end
      17: begin
        let d1 <- dut.regs.access(RegReq {{ addr: 8'h0C, write: False, wdata: 0, wstrb: 4'hF }});
        if (d1.rdata != 32'h01) begin $display("FAIL rsp1=%08h", d1.rdata); failNow = True; end
      end
      18: begin
        // Induce protocol ERROR via out-of-order DATA_IN
        let _ <- dut.regs.access(RegReq {{ addr: 8'h00, write: True, wdata: 32'hAA, wstrb: 4'hF }});
      end
      20: begin
        let se <- dut.regs.access(RegReq {{ addr: 8'h08, write: False, wdata: 0, wstrb: 4'hF }});
        if (se.rdata[7:6] != 2'b11) begin $display("FAIL expected KCS ERR=%08h", se.rdata); failNow = True; end
      end
      21: begin
        // Trigger ABORT (0x60) recovery
        let _ <- dut.regs.access(RegReq {{ addr: 8'h04, write: True, wdata: 32'h60, wstrb: 4'hF }});
      end
      23: begin
        let s <- dut.regs.access(RegReq {{ addr: 8'h08, write: False, wdata: 0, wstrb: 4'hF }});
        if (s.rdata[7:6] != 2'b01 || !dut.irq) begin $display("FAIL ABORT recovery sts=%08h", s.rdata); failNow = True; end
        if (bad || failNow) $finish(1);
        $display("PASS ipmi");
        $finish(0);
      end
    endcase
    if (failNow) bad <= True;
  endrule
endmodule
endpackage
'''
(out / f"Ipmi{label}Tb.bsv").write_text(txt, encoding="utf-8")
