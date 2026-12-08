package Ipmi;

import Vector::*;
import ConfigReg::*;
import RegIf::*;
import IpmiRegs::*;

typedef struct {
  Bool bmc;
} IpmiCfg;

interface IpmiIfc#(numeric type aw, numeric type dw);
  interface RegIf#(aw, dw) regs;
  (* always_ready *) method Bool irq;
endinterface

typedef enum { KcsIdle = 2'b00, KcsRead = 2'b01, KcsWrite = 2'b10, KcsErr = 2'b11 } KcsSt deriving (Bits, Eq);

module mkIpmi#(IpmiCfg cfg)(IpmiIfc#(aw, dw))
    provisos (Mul#(TDiv#(dw, 8), 8, dw), Add#(_a, 8, aw),
              Add#(_w0, 1, dw), Add#(_w1, 8, dw), Add#(_w2, 32, dw));

  IpmiRegsIfc#(aw, dw) r <- mkIpmiRegs;

  Reg#(KcsSt)    stR      <- mkConfigReg(KcsIdle);
  Reg#(Bool)     obfR[2]  <- mkCReg(2, False);
  Reg#(Bool)     ibfR     <- mkConfigReg(False);
  Reg#(Bool)     cdR      <- mkConfigReg(False);
  Reg#(Bit#(8))  doutR    <- mkConfigReg(0);
  Reg#(Bit#(8))  netfnR   <- mkConfigReg(0);
  Reg#(Bit#(8))  cmdR     <- mkConfigReg(0);
  Reg#(Bit#(4))  rxLenR   <- mkConfigReg(0);
  Vector#(4, Reg#(Bit#(8))) rspBuf <- replicateM(mkConfigReg(0));
  Reg#(Bit#(3))  rspLenR  <- mkConfigReg(0);
  Reg#(Bit#(3))  rspIdxR  <- mkConfigReg(0);
  Reg#(Bit#(32)) btRspR   <- mkConfigReg(0);

  Reg#(Bool)     cmdPend[2] <- mkCReg(2, False);
  Reg#(Bit#(8))  cmdVal[2]  <- mkCReg(2, 0);
  Reg#(Bool)     datPend[2] <- mkCReg(2, False);
  Reg#(Bit#(8))  datVal[2]  <- mkCReg(2, 0);
  Reg#(Bool)     btPend[2]  <- mkCReg(2, False);

  Bit#(8) stsVal = { pack(stR), 2'b00, pack(cdR), 1'b0, pack(ibfR), pack(obfR[0]) };

  (* no_implicit_conditions, fire_when_enabled *)
  rule drive_regs;
    r.arch_id_in(32'h0600_005D);
    r.cap_in({ 31'b0, pack(cfg.bmc) });
    r.version_in(32'h0001_0000);
    r.status_in(zeroExtend(stsVal));
    r.data_out_in(zeroExtend(doutR));
    r.bt_b2h_in(btRspR);
  endrule

  rule step_kcs;
    if (cmdPend[0]) begin
      cmdPend[0] <= False;
      Bit#(8) c = cmdVal[0];
      cdR <= True;
      if (c == 8'h60) begin
        // KCS ABORT / GET_STATUS recovers unconditionally from ERROR -> READ/IDLE
        stR       <= KcsRead;
        rspBuf[0] <= 8'h00; // no error code
        rspLenR   <= 1;
        rspIdxR   <= 1;
        doutR     <= 8'h00;
        obfR[0]   <= True;
        ibfR      <= False;
      end else if (c == 8'h61) begin
        stR    <= KcsWrite;
        rxLenR <= 0;
        doutR  <= 8'h00;
        obfR[0] <= True;
      end else if (c == 8'h62 && stR == KcsWrite) begin
        stR <= KcsRead;
        Bit#(8) cc = 8'hC1; // Unknown cmd
        Bit#(8) b0 = netfnR | 8'h04;
        Bit#(8) b1 = cmdR;
        Bit#(8) b2 = 8'h00;
        Bit#(3) ln = 3;
        if (cfg.bmc && (netfnR[7:2] == 6'h06)) begin
          if (cmdR == 8'h01) begin cc = 8'h00; b2 = 8'h58; ln = 3; end
          else if (cmdR == 8'h04) begin cc = 8'h00; b2 = 8'h55; ln = 3; end
          else if (cmdR == 8'h22 || cmdR == 8'h24) begin cc = 8'h00; ln = 2; end
        end
        rspBuf[0] <= b0;
        rspBuf[1] <= b1;
        rspBuf[2] <= cc;
        rspBuf[3] <= b2;
        rspLenR   <= ln + 1;
        rspIdxR   <= 1;
        doutR     <= b0;
        obfR[0]   <= True;
      end else begin
        stR <= KcsErr;
        obfR[0] <= True;
        doutR <= 8'hFF;
      end
    end else if (datPend[0]) begin
      datPend[0] <= False;
      Bit#(8) d = datVal[0];
      cdR <= False;
      if (stR == KcsWrite) begin
        if (rxLenR == 0) netfnR <= d;
        else if (rxLenR == 1) cmdR <= d;
        rxLenR <= rxLenR + 1;
        doutR  <= 8'h00;
        obfR[0] <= True;
      end else if (stR == KcsRead && d == 8'h68) begin
        if (rspIdxR < rspLenR) begin
          doutR   <= rspBuf[rspIdxR];
          rspIdxR <= rspIdxR + 1;
          obfR[0] <= True;
        end else begin
          stR     <= KcsIdle;
          doutR   <= 8'h00;
          obfR[0] <= True;
        end
      end else begin
        stR     <= KcsErr;
        doutR   <= 8'hFF;
        obfR[0] <= True;
      end
    end

    if (btPend[0]) begin
      btPend[0] <= False;
      if (r.bt_ctrl[0] == 1'b1) btRspR <= cfg.bmc ? (r.bt_h2b ^ 32'h5852_0000) : r.bt_h2b;
    end
  endrule

  rule catch_sw;
    if (r.data_out_rd) obfR[1] <= False;
    if (r.cmd_wr) begin cmdPend[1] <= True; cmdVal[1] <= r.cmd_wr_val; end
    if (r.data_in_wr) begin datPend[1] <= True; datVal[1] <= r.data_in_wr_val; end
    if (r.bt_ctrl_wr) btPend[1] <= True;
  endrule

  interface regs = r.regs;
  method Bool irq = obfR[0] && (r.irq_en_en == 1'b1);
endmodule

endpackage
