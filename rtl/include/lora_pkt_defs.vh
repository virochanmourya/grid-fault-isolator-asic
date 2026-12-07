// ============================================================================
// lora_pkt_defs.vh  -  LT-grid LoRa node over-the-air packet format, spec v0.3
// (LoRa_Node copy of v0.2; v0.2 constants unchanged, v0.3 adds section 1b)
//
// Include inside a module body:   `include "lora_pkt_defs.vh"
// All offsets are BYTE offsets into the SX127x FIFO image (the PHY header and
// the 16-bit payload CRC are added/checked by the radio and are NOT counted).
// Bit fields are given as [MSB:LSB] within the named byte. Multi-byte integers
// are big-endian (MSB first), matching the order they leave the SPI FIFO.
// Golden model: lora_pkt_model.py (same constants, generates test vectors).
// ============================================================================
// (no include guard: the file is included inside each module body)

// ---------------------------------------------------------------------------
// 1. Radio profiles (SX1276/77/78 register values)
// ---------------------------------------------------------------------------
// P-NORM : SF7  BW125 CR4/5 explicit header, CRC on, preamble 8   (all traffic)
// P-FAULT: SF6  BW125 CR4/5 implicit header, CRC on, preamble 6,
//          fixed PL = PF_PL (BLOCK only, during the decision window)
localparam [7:0] REG_FIFO            = 8'h00;
localparam [7:0] REG_OPMODE          = 8'h01;
localparam [7:0] REG_FRF_MSB         = 8'h06;
localparam [7:0] REG_FRF_MID         = 8'h07;
localparam [7:0] REG_FRF_LSB         = 8'h08;
localparam [7:0] REG_PA_CONFIG       = 8'h09;
localparam [7:0] REG_FIFO_ADDR_PTR   = 8'h0D;
localparam [7:0] REG_FIFO_TX_BASE    = 8'h0E;
localparam [7:0] REG_FIFO_RX_BASE    = 8'h0F;
localparam [7:0] REG_FIFO_RX_CURRENT = 8'h10;
localparam [7:0] REG_IRQ_FLAGS       = 8'h12;
localparam [7:0] REG_RX_NB_BYTES     = 8'h13;
localparam [7:0] REG_PKT_SNR         = 8'h19;
localparam [7:0] REG_PKT_RSSI        = 8'h1A;
localparam [7:0] REG_HOP_CHANNEL     = 8'h1C;   // bit6 CrcOnPayload (explicit RX)
localparam [7:0] REG_MODEM_CFG1      = 8'h1D;
localparam [7:0] REG_MODEM_CFG2      = 8'h1E;
localparam [7:0] REG_PREAMBLE_MSB    = 8'h20;
localparam [7:0] REG_PREAMBLE_LSB    = 8'h21;
localparam [7:0] REG_PAYLOAD_LEN     = 8'h22;
localparam [7:0] REG_MODEM_CFG3      = 8'h26;
localparam [7:0] REG_DETECT_OPT      = 8'h31;   // write (rd & 8'hF8) | value
localparam [7:0] REG_DETECT_THR      = 8'h37;
localparam [7:0] REG_SYNC_WORD       = 8'h39;
localparam [7:0] REG_DIO_MAP1        = 8'h40;
localparam [7:0] REG_VERSION         = 8'h42;   // reads 8'h12 on SX1276/77/78

// RegOpMode values: LoRa(bit7)=1, LowFrequencyModeOn(bit3)=1 for the 433 MHz SX1278
// (set bit3=0 for an SX1276 at 865 MHz)
localparam [7:0] OPM_SLEEP   = 8'h88;
localparam [7:0] OPM_STDBY   = 8'h89;
localparam [7:0] OPM_TX      = 8'h8B;
localparam [7:0] OPM_RXCONT  = 8'h8D;
localparam [7:0] OPM_CAD     = 8'h8F;

localparam [7:0] PN_MODEM_CFG1 = 8'h72;  // BW125 (0111) CR4/5 (001) explicit (0)
localparam [7:0] PN_MODEM_CFG2 = 8'h74;  // SF7 (0111) CRC on
localparam [7:0] PN_MODEM_CFG3 = 8'h04;  // AGC auto, LDRO off
localparam [2:0] PN_DETECT_OPT = 3'h3;   // SF7..12
localparam [7:0] PN_DETECT_THR = 8'h0A;
localparam [15:0] PN_PREAMBLE  = 16'd8;

localparam [7:0] PF_MODEM_CFG1 = 8'h73;  // BW125 CR4/5 implicit (1)
localparam [7:0] PF_MODEM_CFG2 = 8'h64;  // SF6 (0110) CRC on
localparam [7:0] PF_MODEM_CFG3 = 8'h04;
localparam [2:0] PF_DETECT_OPT = 3'h5;   // SF6 only
localparam [7:0] PF_DETECT_THR = 8'h0C;  // SF6 only
localparam [15:0] PF_PREAMBLE  = 16'd6;
localparam [7:0] PF_PL         = 8'd3;   // 6 when MIC24 is enabled (phase 2)
localparam [7:0] PF_PL_MIC     = 8'd6;

localparam [7:0] SYNC_WORD     = 8'h12;  // LoRa private; NOT used for addressing
localparam [7:0] PA_CFG_MIN    = 8'h80;  // PA_BOOST, +2 dBm (bench / dense poles)
localparam [7:0] DIO_MAP_DIO0  = 8'h00;  // DIO0 = RxDone (RX) / TxDone (TX)

