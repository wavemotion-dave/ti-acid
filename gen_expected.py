#!/usr/bin/env python3
"""Compute page 1's expected results from the TMS9900 Data Manual rules.

The original cputest from PeteE used a capture from Classic99 as the reference.

For TI-ACID, no emulator capture is used.  Writes expected.dat: for each opcode
in FUNCS order, for each op1, for each op2: the R1 result word, then the flags
word (high byte = ST after a run preset to EQ only, low byte = ST after a run
preset to L> A> C OV OP).  If 99test3b.dat is present, differences from it
are listed for investigation; it is never used to build the ROM.
"""
import os, struct

L, A, E, C, V, P = 0x8000, 0x4000, 0x2000, 0x1000, 0x0800, 0x0400
INPUTS = [0, 1, 0x7FFF, 0x8000, 0xAAAA, 0xFFFF]
PRESETS = (L | A | C | V | P, E)          # first run, second run
OPS = ("A AB ABS AI ANDI C CB CI COC CLR CZC DEC DECT DIV INC INCT INV LI MOV "
       "MOVB MPY NEG ORI S SB SETO SLA SLA0 SOC SOCB SRA SRA0 SRC SRC0 SRL "
       "SRL0 SWPB SZC SZCB XOR").split()

def signed(x):
    return x - 0x10000 if x & 0x8000 else x

def compare(a, b):
    """L> A> EQ for a compared with b."""
    return (L if a > b else 0) | (A if signed(a) > signed(b) else 0) | (E if a == b else 0)

def parity(word):
    """OP for the byte held in the top half of word."""
    return P if bin(word >> 8).count("1") & 1 else 0

def add(d, s, carry_in=0):
    """16-bit adder: result, carry out, signed overflow."""
    total = d + s + carry_in
    r = total & 0xFFFF
    ov = ~(d ^ s) & (d ^ r) & 0x8000
    return r, (C if total > 0xFFFF else 0), (V if ov else 0)

def sub(d, s):
    """d - s, done as the CPU does it: d + ~s + 1."""
    return add(d, s ^ 0xFFFF, 1)

def execute(op, r0, r1, st):
    """Run one test instruction.  Returns (new R1, new ST)."""
    def put(mask, bits):
        return (st & ~mask) | (bits & mask)
    lae = L | A | E
    arith = lae | C | V
    hi0, hi1, low1 = r0 & 0xFF00, r1 & 0xFF00, r1 & 0x00FF

    def word(r, extra=0, mask=lae):
        return r, put(mask, compare(r, 0) | extra)

    def byte(b, extra=0, mask=lae | P):
        return b | low1, put(mask, compare(b, 0) | parity(b) | extra)

    if op in ("A", "AI"):
        r, c, v = add(r1, r0)
        return word(r, c | v, arith)
    if op == "S":
        r, c, v = sub(r1, r0)
        return word(r, c | v, arith)
    if op == "AB":
        r, c, v = add(hi1, hi0)
        return byte(r, c | v, arith | P)
    if op == "SB":
        r, c, v = sub(hi1, hi0)
        r &= 0xFF00                      # the +1 ripples through the low byte
        return byte(r, c | v, arith | P)
    if op in ("INC", "INCT", "DEC", "DECT"):
        r, c, v = add(r1, {"INC": 1, "INCT": 2, "DEC": 0xFFFF, "DECT": 0xFFFE}[op])
        return word(r, c | v, arith)
    if op == "NEG":
        r, c, v = sub(0, r1)
        return word(r, c | (V if r1 == 0x8000 else 0), arith)
    if op == "ABS":
        # Status compares the ORIGINAL operand with zero.
        # JUDGEMENT CALL: no carry, as no input here produces a carry out
        # of a negation (0 is not negated).  Confirm on real hardware.
        r = (-r1) & 0xFFFF if r1 & 0x8000 else r1
        return r, put(arith, compare(r1, 0) | (V if r1 == 0x8000 else 0))
    if op in ("C", "CI"):
        a, b = (r0, r1) if op == "C" else (r1, r0)
        return r1, put(lae, compare(a, b))
    if op == "CB":
        return r1, put(lae | P, compare(hi0, hi1) | parity(hi0))
    if op in ("COC", "CZC"):
        other = r1 if op == "CZC" else r1 ^ 0xFFFF
        return r1, put(E, E if r0 & other == 0 else 0)
    if op == "CLR":
        return 0, st
    if op == "SETO":
        return 0xFFFF, st
    if op == "SWPB":
        return ((r1 << 8) | (r1 >> 8)) & 0xFFFF, st
    if op == "INV":
        return word(r1 ^ 0xFFFF)
    if op in ("LI", "MOV"):
        return word(r0)
    if op == "MOVB":
        return byte(hi0)
    if op == "ANDI":
        return word(r1 & r0)
    if op in ("ORI", "SOC"):
        return word(r1 | r0)
    if op == "SZC":
        return word(r1 & ~r0 & 0xFFFF)
    if op == "XOR":
        return word(r1 ^ r0)
    if op == "SOCB":
        return byte(hi1 | hi0)
    if op == "SZCB":
        return byte(hi1 & ~hi0 & 0xFF00)
    if op == "MPY":                      # MPY R1,R0: low word lands in R1
        return (r0 * r1) & 0xFFFF, st
    if op == "DIV":                      # DIV R1,R0: dividend R0:R1
        if r1 <= r0:
            return r1, put(V, V)
        return ((r0 << 16) | r1) % r1, put(V, 0)

    # shifts
    count = 1
    if op.endswith("0"):
        count = (r0 & 15) or 16
    kind, r, out, ov = op[:3], r1, 0, 0
    for _ in range(count):
        if kind == "SLA":
            out = r >> 15
            new = (r << 1) & 0xFFFF
            ov |= (new ^ r) & 0x8000
        else:
            out = r & 1
            top = {"SRA": r & 0x8000, "SRL": 0, "SRC": out << 15}[kind]
            new = (r >> 1) | top
        r = new
    mask = arith if kind == "SLA" else lae | C
    return word(r, (C if out else 0) | (V if ov else 0), mask)

