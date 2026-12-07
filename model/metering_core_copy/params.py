"""Constants of the metering core.

Same names and values as rtl/mc_pkg.sv and docs/SPEC.md sections 3 and 5.3.
tb/mc_pkg_tb.sv checks that the two files agree (vectors from gen_vectors.py pkg).
Python 3.9, standard library only.
"""
from dataclasses import dataclass

# ---------------------------------------------------------------------------
# Elaboration-parameter defaults (SPEC 3.1)
# ---------------------------------------------------------------------------
CLK_HZ_DEFAULT = 100_000_000
FS_HZ_DEFAULT = 6400
CYC_LOG2_DEFAULT = 7
WIN_LOG2_DEFAULT = 10
SAMPLE_W_DEFAULT = 16
DC_SHIFT_DEFAULT = 12            # DEFAULT
UART_IN_BAUD_DEFAULT = 1_000_000
UART_ESP_BAUD_DEFAULT = 115_200  # DEFAULT
GAP_BITS_DEFAULT = 20            # DEFAULT
DROP_RESYNC_MAX_DEFAULT = 32     # DEFAULT, SEQ jump above = resync (D30)

# Clock budget (SPEC 3.1, D33): CLK_HZ/FS_HZ >= worst frame (4.9) + margin
FRAME_CYC_MAX = 630
FRAME_CYC_MARGIN = 70            # DEFAULT

# ---------------------------------------------------------------------------
# Fixed number formats (SPEC 3.1, 4, 6.1)
# ---------------------------------------------------------------------------
RAW_W = 16                 # UQ16.0 raw, left-justified
Y_W = RAW_W + 1            # S17.0 after DC removal
DC_FRAC = 16
DC_W = RAW_W + DC_FRAC     # UQ16.16 DC estimate
GAIN_W = 24                # UQ8.16
GAIN_FRAC = 16
CAL_W = 20                 # S20.0 mV / mA
SQ_W = 2 * (CAL_W - 1)     # UQ38 c^2
PROD_W = SQ_W + 1          # S39 c_v * c_ia
RAD_W = 40                 # isqrt radicand
RMS_W = RAD_W // 2         # UQ20 root
P_W = PROD_W               # S39 uW
S_W = SQ_W                 # UQ38 uVA
E_W = 64                   # S64 = Q40.24 mWh
E_FRAC = 24
T_S_Q4_W = 16              # UQ12.4 us
K_E_W = 24
T_IOC_W = 20               # UQ16.4 us
FCNT_W = 8
HC_W = 16
RC_W = 4
FRAME_VER = 1

CLIP_MARGIN = 256
RC_CLR_BLKS = 3000         # DEFAULT
BTN_DEB_MS = 16


def blk_sq_w(cyc_log2):
    return SQ_W + cyc_log2


def blk_p_w(cyc_log2):
    return PROD_W + cyc_log2


def win_sq_w(win_log2):
    return SQ_W + win_log2


def win_p_w(win_log2):
    return PROD_W + win_log2