localparam IRQ_RX_TIMEOUT = 7, IRQ_RX_DONE = 6, IRQ_CRC_ERR = 5, IRQ_VALID_HDR = 4,
           IRQ_TX_DONE = 3,    IRQ_CAD_DONE = 2, IRQ_CAD_DET = 0;
localparam HOP_CRC_ON_PAYLOAD = 6;

// Channel plans: Frf = f * 2^19 / 32 MHz, 200 kHz raster
// 433 demo   : ch n = 433.175 + 0.2 n MHz, n = 0..7  (fits 433.05-434.79)
// 865 product: ch n = 865.100 + 0.2 n MHz, n = 0..9  (fits 865-867, BW125)
localparam [23:0] FRF433_CH0 = 24'h6C4B33, FRF433_CH1 = 24'h6C5800,
                  FRF433_CH2 = 24'h6C64CD, FRF433_CH3 = 24'h6C719A,
                  FRF433_CH4 = 24'h6C7E66, FRF433_CH5 = 24'h6C8B33,
                  FRF433_CH6 = 24'h6C9800, FRF433_CH7 = 24'h6CA4CD;
localparam [23:0] FRF865_CH0 = 24'hD84666, FRF865_CH1 = 24'hD85333,
                  FRF865_CH2 = 24'hD86000, FRF865_CH3 = 24'hD86CCD,
                  FRF865_CH4 = 24'hD8799A, FRF865_CH5 = 24'hD88666,
                  FRF865_CH6 = 24'hD89333, FRF865_CH7 = 24'hD8A000,
                  FRF865_CH8 = 24'hD8ACCD, FRF865_CH9 = 24'hD8B99A;
localparam [3:0]  CH_COMMISSION = 4'd7;  // fixed commissioning channel index

// ---------------------------------------------------------------------------
// 2. Byte 0 (common to every frame): TYPE[7:3] | FLAGS[2:0]
// ---------------------------------------------------------------------------
localparam B0_TYPE_MSB = 7, B0_TYPE_LSB = 3, TYPE_W = 5;
localparam B0_CLASS_MSB = 7, B0_CLASS_LSB = 6;            // TYPE[4:3]
localparam FLAG_ACKREQ = 2;   // receiver must ACK
localparam FLAG_RETX   = 1;   // retransmission (same SEQ); BLOCK: second copy
localparam FLAG_MIC    = 0;   // 4-byte MIC trailer present (BLOCK: 3-byte MIC24)

// Type classes (TYPE[4:3])
localparam [1:0] CLS_PROT = 2'b00, CLS_RPT = 2'b01, CLS_LCU = 2'b10, CLS_RSV = 2'b11;

// Type codes
localparam [4:0] T_INVALID   = 5'h00;
localparam [4:0] T_BLOCK     = 5'h01;  // P-FAULT only, short frame
localparam [4:0] T_LOCKOUT   = 5'h02;
localparam [4:0] T_TRIP      = 5'h03;
localparam [4:0] T_TIE_REQ   = 5'h04;
localparam [4:0] T_ACK       = 5'h05;
localparam [4:0] T_ISOLATED  = 5'h06;  // v0.2: tripped pole -> upstream, relay confirmed open
localparam [4:0] T_BF_REQ    = 5'h07;  // phase 2: breaker-failure request (format fixed now)
localparam [4:0] T_METER_RPT = 5'h08;
localparam [4:0] T_POLE_RPT  = 5'h09;
localparam [4:0] T_EVENT     = 5'h0A;
localparam [4:0] T_ANNOUNCE  = 5'h0B;
localparam [4:0] T_CFG_DATA  = 5'h0C;
localparam [4:0] T_BEACON    = 5'h10;
localparam [4:0] T_CFG_WRITE = 5'h11;
localparam [4:0] T_CFG_READ  = 5'h12;
localparam [4:0] T_CMD       = 5'h13;
localparam [4:0] T_TEST      = 5'h1F;  // raw/test, accepted only with TEST strap

// ---------------------------------------------------------------------------
// 3. Normal header (P-NORM), 6 bytes
// ---------------------------------------------------------------------------
//  byte 0  TYPE[4:0] | ACKREQ | RETX | MIC
//  byte 1  GROUP[7:0]
//  byte 2  SRC[11:4]
//  byte 3  SRC[3:0] | DST[11:8]
//  byte 4  DST[7:0]
//  byte 5  SEQ[7:0]
localparam HDR_LEN   = 6;
localparam OFF_B0    = 0;
localparam OFF_GROUP = 1;
localparam OFF_SRC_H = 2;   // SRC[11:4]
localparam OFF_SD    = 3;   // SRC[3:0] in [7:4], DST[11:8] in [3:0]
localparam OFF_DST_L = 4;   // DST[7:0]
localparam OFF_SEQ   = 5;
localparam OFF_PL    = 6;   // first payload byte
localparam MIC_LEN   = 4;   // MIC32 trailer (phase 2)
localparam MAX_PL    = 34;  // longest legal frame incl. MIC (CFG_WRITE 30 + 4)

