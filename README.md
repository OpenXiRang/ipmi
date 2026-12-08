# ipmi

IPMI KCS / BT Baseboard Management Controller (BMC) IP (`RegIf` APB4 slave).

## Features

- Spec-compliant KCS state machine (`IDLE`, `READ`, `WRITE`, `ERROR` in `STATUS[7:6]`, `OBF`/`IBF`/`C/D`), supporting `WRITE_START` (`0x61`), `WRITE_END` (`0x62`), `READ` next-byte (`0x68`), and `ABORT/GET_STATUS` (`0x60`) error recovery.
- Optional built-in BMC responder (`bmc: true`) handling `Get Device ID` (`0x06/0x01`), `Get Self Test Results` (`0x06/0x04`), and `Reset/Set Watchdog` (`0x06/0x22`,`0x24`).
- Simplified BT (`BT_CTRL`/`BT_HOST2BMC`/`BT_BMC2HOST`) sidechannel registers.