def t_s_q4(fs_hz):
    """Sample period in us, UQ12.4: round(16e6 / fs_hz)."""
    return (16_000_000 + fs_hz // 2) // fs_hz


def k_e(fs_hz):
    """mWh per uW-sample, scaled by 2^56: round(2^56 / (3.6e6 * fs_hz))."""
    den = 3_600_000 * fs_hz
    return ((1 << 56) + den // 2) // den


def link_to_min_us(fs_hz):
    """LINK_TO_US lower bound (SPEC 5.3, D31): two frame periods, ceil(2e6 / fs_hz) us."""
    return (2_000_000 + fs_hz - 1) // fs_hz


T_S_Q4_DEFAULT = t_s_q4(FS_HZ_DEFAULT)
K_E_DEFAULT = k_e(FS_HZ_DEFAULT)
LINK_TO_MIN_US_DEFAULT = link_to_min_us(FS_HZ_DEFAULT)
LINK_TO_MAX_US = 10_000

# ---------------------------------------------------------------------------
# Channels
# ---------------------------------------------------------------------------
CH_V, CH_IA, CH_IB = 0, 1, 2
N_CH = 3
CH_NAMES = ("V", "IA", "IB")

# ---------------------------------------------------------------------------
# Fault codes and trip FSM states (SPEC 4.8)
# ---------------------------------------------------------------------------
FC_NONE, FC_IOC, FC_SOC, FC_MM, FC_UV, FC_OV, FC_LINK, FC_TEST = range(8)
FC_NAMES = ("NONE", "IOC", "SOC", "MM", "UV", "OV", "LINK", "TEST")
FB_IOC, FB_SOC, FB_MM, FB_UV, FB_OV, FB_LINK, FB_TEST = range(7)
N_FAULT = 7
N_FAULT_EN = 6
HARD_CODES = (FC_IOC, FC_SOC, FC_MM, FC_TEST)    # never auto-reclose (REQ-22)
AR_CODES = (FC_UV, FC_OV, FC_LINK)               # may auto-reclose (REQ-23)

ST_INIT, ST_WAIT_V, ST_CLOSED, ST_TRIP_AR, ST_LOCKOUT = range(5)
ST_NAMES = ("INIT", "WAIT_V", "CLOSED", "TRIP_AR", "LOCKOUT")

# ---------------------------------------------------------------------------
# Register map (SPEC 5.3)
# ---------------------------------------------------------------------------
ADDR_W = 8
DATA_W = 32

A_ID, A_CTRL, A_CMD, A_FAULT_EN, A_TEL_INT_MS, A_DEMO_K = 0x00, 0x01, 0x02, 0x03, 0x04, 0x05
A_GAIN_V, A_GAIN_IA, A_GAIN_IB = 0x08, 0x09, 0x0A
A_OFS_V, A_OFS_IA, A_OFS_IB = 0x0B, 0x0C, 0x0D
A_V_NOM, A_UV_FRAC, A_OV_FRAC, A_UV_DLY, A_OV_DLY = 0x10, 0x11, 0x12, 0x13, 0x14
A_START_DLY, A_RECLOSE_DLY, A_RECLOSE_MAX = 0x15, 0x16, 0x17
A_I_NOM, A_IOC_K, A_IOC_DLY_US, A_SOC_K, A_SOC_DLY = 0x18, 0x19, 0x1A, 0x1B, 0x1C
A_MM_FRAC, A_MM_FLOOR, A_MM_DLY, A_LINK_TO_US = 0x1D, 0x1E, 0x1F, 0x20
A_V_RMS, A_IA_RMS, A_IB_RMS = 0x40, 0x41, 0x42
A_P_LO, A_P_HI, A_S_LO, A_S_HI, A_E_LO, A_E_HI = 0x43, 0x44, 0x45, 0x46, 0x47, 0x48
A_STATUS, A_FRAMES_OK, A_DROPPED, A_CRC_ERR, A_FRAMING_ERR, A_CMD_ERR, A_OVERRUN = (
    0x49, 0x4A, 0x4B, 0x4C, 0x4D, 0x4E, 0x4F)
A_RESYNC = 0x50

W_ID = 32
W_CTRL = 5
W_CMD = 5
W_FAULT_EN = N_FAULT_EN
W_TEL_INT_MS = 16
W_DEMO_K = 16
W_GAIN = GAIN_W
W_OFS = RAW_W
W_V_NOM = 20
W_FRAC = 16
W_DLY = 8
W_START_DLY = 16
W_RECLOSE_DLY = 16
W_RECLOSE_MAX = RC_W
W_I_NOM = 20
W_K = 16
W_IOC_DLY_US = 16
W_MM_FLOOR = 20
W_LINK_TO_US = 16
W_RMS = RMS_W
W_P_HI = 8
W_S_HI = 8
W_E_HI = 16
W_CNT32 = 32
W_CNT16 = 16

RST_ID = 0x4D43_0100
RST_CTRL = 0x1F
RST_CMD = 0x00
RST_FAULT_EN = 0x3F
RST_TEL_INT_MS = 1000      # DEFAULT
RST_DEMO_K = 1
RST_GAIN_V = 62_700        # 180k/10k divider (19:1): 3300/65536 mV x 19, SPEC 4.2
RST_GAIN_IA = 105_600      # SCT-013-030 x3 turns (0.1 V/A) + 22k/10k divider = 31.25 mV/A: 3300/65536/0.03125 mA x 65536
RST_GAIN_IB = 105_600      # same as IA
RST_OFS_V = 32_768
RST_OFS_IA = 32_768
RST_OFS_IB = 32_768
RST_V_NOM = 14_000         # ASSUMED
RST_UV_FRAC = 24_576       # 0.75 ASSUMED
RST_OV_FRAC = 42_598       # 1.30 ASSUMED
RST_UV_DLY = 5
RST_OV_DLY = 5
RST_START_DLY = 50         # DEFAULT
RST_RECLOSE_DLY = 250      # DEFAULT
RST_RECLOSE_MAX = 3        # DEFAULT
RST_I_NOM = 1750
RST_IOC_K = 10_240         # 2.5
RST_IOC_DLY_US = 300
RST_SOC_K = 6144           # 1.5
RST_SOC_DLY = 1
RST_MM_FRAC = 6554         # 0.20
RST_MM_FLOOR = 200         # ASSUMED
RST_MM_DLY = 3
RST_LINK_TO_US = 2000      # DEFAULT

CTRL_AUTO_START, CTRL_AUTO_RECLOSE, CTRL_DC_TRACK_LSB = 0, 1, 2
CMD_REARM, CMD_ENERGY_RST, CMD_CNT_RST, CMD_FORCE_TRIP, CMD_TEL_NOW = range(5)
STB_RELAY, STB_DEMO, STB_LINK_OK, STB_CLIP_LSB, STB_E_SAT, STB_EVENT = 0, 1, 2, 3, 6, 7
B30_OVR = 3                # telemetry byte 30: [2:0] first fault, [3] OVR, [7:4] rc

# Register table: address -> (name, width, reset, access). Unused bits read 0.
# Run-time (RW/WO) registers hold the reset value in RST_<name>.
REGS = {
    A_ID: ("ID", W_ID, RST_ID, "RO"),
    A_CTRL: ("CTRL", W_CTRL, RST_CTRL, "RW"),
    A_CMD: ("CMD", W_CMD, RST_CMD, "WO"),
    A_FAULT_EN: ("FAULT_EN", W_FAULT_EN, RST_FAULT_EN, "RW"),
    A_TEL_INT_MS: ("TEL_INT_MS", W_TEL_INT_MS, RST_TEL_INT_MS, "RW"),
    A_DEMO_K: ("DEMO_K", W_DEMO_K, RST_DEMO_K, "RW"),
    A_GAIN_V: ("GAIN_V", W_GAIN, RST_GAIN_V, "RW"),
    A_GAIN_IA: ("GAIN_IA", W_GAIN, RST_GAIN_IA, "RW"),
    A_GAIN_IB: ("GAIN_IB", W_GAIN, RST_GAIN_IB, "RW"),
    A_OFS_V: ("OFS_V", W_OFS, RST_OFS_V, "RW"),
    A_OFS_IA: ("OFS_IA", W_OFS, RST_OFS_IA, "RW"),
    A_OFS_IB: ("OFS_IB", W_OFS, RST_OFS_IB, "RW"),
    A_V_NOM: ("V_NOM", W_V_NOM, RST_V_NOM, "RW"),
    A_UV_FRAC: ("UV_FRAC", W_FRAC, RST_UV_FRAC, "RW"),
    A_OV_FRAC: ("OV_FRAC", W_FRAC, RST_OV_FRAC, "RW"),
    A_UV_DLY: ("UV_DLY", W_DLY, RST_UV_DLY, "RW"),
    A_OV_DLY: ("OV_DLY", W_DLY, RST_OV_DLY, "RW"),
    A_START_DLY: ("START_DLY", W_START_DLY, RST_START_DLY, "RW"),
    A_RECLOSE_DLY: ("RECLOSE_DLY", W_RECLOSE_DLY, RST_RECLOSE_DLY, "RW"),
    A_RECLOSE_MAX: ("RECLOSE_MAX", W_RECLOSE_MAX, RST_RECLOSE_MAX, "RW"),
    A_I_NOM: ("I_NOM", W_I_NOM, RST_I_NOM, "RW"),
    A_IOC_K: ("IOC_K", W_K, RST_IOC_K, "RW"),
    A_IOC_DLY_US: ("IOC_DLY_US", W_IOC_DLY_US, RST_IOC_DLY_US, "RW"),
    A_SOC_K: ("SOC_K", W_K, RST_SOC_K, "RW"),
    A_SOC_DLY: ("SOC_DLY", W_DLY, RST_SOC_DLY, "RW"),
    A_MM_FRAC: ("MM_FRAC", W_FRAC, RST_MM_FRAC, "RW"),
    A_MM_FLOOR: ("MM_FLOOR", W_MM_FLOOR, RST_MM_FLOOR, "RW"),
    A_MM_DLY: ("MM_DLY", W_DLY, RST_MM_DLY, "RW"),
    A_LINK_TO_US: ("LINK_TO_US", W_LINK_TO_US, RST_LINK_TO_US, "RW"),
    A_V_RMS: ("V_RMS", W_RMS, 0, "RO"),
    A_IA_RMS: ("IA_RMS", W_RMS, 0, "RO"),
    A_IB_RMS: ("IB_RMS", W_RMS, 0, "RO"),
    A_P_LO: ("P_LO", 32, 0, "RO"),
    A_P_HI: ("P_HI", W_P_HI, 0, "RO"),
    A_S_LO: ("S_LO", 32, 0, "RO"),
    A_S_HI: ("S_HI", W_S_HI, 0, "RO"),
    A_E_LO: ("E_LO", 32, 0, "RO"),
    A_E_HI: ("E_HI", W_E_HI, 0, "RO"),
    A_STATUS: ("STATUS", 32, 0, "RO"),
    A_FRAMES_OK: ("FRAMES_OK", W_CNT32, 0, "RO"),
    A_DROPPED: ("DROPPED", W_CNT16, 0, "RO"),
    A_CRC_ERR: ("CRC_ERR", W_CNT16, 0, "RO"),
    A_FRAMING_ERR: ("FRAMING_ERR", W_CNT16, 0, "RO"),
    A_CMD_ERR: ("CMD_ERR", W_CNT16, 0, "RO"),
    A_OVERRUN: ("OVERRUN", W_CNT16, 0, "RO"),     # samples dropped by dsp_seq (REQ-30)
    A_RESYNC: ("RESYNC", W_CNT16, 0, "RO"),       # SEQ jumps > DROP_RESYNC_MAX (D30)
}
REG_ADDR = {v[0]: a for a, v in REGS.items()}

# ---------------------------------------------------------------------------
# Pole role (SPEC 4.10, 5.2, 5.3; v0.6). Kept out of REGS and PKG_CHECK_NAMES:
# T17 and mc_pkg_tb enumerate those, and the model has no pole role yet
# (pole tests: tb/pole_prot_tb.sv, tb/pole_top_tb.sv). Values = rtl/mc_pkg.sv.
# ---------------------------------------------------------------------------
A_ROLE, A_NODE_ID, A_PCTRL = 0x60, 0x61, 0x62
A_T_WAIT_MS, A_T_BACKUP_MS, A_BLK_HOLD_MS, A_BLK_REFRESH_MS = 0x63, 0x64, 0x65, 0x66
A_IOC_ABS_K, A_PCW_MS, A_OC_DROP_MS = 0x67, 0x68, 0x69
A_PSTATUS, A_BLK_CNT, A_BLK_ERR = 0x6C, 0x6D, 0x6E
W_ROLE, W_NODE_ID, W_PCTRL, W_MS = 1, 8, 2, 16
RST_ROLE = 0                # CONSUMER
RST_NODE_ID = 0
RST_PCTRL = 0x1             # BLK_EN 1 ASSUMED, OC_RECLOSE_EN 0
RST_T_WAIT_MS = 100         # ASSUMED
RST_T_BACKUP_MS = 1000      # ASSUMED
RST_BLK_HOLD_MS = 500       # ASSUMED
RST_BLK_REFRESH_MS = 50     # ASSUMED
RST_IOC_ABS_K = 8192        # 2.0 ASSUMED
RST_PCW_MS = 500            # ASSUMED
RST_OC_DROP_MS = 20         # ASSUMED, one mains cycle
PCTRL_BLK_EN, PCTRL_OC_RECLOSE_EN = 0, 1
OP_BLOCK, PKT_BLK, PKT_REC, SPKT_LEN = 0x42, 0x13, 0x14, 6
TP_NONE, TP_INSTANT, TP_WAIT, TP_BACKUP, TP_ABS = range(5)
BF_IOC, BF_SOC, BF_ABS, BF_REFRESH = 0, 1, 2, 3
PROT_REGS = {
    A_ROLE: ("ROLE", W_ROLE, RST_ROLE, "RW"),
    A_NODE_ID: ("NODE_ID", W_NODE_ID, RST_NODE_ID, "RW"),
    A_PCTRL: ("PCTRL", W_PCTRL, RST_PCTRL, "RW"),
    A_T_WAIT_MS: ("T_WAIT_MS", W_MS, RST_T_WAIT_MS, "RW"),
    A_T_BACKUP_MS: ("T_BACKUP_MS", W_MS, RST_T_BACKUP_MS, "RW"),
    A_BLK_HOLD_MS: ("BLK_HOLD_MS", W_MS, RST_BLK_HOLD_MS, "RW"),
    A_BLK_REFRESH_MS: ("BLK_REFRESH_MS", W_MS, RST_BLK_REFRESH_MS, "RW"),
    A_IOC_ABS_K: ("IOC_ABS_K", W_K, RST_IOC_ABS_K, "RW"),
    A_PCW_MS: ("PCW_MS", W_MS, RST_PCW_MS, "RW"),
    A_OC_DROP_MS: ("OC_DROP_MS", W_MS, RST_OC_DROP_MS, "RW"),
    A_PSTATUS: ("PSTATUS", 32, 0, "RO"),
    A_BLK_CNT: ("BLK_CNT", 32, 0, "RO"),
    A_BLK_ERR: ("BLK_ERR", W_CNT16, 0, "RO"),
}

# ---------------------------------------------------------------------------
# Derived thresholds (SPEC 4.7)
# ---------------------------------------------------------------------------
Q12 = 12
Q15 = 15
HYS_SHIFT = 5
SQRT2_W = 16
SQRT2_Q15 = 46_341         # round(sqrt(2) * 2^15)

IOC_THR_W = W_I_NOM + W_K - Q12 + SQRT2_W - Q15
SOC_THR_W = W_I_NOM + W_K - Q12
VTHR_W = W_V_NOM + W_FRAC - Q15
HYS_W = W_V_NOM - HYS_SHIFT
MM_THR_W = RMS_W + W_FRAC - Q15

IOC_THR_RST = (((RST_I_NOM * RST_IOC_K) >> Q12) * SQRT2_Q15) >> Q15
SOC_THR_RST = (RST_I_NOM * RST_SOC_K) >> Q12
UV_THR_RST = (RST_V_NOM * RST_UV_FRAC) >> Q15
OV_THR_RST = (RST_V_NOM * RST_OV_FRAC) >> Q15
HYS_RST = RST_V_NOM >> HYS_SHIFT

# ---------------------------------------------------------------------------
# ESP32 link (SPEC 5.2)
# ---------------------------------------------------------------------------
CMD_SYNC = 0xC3
OP_WRITE = 0x57
OP_READ = 0x52
PKT_SYNC = 0x5A
PKT_TEL = 0x11
PKT_REPLY = 0x12
CMD_LEN = 8
REPLY_LEN = 9
TEL_LEN = 44
CMD_GAP_MS = 10
RS_OK, RS_BAD_ADDR, RS_READ_ONLY = 0, 1, 2

CRC8_POLY = 0x07
CRC8_INIT = 0x00

# Teensy frame (SPEC 5.1). Only frame_parser.sv knows these in RTL.
FRAME_SYNC = 0xA5
FRAME_LEN = 9

# ---------------------------------------------------------------------------
# Elaboration parameter set (one RTL build)
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class Elab:
    clk_hz: int = CLK_HZ_DEFAULT
    fs_hz: int = FS_HZ_DEFAULT
    cyc_log2: int = CYC_LOG2_DEFAULT
    win_log2: int = WIN_LOG2_DEFAULT
    sample_w: int = SAMPLE_W_DEFAULT
    dc_shift: int = DC_SHIFT_DEFAULT
    uart_in_baud: int = UART_IN_BAUD_DEFAULT
    uart_esp_baud: int = UART_ESP_BAUD_DEFAULT
    gap_bits: int = GAP_BITS_DEFAULT
    drop_resync_max: int = DROP_RESYNC_MAX_DEFAULT

    def __post_init__(self):
        # Allowed ranges, SPEC 3.1
        assert 10_000_000 <= self.clk_hz <= 200_000_000 and self.clk_hz % 1_000_000 == 0
        assert 1600 <= self.fs_hz <= 25600
        assert 5 <= self.cyc_log2 <= 9
        assert self.cyc_log2 <= self.win_log2 <= 14
        assert 8 <= self.sample_w <= 16
        assert 8 <= self.dc_shift <= 14
        assert self.clk_hz // self.uart_in_baud >= 8
        assert self.clk_hz // self.uart_esp_baud >= 8
        assert self.gap_bits == 0 or 10 <= self.gap_bits <= 60
        assert 1 <= self.drop_resync_max <= 255
        assert self.clk_hz // self.fs_hz >= FRAME_CYC_MAX + FRAME_CYC_MARGIN   # D33

    @property
    def link_to_min_us(self):
        return link_to_min_us(self.fs_hz)

    @property
    def t_s_q4(self):
        return t_s_q4(self.fs_hz)

    @property
    def k_e(self):
        return k_e(self.fs_hz)

    @property
    def n_blk(self):
        return 1 << self.cyc_log2

    @property
    def n_win(self):
        return 1 << self.win_log2

    @property
    def sample_ns(self):
        """Nominal frame period in ns (exact for the allowed rates: 1e9 / fs_hz)."""
        assert 1_000_000_000 % self.fs_hz == 0, "non-integer frame period in ns"
        return 1_000_000_000 // self.fs_hz

    @property
    def in_bit_ns(self):
        assert 1_000_000_000 % self.uart_in_baud == 0
        return 1_000_000_000 // self.uart_in_baud

    @property
    def esp_byte_ns(self):
        """ESP32 byte time with the integer divider round(CLK_HZ / BAUD)."""
        div = (self.clk_hz + self.uart_esp_baud // 2) // self.uart_esp_baud
        return 10 * div * 1_000_000_000 // self.clk_hz


# Names checked against mc_pkg.sv by tb/mc_pkg_tb.sv
PKG_CHECK_NAMES = [
    "CLK_HZ_DEFAULT", "FS_HZ_DEFAULT", "CYC_LOG2_DEFAULT", "WIN_LOG2_DEFAULT",
    "SAMPLE_W_DEFAULT", "DC_SHIFT_DEFAULT", "UART_IN_BAUD_DEFAULT",
    "UART_ESP_BAUD_DEFAULT", "GAP_BITS_DEFAULT", "DROP_RESYNC_MAX_DEFAULT",
    "FRAME_CYC_MAX", "FRAME_CYC_MARGIN", "LINK_TO_MIN_US_DEFAULT", "LINK_TO_MAX_US",
    "RAW_W", "Y_W", "DC_FRAC", "DC_W", "GAIN_W", "GAIN_FRAC", "CAL_W", "SQ_W",
    "PROD_W", "RAD_W", "RMS_W", "P_W", "S_W", "E_W", "E_FRAC", "T_S_Q4_W",
    "K_E_W", "T_IOC_W", "FCNT_W", "HC_W", "RC_W", "FRAME_VER", "CLIP_MARGIN",
    "RC_CLR_BLKS", "BTN_DEB_MS", "T_S_Q4_DEFAULT", "K_E_DEFAULT",
    "CH_V", "CH_IA", "CH_IB", "N_CH",
    "FC_NONE", "FC_IOC", "FC_SOC", "FC_MM", "FC_UV", "FC_OV", "FC_LINK", "FC_TEST",
    "FB_IOC", "FB_SOC", "FB_MM", "FB_UV", "FB_OV", "FB_LINK", "FB_TEST",
    "N_FAULT", "N_FAULT_EN",
    "ST_INIT", "ST_WAIT_V", "ST_CLOSED", "ST_TRIP_AR", "ST_LOCKOUT",
    "ADDR_W", "DATA_W",
    "CTRL_AUTO_START", "CTRL_AUTO_RECLOSE", "CTRL_DC_TRACK_LSB",
    "CMD_REARM", "CMD_ENERGY_RST", "CMD_CNT_RST", "CMD_FORCE_TRIP", "CMD_TEL_NOW",
    "STB_RELAY", "STB_DEMO", "STB_LINK_OK", "STB_CLIP_LSB", "STB_E_SAT", "STB_EVENT", "B30_OVR",
    "Q12", "Q15", "HYS_SHIFT", "SQRT2_W", "SQRT2_Q15",
    "IOC_THR_W", "SOC_THR_W", "VTHR_W", "HYS_W", "MM_THR_W",
    "IOC_THR_RST", "SOC_THR_RST", "UV_THR_RST", "OV_THR_RST", "HYS_RST",
    "CMD_SYNC", "OP_WRITE", "OP_READ", "PKT_SYNC", "PKT_TEL", "PKT_REPLY",
    "CMD_LEN", "REPLY_LEN", "TEL_LEN", "CMD_GAP_MS",
    "RS_OK", "RS_BAD_ADDR", "RS_READ_ONLY", "CRC8_POLY", "CRC8_INIT",
]
# Every register: A_<name>, W via REGS, RST_<name> for RW/WO/ID
PKG_CHECK_REGS = [v[0] for v in REGS.values()]