// BLOCK short frame (P-FAULT), 3 bytes (+3 MIC24 in phase 2)
//  byte 0  TYPE=BLOCK | 0 | COPY2 | MIC
//  byte 1  GROUP[7:0]
//  byte 2  SRC_POLE[7:0]       (sub is always 0; DST implied = sender's upstream)
localparam BLK_OFF_GROUP = 1;
localparam BLK_OFF_SRC   = 2;
localparam BLK_OFF_MIC   = 3;

// ---------------------------------------------------------------------------
// 4. Addresses: ADDR[11:0] = POLE[7:0] | SUB[3:0]
// ---------------------------------------------------------------------------
localparam ADDR_W = 12, POLE_W = 8, SUB_W = 4;
localparam [11:0] ADDR_LCU     = 12'h000;  // local controller unit (pole 0, sub 0)
localparam [11:0] ADDR_ALLPOLE = 12'hFF0;  // every pole node (SUB==0) in GROUP
localparam [11:0] ADDR_UNCONF  = 12'hFFD;  // unconfigured node(s); target by SERIAL
localparam [11:0] ADDR_NBR     = 12'hFFE;  // my neighbours: accept if SRC in my nbr set
localparam [11:0] ADDR_BCAST   = 12'hFFF;  // everyone in GROUP
localparam [3:0]  SUB_POLE     = 4'h0;     // SUB 0 = the pole node itself
localparam [3:0]  SUB_ALL      = 4'hF;     // {pole, F} = all meters on that pole
localparam [7:0]  POLE_LCU     = 8'h00;
localparam [7:0]  POLE_RSV     = 8'hFF;    // prefix of special addresses
localparam [7:0]  GROUP_COMM   = 8'h00;    // commissioning group
localparam [7:0]  GROUP_ANY    = 8'hFF;    // never transmitted by nodes; LCU tools only
localparam SERIAL_W = 48;                  // EUI-48 (EEPROM) / Artix DNA[47:0] on demo

// ---------------------------------------------------------------------------
// 5. Frame lengths (total FIFO bytes, MIC excluded)
// ---------------------------------------------------------------------------
localparam LEN_BLOCK     = 3;
localparam LEN_LOCKOUT   = 8;
localparam LEN_TRIP      = 15;
localparam LEN_TIE_REQ   = 9;   // v0.2: + EVIDENCE byte
localparam LEN_ISOLATED  = 8;
localparam LEN_BF_REQ    = 8;
localparam LEN_ACK       = 8;
localparam LEN_METER_RPT = 19;
localparam LEN_POLE_RPT  = 26;
localparam LEN_EVENT     = 12;
localparam LEN_ANNOUNCE  = 15;
localparam LEN_CFG_DATA_MIN  = 9;   // + LEN (0..16)
localparam LEN_BEACON    = 13;
localparam LEN_CFG_WRITE_MIN = 14;  // + LEN (0..16)
localparam LEN_CFG_READ  = 14;
localparam LEN_CMD       = 10;
localparam CFG_MAX_DATA  = 16;