def table():
    data = bytearray()
    for op in OPS:
        for op1 in INPUTS:
            for op2 in INPUTS:
                (_, st1), (result, st2) = (execute(op, op1, op2, p) for p in PRESETS)
                data += struct.pack(">HH", result, (st2 & 0xFC00) | ((st1 >> 8) & 0xFC))
    return bytes(data)

# ---------------- addressing-mode matrix (matrix.asm) ----------------
SBUF, DBUF = 0x8370, 0x8378
S0, S1, D0, D1 = 0x8001, 0x7F02, 0x7FFF, 0x00F0
NOPW = 0x1000                      # JMP $+2 pads unused extension words
DUAL = dict(SZC=0x4000, SZCB=0x5000, S=0x6000, SB=0x7000, C=0x8000, CB=0x9000,
            A=0xA000, AB=0xB000, MOV=0xC000, MOVB=0xD000, SOC=0xE000, SOCB=0xF000)
SINGLE = dict(CLR=0x04C0, NEG=0x0500, INV=0x0540, INC=0x0580, INCT=0x05C0,
              DEC=0x0600, DECT=0x0640, SWPB=0x06C0, SETO=0x0700, ABS=0x0740)
REGDST = dict(COC=0x2000, CZC=0x2400, XOR=0x2800, MPY=0x3800, DIV=0x3C00)
SHIFT = dict(SRA=0x0800, SRL=0x0900, SLA=0x0A00, SRC=0x0B00)
# modes: 0 Rn, 1 *Rn, 2 *Rn+, 3 @addr, 4 @addr(Rn)

def field(mode, reg, idx, addr):
    """6-bit operand field and its extension words."""
    if mode == 3:
        return 0x20, [addr]
    if mode == 4:
        return 0x20 | idx, [addr - 2]
    return ({0: 0, 1: 1, 2: 3}[mode] << 4) | reg, []

class Machine:
    def __init__(self, r1, r2, s0):
        self.r = [0, r1, r2, 2, 2]
        self.m = bytearray(16)     # SBUF..DBUF+7
        for addr, v in ((SBUF, s0), (SBUF + 2, S1), (DBUF, D0), (DBUF + 2, D1)):
            self.put(("m", addr), v, False)

    def operand(self, mode, reg, idx, addr, byte):
        if mode == 0:
            return ("r", reg)
        if mode == 3:
            return ("m", addr)
        if mode == 4:
            return ("m", addr - 2 + self.r[idx])
        ea = self.r[reg]
        if mode == 2:
            self.r[reg] = (ea + (1 if byte else 2)) & 0xFFFF
        return ("m", ea)

    def get(self, loc, byte):
        kind, a = loc
        if kind == "r":
            return self.r[a]
        i = a - SBUF
        if byte:
            return self.m[i] << 8
        i &= ~1
        return self.m[i] << 8 | self.m[i + 1]

    def put(self, loc, v, byte):
        kind, a = loc
        if kind == "r":
            self.r[a] = v
            return
        i = a - SBUF
        if byte:
            self.m[i] = v >> 8
        else:
            i &= ~1
            self.m[i], self.m[i + 1] = v >> 8, v & 0xFF

    def state(self, st):
        words = [self.get(("m", a), False) for a in (SBUF, SBUF + 2, DBUF, DBUF + 2)]
        return [self.r[1], self.r[2], self.r[3]] + words + [st & 0xFC00]

def signature(runs):
    sig = 0
    for words in runs:
        for w in words:
            sig = ((sig << 1 | sig >> 15) & 0xFFFF) ^ w
    return sig

def case(word, ext, r1, r2, s0, step):
    """Run step(machine, st) from both status presets, return the table row."""
    runs = []
    for preset in (0xDC00, 0x2000):
        m = Machine(r1, r2, s0)
        runs.append(m.state(step(m, preset)))
    ext = (ext + [NOPW, NOPW])[:2]
    return [word, ext[0], ext[1], r1, r2, s0, signature(runs)]