// ---------------------------------------------------------------------------
// 6. Payload offsets (absolute byte offsets in the frame)
// ---------------------------------------------------------------------------
// LOCKOUT (T -> D)
localparam LKO_OFF_EVT   = 6;   // EVT_ID[7:0]  tripping node's fault-event counter
localparam LKO_OFF_CAUSE = 7;   // CAUSE[7:4] | RSV[3:0]=0
// TIE_REQ (D -> tie), 9 bytes in v0.2
localparam TIE_OFF_EVT   = 6;
localparam TIE_OFF_TPOLE = 7;   // pole that tripped
localparam TIE_OFF_EVID  = 8;   // EVIDENCE[7:4] of D's relay | RSV[3:0]
// ISOLATED / BF_REQ (T -> its upstream), 8 bytes
localparam ISO_OFF_EVT   = 6;   // sender's EVT_ID
localparam ISO_OFF_EC    = 7;   // EVIDENCE[7:4] | CAUSE[3:0] of sender's own trip
// ACK, v0.2 layout
localparam ACK_OFF_SEQ   = 6;   // SEQ being acknowledged
localparam ACK_OFF_ST    = 7;   // STATUS[7:4] | ACKED_TYPE[3:0] (low nibble of type, sanity check)
// TRIP (T -> LCU)
localparam TRP_OFF_EVT   = 6;
localparam TRP_OFF_CL    = 7;   // CAUSE[7:4] | LKO_ST[3:0]
localparam TRP_OFF_IPK   = 8;   // I_PK[15:0], A (peak of fault current)
localparam TRP_OFF_TDEC  = 10;  // decision time, 2 ms units
localparam TRP_OFF_LKOP  = 11;  // pole that ACKed LOCKOUT (0 = none)
localparam TRP_OFF_PHB   = 12;  // FLT_PH[7:4] (R,Y,B,N) | BLK_RX[3:0] (dn slot 0..3)
localparam TRP_OFF_VMIN  = 13;  // min V during fault, % of nominal
localparam TRP_OFF_DUR   = 14;  // fault duration seen, 10 ms units
// METER_RPT / POLE_RPT common block (13 bytes)
localparam RPT_OFF_EIMP  = 6;   // E_IMP[31:0], Wh, cumulative import
localparam RPT_OFF_EEXP  = 10;  // E_EXP[23:0], Wh, cumulative export, modulo 2^24
localparam RPT_OFF_VRMS  = 13;  // VRMS[15:0], 0.1 V
localparam RPT_OFF_IRMS  = 15;  // IRMS[15:0], 10 mA
localparam RPT_OFF_PF    = 17;  // PF x100, signed int8 (negative = leading)
localparam RPT_OFF_STAT  = 18;  // STAT[7:0]
// POLE_RPT extension
localparam PRP_OFF_PSTAT = 19;  // PSTAT[7:0]
localparam PRP_OFF_RSUP  = 20;  // raw RegPktRssiValue of last frame from upstream
localparam PRP_OFF_RSDN  = 21;  // raw RSSI, weakest downstream
localparam PRP_OFF_IMAX  = 22;  // I_MAX[15:0], A, max |i| since last report
localparam PRP_OFF_FCNT  = 24;  // faults seen, mod 256
localparam PRP_OFF_TCNT  = 25;  // trips, mod 256
// EVENT
localparam EVT_OFF_CODE  = 6;
localparam EVT_OFF_ARG   = 7;   // ARG[15:0]
localparam EVT_OFF_STAT  = 9;   // STAT snapshot
localparam EVT_OFF_AGE   = 10;  // AGE[15:0], 100 ms units since the event
// ANNOUNCE
localparam ANN_OFF_SER   = 6;   // SERIAL[47:0]
localparam ANN_OFF_VER   = 12;  // RTL/HW version
localparam ANN_OFF_CAPS  = 13;
localparam ANN_OFF_STATE = 14;  // CFG_ST[7:6] | BOOT[5:3] | ROLE[2:1] | RSV
// CFG_DATA (node -> LCU, answers CFG_READ; is its own ACK)
localparam CFD_OFF_ASEQ  = 6;
localparam CFD_OFF_REG   = 7;
localparam CFD_OFF_LEN   = 8;
localparam CFD_OFF_DATA  = 9;
// BEACON
localparam BCN_OFF_EPOCH = 6;   // EPOCH[31:0], s (LCU time)
localparam BCN_OFF_NET   = 10;  // NETSTATE[7:5] | MIC_REQ[4] | RSV[3:0]
localparam BCN_OFF_QUIET = 11;  // quiet time remaining, s
localparam BCN_OFF_KEYEP = 12;  // key epoch (phase 2), 0 now
// CFG_WRITE
localparam CFW_OFF_SER   = 6;   // SERIAL[47:0] (always present, always checked)
localparam CFW_OFF_REG   = 12;
localparam CFW_OFF_CTRL  = 13;  // COMMIT[7] | APPLY[6] | RSV[5] | LEN[4:0]
localparam CFW_OFF_DATA  = 14;
// CFG_READ
localparam CFR_OFF_SER   = 6;
localparam CFR_OFF_REG   = 12;
localparam CFR_OFF_LEN   = 13;
// CMD
localparam CMD_OFF_OP    = 6;
localparam CMD_OFF_ARG   = 7;   // ARG[15:0]
localparam CMD_OFF_SCHK  = 9;   // SERIAL[7:0] of target (00 for broadcast-safe ops)

// ---------------------------------------------------------------------------
// 7. Enumerations
// ---------------------------------------------------------------------------
// ACK status, 4 bits (v0.2)
localparam [3:0] ACK_OK = 4'd0, ACK_OK_DUP = 4'd1, ACK_NAK_PARAM = 4'd2,
                 ACK_NAK_STATE = 4'd3, ACK_NAK_STORE = 4'd4, ACK_NAK_AUTH = 4'd5,
                 ACK_BUSY = 4'd6,
                 ACK_ISO_CONFIRMED  = 4'd7,   // blocked upstream: own current back below pickup
                 ACK_RECLOSING      = 4'd8,   // wrongly tripped upstream: will reclose after T_RECL_DLY
                 ACK_ISO_CONFLICT   = 4'd9,   // fault current still flows here: trip now
                 ACK_NO_RECLOSE     = 4'd10,  // tripped, reclose not permitted (cause, count, LCU lock)
                 ACK_LKO_UNVERIFIED = 4'd11;  // lockout latched, relay evidence = command only
// Relay open-state evidence (ISOLATED, BF_REQ, TIE_REQ)
localparam [3:0] EVID_CMD_ONLY = 4'd0, EVID_AUX = 4'd1, EVID_FORCE_GUIDED = 4'd2,
                 EVID_I0_VLIVE = 4'd3,      // own current < pickup while upstream side live
                 EVID_FAILED = 4'hF;        // BF_REQ: relay failed to open
// Trip / open cause
localparam [3:0] CAUSE_SEL = 4'd0, CAUSE_BACKUP = 4'd1, CAUSE_CMD = 4'd2,
                 CAUSE_TEST = 4'd3, CAUSE_LKO_RX = 4'd4, CAUSE_SOTF = 4'd5,
                 CAUSE_ISO_CONFLICT = 4'd6, CAUSE_REBOOT_SEL = 4'd7,
                 CAUSE_OUT_OPEN = 4'd8;     // opened during a long outage: NOT a fault, never in LOCKOUT
// Lockout result (TRIP.LKO_ST)
localparam [3:0] LKO_NONE = 4'd0, LKO_ACKED = 4'd1, LKO_NAK = 4'd2,
                 LKO_TIMEOUT = 4'd3, LKO_RLY_FAIL = 4'd4;
// CMD opcodes
localparam [7:0] OP_RELAY_OPEN = 8'h01, OP_RELAY_CLOSE = 8'h02, OP_CLR_LOCKOUT = 8'h03,
                 OP_DISC_PULSE = 8'h04, OP_REQ_REPORT  = 8'h05, OP_REBOOT      = 8'h06,
                 OP_TO_COMMISSION = 8'h07, OP_SET_QUIET = 8'h08, OP_LINK_TEST  = 8'h09,
                 OP_TEST_FAULT = 8'h7F;   // only with hardware TEST strap
// EVENT codes
localparam [7:0] EV_TAMPER_COVER = 8'h01, EV_TAMPER_MAG = 8'h02, EV_NEUTRAL = 8'h03,
                 EV_REVERSE = 8'h04, EV_POWER_FAIL = 8'h10, EV_POWER_RESTORE = 8'h11,
                 EV_RELAY_CHANGE = 8'h20, EV_RELAY_FAIL = 8'h21, EV_BACKUP_TRIP = 8'h22,
                 EV_TIE_CLOSED = 8'h23, EV_TIE_REFUSED = 8'h24, EV_LOCKED_OUT = 8'h25,
                 EV_RECLOSED = 8'h26, EV_SOTF_TRIP = 8'h27, EV_OUTAGE_OPEN = 8'h28,
                 EV_RESTORE_CLOSE = 8'h29,
                 EV_LINK_LOST = 8'h30, EV_CFG_CRC = 8'h31, EV_NV_ERR = 8'h32,
                 EV_SKEW_MEAS = 8'h33,   // ARG = {DN pole[15:8], skew[7:0] signed, 50 us units}
                 EV_NV_RECOVERED = 8'h34, EV_ON_BATTERY = 8'h35, EV_BATT_LOW = 8'h36;
// STAT bits (METER_RPT, POLE_RPT, EVENT)
localparam ST_RLY_CLOSED = 7, ST_LOCKOUT = 6, ST_TMP_COVER = 5, ST_TMP_MAG = 4,
           ST_NEUTRAL = 3, ST_REV = 2, ST_V_OOR = 1, ST_BOOT = 0;
// PSTAT (POLE_RPT): PST[7:5] | UP_OK[4] | DN_OK[3] | FPROF[2] | RSV[1:0]
localparam [2:0] PST_ARMED = 3'd0, PST_FAULT_WIN = 3'd1, PST_TRIPPED = 3'd2,
                 PST_LOCKED = 3'd3, PST_BACKUP_ONLY = 3'd4, PST_TEST = 3'd5,
                 PST_OUTAGE = 3'd6, PST_CLP = 3'd7;
localparam PS_UP_OK = 4, PS_DN_OK = 3, PS_FPROF = 2;
// ANNOUNCE.STATE
localparam [1:0] CFGST_NONE = 2'd0, CFGST_UNCONF = 2'd1, CFGST_JOINED = 2'd2;
localparam [2:0] BOOT_POR = 3'd0, BOOT_WDT = 3'd1, BOOT_CMD = 3'd2,
                 BOOT_MOVE = 3'd3, BOOT_CFG_BAD = 3'd4;
// ANNOUNCE.CAPS bits
localparam CAP_RELAY = 7, CAP_RLY_FB = 6 /* contact feedback present */, CAP_VSENSE = 5,
           CAP_ISENSE = 4, CAP_NV = 3, CAP_UPS = 2, CAP_MIC = 1, CAP_TIE = 0;
// ANNOUNCE.VER byte: SER_SRC[7:6] | RTL_VER[5:0]
localparam [1:0] SERSRC_EFUSE = 2'd0, SERSRC_EEPROM = 2'd1, SERSRC_PORT = 2'd2, SERSRC_NONE = 2'd3;
// Roles
localparam [1:0] ROLE_POLE = 2'd0, ROLE_HOUSE = 2'd1, ROLE_TIE = 2'd2, ROLE_SNIFF = 2'd3;
// BEACON NETSTATE
localparam [2:0] NET_NORMAL = 3'd0, NET_QUIET = 3'd1, NET_COMMISSION = 3'd2,
                 NET_DISCOVERY = 3'd3, NET_MAINT = 3'd4;