def dual_case(op, sm, dm, same=False, odd=False):
    byte = op.endswith("B")
    dreg = 1 if same else 2
    sa, da = SBUF + odd, DBUF + odd
    sf, sx = field(sm, 1, 4, sa)
    df, dx = field(dm, dreg, 3, da)
    r1 = SBUF if sm in (1, 2) else S0
    r2 = DBUF if dm in (1, 2) else D0

    def step(m, st):
        src = m.get(m.operand(sm, 1, 4, sa, byte), byte)
        dst = m.operand(dm, dreg, 3, da, byte)
        old = m.get(dst, byte)
        new, st = execute(op, src, old, st)
        if op not in ("C", "CB"):
            m.put(dst, new, byte)
        return st
    return case(DUAL[op] | df << 6 | sf, sx + dx, r1, r2, S0, step)

def single_case(op, mode):
    f, x = field(mode, 2, 3, DBUF)

    def step(m, st):
        loc = m.operand(mode, 2, 3, DBUF, False)
        new, st = execute(op, 0, m.get(loc, False), st)
        m.put(loc, new, False)
        return st
    return case(SINGLE[op] | f, x, S0, DBUF if mode in (1, 2) else D0, S0, step)

def regdst_case(op, mode):
    f, x = field(mode, 1, 4, SBUF)

    def step(m, st):
        src = m.get(m.operand(mode, 1, 4, SBUF, False), False)
        hi, lo = m.r[2], m.r[3]
        if op == "MPY":
            m.r[2], m.r[3] = divmod(src * hi, 0x10000)
        elif op == "DIV":
            if src <= hi:
                return st | V
            m.r[2], m.r[3] = divmod(hi << 16 | lo, src)
            return st & ~V
        else:
            _, st = execute(op, src, hi, st)
            if op == "XOR":
                m.r[2] = src ^ hi
        return st
    return case(REGDST[op] | 2 << 6 | f, x, SBUF if mode in (1, 2) else S0, D0, S0, step)

def x_case(mode):
    inc_r2 = 0x0582
    f, x = field(mode, 1, 4, SBUF)

    def step(m, st):
        m.operand(mode, 1, 4, SBUF, False)
        m.r[2], st = execute("INC", 0, m.r[2], st)
        return st
    return case(0x0480 | f, x, SBUF if mode in (1, 2) else inc_r2, D0, inc_r2, step)

def shift_case(op, count):
    value = 0xA5C3

    def step(m, st):
        m.r[2], st = execute(op + "0", count, m.r[2], st)
        return st
    return case(SHIFT[op] | count << 4 | 2, [], S0, value, S0, step)

def matrix():
    groups = []
    for op in DUAL:
        rows = [dual_case(op, s, d) for s in range(5) for d in range(5)]
        rows.append(dual_case(op, 2, 2, same=True))       # *R1+,*R1+
        if op.endswith("B"):
            rows.append(dual_case(op, 3, 3, odd=True))    # odd addresses
        groups.append((op, rows))
    groups += [(op, [single_case(op, d) for d in range(5)]) for op in SINGLE]
    groups += [(op, [regdst_case(op, m) for m in range(5)]) for op in REGDST]
    groups.append(("X", [x_case(m) for m in range(5)]))
    groups += [(op, [shift_case(op, n) for n in range(1, 16)]) for op in SHIFT]
    out = ["* Made by gen_expected.py - do not edit",
           "* row: opcode, ext1, ext2, R1, R2, source word, signature", "GROUPS"]
    for name, rows in groups:
        out += [f"       TEXT '{name:<4}'", f"       DATA {len(rows)}"]
        out += ["       DATA " + ",".join(f">{v:04X}" for v in row) for row in rows]
    for name in ("B", "BL", "BLWP", "XOP"):               # hand-written in asm
        out += [f"       TEXT '{name:<4}'", f"       DATA 0,MX{name}"]
    out.append("GEND")
    return "\n".join(out) + "\n", sum(len(r) for _, r in groups)

def report(data, capture):
    if len(capture) != len(data):
        print(f"capture is {len(capture)} bytes, expected {len(data)}: not compared")
        return
    diffs = [i for i in range(0, len(data), 4) if data[i:i+4] != capture[i:i+4]]
    print(f"{len(diffs)} of {len(data)//4} vectors differ from the capture")
    for i in diffs:
        n = i // 4
        op, a, b = OPS[n // 36], INPUTS[n // 6 % 6], INPUTS[n % 6]
        r, f = struct.unpack(">HH", data[i:i+4])
        cr, cf = struct.unpack(">HH", capture[i:i+4])
        print(f"  {op:<4} op1={a:04X} op2={b:04X}  manual {r:04X}/{f:04X}  capture {cr:04X}/{cf:04X}")

def main():
    here = os.path.dirname(os.path.abspath(__file__))
    data = table()
    with open(os.path.join(here, "expected.dat"), "wb") as f:
        f.write(data)
    text, count = matrix()
    with open(os.path.join(here, "matrix.asm"), "w") as f:
        f.write(text)
    print(f"matrix.asm: {count} addressing cases")
    old = os.path.join(here, "99test3b.dat")
    if os.path.isfile(old):
        with open(old, "rb") as f:
            report(data, f.read())

if __name__ == "__main__":
    main()