// ---------------------------------------------------------------------------
// 8. Config register file v0.2: 64 bytes, mirrored to NV (FRAM), CRC8 at 0x3F
// ---------------------------------------------------------------------------
localparam [7:0] CR_MAGIC    = 8'h00;  // 8'hA5 when valid
localparam [7:0] CR_VER      = 8'h01;  // 8'h02 = layout v0.2
localparam [7:0] CR_ROLEMODE = 8'h02;  // ROLE[7:6] NBR_TABLE[5] EOL[4] FPROF[3] BLK2X[2] MIC_EN[1]
localparam [7:0] CR_GROUP_A  = 8'h03;
localparam [7:0] CR_CHAN     = 8'h04;  // CH_A[7:4] CH_B[3:0]
localparam [7:0] CR_GROUP_B  = 8'h05;
localparam [7:0] CR_MY_POLE  = 8'h06;
localparam [7:0] CR_SUBTURN  = 8'h07;  // SUB[7:4] TURN[3:1] TURN_OVR[0]
localparam [7:0] CR_TDMA     = 8'h08;  // NTURN_M1[7:5] SLOT_MS[4:0]
localparam [7:0] CR_UP_POLE  = 8'h09;
localparam [7:0] CR_DN_CNT   = 8'h0A;
localparam [7:0] CR_DN0      = 8'h0B;
localparam [7:0] CR_DN1      = 8'h0C;
localparam [7:0] CR_DN2      = 8'h0D;
localparam [7:0] CR_DN3      = 8'h0E;
localparam [7:0] CR_TIE_POLE = 8'h0F;
localparam [7:0] CR_RPT_INT  = 8'h10;  // minutes
localparam [7:0] CR_TXPWR    = 8'h11;
localparam [7:0] CR_IPICK_H  = 8'h12;  // I_PICKUP[15:0], A
localparam [7:0] CR_IPICK_L  = 8'h13;
localparam [7:0] CR_TBK_H    = 8'h14;  // T_BACKUP[15:0], ms (graded per position by the LCU)
localparam [7:0] CR_TBK_L    = 8'h15;
localparam [7:0] CR_TDEAD    = 8'h16;  // tie dead-line time, 100 ms
// v0.2 additions
localparam [7:0] CR_PROTMODE = 8'h17;  // RECL_EN[7] SOTF_EN[6] DIR_EN[5] OUT_OPEN_EN[4] CLP_EN[3]
                                       // ISO_EN[2] RLY_FB_SRC[1:0] (0 cmd, 1 aux, 2 force-guided, 3 I0+Vlive)
localparam [7:0] CR_RECL_DLY = 8'h18;  // 10 ms units, default 10 (100 ms)
localparam [7:0] CR_SOTF     = 8'h19;  // SOTF window after any close, 10 ms units, default 50 (500 ms)
localparam [7:0] CR_ISO_WAIT = 8'h1A;  // tripped upstream waits this long for ISOLATED, 100 ms, default 50
localparam [7:0] CR_CLP_MULT = 8'h1B;  // pickup multiplier in cold-load window, x0.25, default 8 (2.0x)
localparam [7:0] CR_CLP_TIME = 8'h1C;  // cold-load window after voltage return, s, default 60
localparam [7:0] CR_CLP_ARM  = 8'h1D;  // outage length that arms cold-load, 10 s units, default 6 (60 s)
localparam [7:0] CR_OUT_OPEN = 8'h1E;  // open relay after this long dead, minutes, default 10 (0 = never)
localparam [7:0] CR_VSTAB    = 8'h1F;  // upstream voltage must be stable this long, 100 ms, default 10
localparam [7:0] CR_STAGGER  = 8'h20;  // extra close delay after VSTAB, 100 ms, default 5
localparam [7:0] CR_RST_RND  = 8'h21;  // max random delay of restoration reports, s, default 240
localparam [7:0] CR_IDSRC    = 8'h22;  // SER_SEL[1:0] (0 auto,1 eFuse,2 EEPROM,3 port) NV_TYPE[2] (0 EEPROM,1 FRAM)
localparam [7:0] CR_NVREC_H  = 8'h23;  // NV address of protection-record slot A (slot B = A + 16)
localparam [7:0] CR_NVREC_L  = 8'h24;
localparam [7:0] CR_NVEN_H   = 8'h25;  // NV address of energy-record slot A (slot B = A + 16)
localparam [7:0] CR_NVEN_L   = 8'h26;
localparam [7:0] CR_TRESOLVE = 8'h27;  // blocked pole self-resolves after current < pickup this long, 100 ms, default 10
localparam [7:0] CR_IGROSS_K = 8'h28;  // gross-fault instant multiple of pickup, x0.5; 0 = disabled (pole default)
localparam [7:0] CR_CRC8     = 8'h3F;  // CRC-8/0x07 over 0x00..0x3E
localparam CFG_BYTES = 64;

// ---------------------------------------------------------------------------
// 9. Non-volatile protection record (16 bytes, ping-pong slots A/B)
// ---------------------------------------------------------------------------
localparam [15:0] NV_CFG_A   = 16'h0000, NV_CFG_B = 16'h0040;   // config + shadow
localparam [15:0] NV_PREC_A  = 16'h0100, NV_PREC_B = 16'h0110;  // protection record
localparam [15:0] NV_EN_A    = 16'h0120, NV_EN_B   = 16'h0130;  // energy record
localparam [15:0] NV_CNT     = 16'h0140;                        // counters, boot count
localparam [7:0]  PREC_MAGIC = 8'h5A;
localparam PR_OFF_MAGIC = 0, PR_OFF_WSEQ = 1, PR_OFF_STF = 2, PR_OFF_FLG = 3, PR_OFF_EVT = 4,
           PR_OFF_CL = 5, PR_OFF_LKOP = 6, PR_OFF_LKOE = 7, PR_OFF_ISOP = 8, PR_OFF_ISOE = 9,
           PR_OFF_IPK = 10, PR_OFF_EPOCH = 12, PR_OFF_RSV = 14, PR_OFF_CRC = 15;
// byte 2: PSTATE[7:4] | SAW_FAULT[3] BLK_RX[2] TRIPPED[1] RECLOSED[0]
localparam PRF_SAW = 3, PRF_BLK = 2, PRF_TRIP = 1, PRF_RECL = 0;
// byte 3: LOCKED[7] LKO_PEND[6] ISO_PEND[5] ISO_WAIT[4] TIE_PEND[3] RESTORE_PEND[2] REBOOTED[1] DECIDED[0]
localparam PRG_LOCKED = 7, PRG_LKO_PEND = 6, PRG_ISO_PEND = 5, PRG_ISO_WAIT = 4, PRG_TIE_PEND = 3,
           PRG_RESTORE = 2, PRG_REBOOTED = 1, PRG_DECIDED = 0;
// protection FSM state codes (also PSTATE in the record)
localparam [3:0] S_ARMED = 4'd0, S_FAULT_WIN = 4'd1, S_DECIDE = 4'd2, S_OPENING = 4'd3,
                 S_RECOVER_WIN = 4'd4, S_TRIPPED = 4'd5, S_RECLOSE_WAIT = 4'd6, S_SOTF = 4'd7,
                 S_LOCKED = 4'd8, S_BLOCKED = 4'd9, S_LKO_RX = 4'd10, S_OUTAGE = 4'd11,
                 S_OUT_OPEN = 4'd12, S_RESTORE = 4'd13, S_BACKUP_ONLY = 4'd14, S_BOOT = 4'd15;

// ---------------------------------------------------------------------------
// 10. eFuse map (efuse_array NWORDS=16, WORD_WIDTH=8 -> 128 bits)
// ---------------------------------------------------------------------------
localparam EF_WORDS = 16, EF_W = 8;
localparam EF_W_SERIAL0 = 0;   // words 0..5 = SERIAL[47:0], MSB first
localparam EF_W_HWREV   = 6;   // board/variant code
localparam EF_W_CRC     = 7;   // CRC-8/0x07 over words 0..6; all-zero words 0..7 = unprogrammed
localparam EF_W_LOCK    = 8;   // bit0 = words 0..7 locked (prog FSM refuses further writes)
localparam EF_W_SPARE0  = 9;   // 9..15 spare (56 bits); a 128-bit device key needs a 32-word array

// ---------------------------------------------------------------------------
// 11. Timing (microseconds)
// ---------------------------------------------------------------------------
localparam integer TOA_BLOCK_US     = 11904;  // P-FAULT, PL 3
localparam integer TOA_BLOCK_MIC_US = 14464;  // P-FAULT, PL 6
localparam integer TOA_8B_US        = 36096;  // LOCKOUT / ISOLATED / ACK
localparam integer TOA_TIE_US       = 41216;  // TIE_REQ, 9 bytes
localparam integer T0_US            = 4000;
localparam integer SLOT_US          = 18000;
localparam integer N_TURNS_DEF      = 4;
localparam integer WINDOW_1X_US     = T0_US + 1 * N_TURNS_DEF * SLOT_US;   //  76 ms, v0.2 default
localparam integer WINDOW_2X_US     = T0_US + 2 * N_TURNS_DEF * SLOT_US;   // 148 ms, BLK2X = 1
// post-window channel access: wait IFS of idle air, then CAD, then TX
localparam integer IFS_ACK_US       = 2000;   // no CAD
localparam integer IFS_LOCKOUT_US   = 6000;
localparam integer IFS_ISOLATED_US  = 18000;
localparam integer IFS_TIE_US       = 30000;
localparam integer IFS_TRIP_US      = 42000;
localparam integer IFS_OTHER_US     = 60000;  // + random 0..255 x 1 ms
localparam integer IFS_TURN_US      = 3000;   // x TURN, added to every class except ACK
localparam integer T_CAD_US         = 1300;
localparam integer T_ACK_TO_US      = 50000;
localparam integer T_ACK_TO_CFG_US  = 250000;
localparam integer T_NAV_US         = 45000;
localparam integer N_RETRY_PROT     = 7;      // LOCKOUT, ISOLATED, TIE_REQ, BF_REQ
localparam integer N_RETRY_MISC     = 3;
localparam integer T_QUIET_US       = 10000000;
localparam integer T_RLY_FB_US      = 15000;  // relay command -> evidence sampled (ASSUMED, measure)
localparam integer T_BK_BASE_US     = 200000; // backup = BASE + (N_MAX - position) x STEP
localparam integer T_BK_STEP_US     = 50000;
localparam integer T_SOTF_INST_US   = 20000;  // SOTF: > pickup for one 20 ms block -> trip, no window


// ---------------------------------------------------------------------------
// 1b. v0.3 (LoRa_Node, 20 Nov 2026): FSK protection profile, profile codes
// ---------------------------------------------------------------------------
// P-FSK: 50 kb/s, Fdev 25.024 kHz (h = 1.0), RxBw 83.3 kHz single-side, preamble 5 B,
// sync 3 B, variable length, CRC-16 on, no DC-free coding. Carson BW 2(Fdev+BR/2) = 100 kHz.
// All pole-to-pole traffic uses it on the protection channel = demo channel n + 4.
// Note: v0.2 DIO_MAP_DIO0 (00) is RxDone only; LoRa TxDone needs DIO_MAP_TXDONE (01).
localparam [1:0] PROF_SF7 = 2'd0, PROF_FSK = 2'd1, PROF_SF6 = 2'd2;
localparam [7:0] FSK_OPM_SLEEP = 8'h08, FSK_OPM_STDBY = 8'h09, FSK_OPM_TX = 8'h0B, FSK_OPM_RX = 8'h0D;
localparam [2:0] OPM_MODE_SLEEP = 3'd0, OPM_MODE_STDBY = 3'd1, OPM_MODE_TX = 3'd3, OPM_MODE_RX = 3'd5;
localparam [7:0] REG_PA_RAMP = 8'h0A, REG_OCP = 8'h0B, REG_LNA = 8'h0C;  // common to both modems
localparam [7:0] REG_IRQ_MASK = 8'h11;                                  // LoRa page
localparam [7:0] REG_F_BITRATE_MSB  = 8'h02, REG_F_BITRATE_LSB  = 8'h03, REG_F_FDEV_MSB     = 8'h04,
                 REG_F_FDEV_LSB     = 8'h05, REG_F_RX_CONFIG    = 8'h0D, REG_F_RSSI_VALUE   = 8'h11,
                 REG_F_RX_BW        = 8'h12, REG_F_AFC_BW       = 8'h13, REG_F_PREAMBLE_DET = 8'h1F,
                 REG_F_PREAMBLE_MSB = 8'h25, REG_F_PREAMBLE_LSB = 8'h26, REG_F_SYNC_CONFIG  = 8'h27,
                 REG_F_SYNC_VALUE1  = 8'h28, REG_F_SYNC_VALUE2  = 8'h29, REG_F_SYNC_VALUE3  = 8'h2A,
                 REG_F_PKT_CONFIG1  = 8'h30, REG_F_PKT_CONFIG2  = 8'h31, REG_F_PAYLOAD_LEN  = 8'h32,
                 REG_F_FIFO_THRESH  = 8'h35, REG_F_SEQ_CONFIG1  = 8'h36, REG_F_IRQ_FLAGS1   = 8'h3E,
                 REG_F_IRQ_FLAGS2   = 8'h3F;
localparam [7:0] PK_BITRATE_MSB  = 8'h02, PK_BITRATE_LSB = 8'h80;  // 32 MHz / 640 = 50.000 kb/s
localparam [7:0] PK_FDEV_MSB     = 8'h01, PK_FDEV_LSB    = 8'h9A;  // 410 x 61.035 Hz = 25.024 kHz
localparam [7:0] PK_RX_CONFIG    = 8'h0E;  // AgcAutoOn, RxTrigger = PreambleDetect, AFC off
localparam [7:0] PK_RX_BW        = 8'h0A;  // Mant 24, Exp 2: 83.3 kHz single-side (TS_RE 97 us)
localparam [7:0] PK_PREAMBLE_DET = 8'hAA;  // on, 2 bytes, tolerance 10 (datasheet Table 20)
localparam [15:0] PK_PREAMBLE    = 16'd5;  // bytes (27 Nov: 4 -> 5, lock margin, sim/results/task2_preamble_5B.md)
localparam [7:0] PK_SYNC_CONFIG  = 8'h52;  // AutoRestartRx 01, preamble 0xAA, SyncOn, 3 bytes
localparam [7:0] PK_SYNC1 = 8'h2D, PK_SYNC2 = 8'hD4, PK_SYNC3 = 8'h4C;
localparam [7:0] PK_PKT_CONFIG1  = 8'h90;  // variable length, no DC-free, CRC on, clear FIFO on bad CRC
localparam [7:0] PK_PKT_CONFIG2  = 8'h40;  // packet mode
localparam [7:0] PK_PAYLOAD_MAX  = 8'd63;  // RX length limit (variable mode; 6-bit byte index)
localparam [7:0] PK_FIFO_THRESH  = 8'h8F;  // TxStartCondition = FIFO not empty
localparam [7:0] PK_PA_RAMP      = 8'h09;  // 40 us, no shaping
localparam [7:0] PN_PA_RAMP = 8'h09, PN_OCP = 8'h2B, PN_LNA = 8'h20;
localparam [7:0] DIO_MAP_TXDONE  = 8'h40;  // LoRa DIO0 = TxDone
localparam IRQ2_FIFO_EMPTY = 6, IRQ2_PACKET_SENT = 3, IRQ2_PAYLOAD_READY = 2, IRQ2_CRC_OK = 1;
localparam integer PROT_CH_OFFSET = 4;     // protection channel index = demo channel + 4
// MODEL airtimes (frame on air, excluding radio start-up), from lora_pkt_model.py / review_calc.py:
// FSK frame = preamble 5 + sync 3 + length 1 + payload + CRC 2 bytes at 50 kb/s (160 us per byte)
localparam integer TOA_FSK_BLOCK_US = 2240;   // PL 3  -> 14 bytes
localparam integer TOA_FSK_8B_US    = 3040;   // PL 8  -> 19 bytes
// Per-turn offset of the post-window frames (LOCKOUT and its retries), v0.3 (27 Nov), per message profile:
// >= LOCKOUT (TX command -> rx_done) + ACK delay 1 ms + ACK (TX command -> rx_done) + detection skew 3 ms
// (model assumption) + margin >= 1 ms. RTL-SIM 8-byte frame times (sx127x_ctl_tb): FSK 3.218 ms (5 B
// preamble) -> 11.44 ms -> 12 ms; SF7 36.278 ms -> 77.56 ms -> 78 ms. IFS_TURN_US (v0.2 CSMA) is not used.
localparam integer IFS_TURN_FSK_US  = 12000;
localparam integer IFS_TURN_SF7_US  = 78000;
localparam integer TOA_19B_US       = 51456;  // SF7 explicit, PL 19 (METER_RPT), v0.2 table


