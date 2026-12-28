# TI-99/4A Emulator Acid Test

A 128K cartridge that probes the places where TI-99/4A emulators tend to differ from real hardware in an effort to strengthen the emulation cores.

## What is tested

| Page | Area | Highlights |
|---|---|---|
| 1 | Data opcodes | 40 instruction forms, run directly and through `X`, on 36 operand pairs, result and flags |
| 2 | CPU behavior | Addressing order, context switches, all jumps, `XOP`, VDP interrupt |
| 3 | Memory and quirks | Scratchpad and port mirrors, `IDLE`, `RSET`, SAMS |
| 4 | GROM, VDP status, interrupts | GROM bases and the last 2K, fifth sprite, 9901 mask |
| 5 | Addressing modes | 458 generated cases plus `B`, `BL`, `BLWP`, `XOP` |
| 6 | CRU and control | `SBO`, `SBZ`, `TB`, `LDCR`, `STCR`, timer, `CKON`, `CKOF`, `LREX`, `STWP` |
| 7 | CPU edge cases | Self-modifying code, wraparound, `MPY`/`DIV` extremes |
| 8 | VDP memory and registers | All 16K VRAM, address latch, read-ahead, interrupt enable |
| 9 | Sprites | Collision rules |
| 10 | 9901 Timing | Timing of instructions vs the clock across a number of loops |
| 11 | Speech | ROM read, status, Speak External |
| 12 | Odd workspace pointer | Staged, run last because it can crash a CPU core |
| last | Summary | PASS/FAIL/SKIP per category and a score |

## Building and running

You need Python 3 and `xas99.py` from the xdt99 tools. Keep `acidtest.asm`, `build.py` and `gen_expected.py` together:

```
python3 build.py /path/to/folder/containing/xas99
```

This writes `expected.dat`, `matrix.asm` and `TI-ACID8.bin` (128K, non-inverted "8" bank switching). Choose **TI99-4A EMU ACID TEST** from the console menu. Press any key to move to the next page. Do not hold keys during tests.

Memory expansion, SAMS and the speech synthesizer are optional. Their tests show SKIP when absent.

## Reading the screen

* **Page 1** shows each opcode as `OK`, `NO!` (direct form failed) or `XN` (only the `X` form failed). Detail lines (first 8 failures) show: name, operand 1, operand 2, result, expected, flags, expected flags. In each flags word the high byte comes from the run that started with only EQ set, and the low byte from the run that started with L>, A>, C, OV and OP set.
* **Pages 2-4 and 6-11** show `PASS`, `SKIP`, or `FAIL` followed by *got* and *expected*.
* **Page 5** shows `OK`, `NO!` or `--` (skipped). After `NO!` come the number of failed cases and the first failing opcode word. For `B`, `BL`, `BLWP` and `XOP` the second number is a mask of bad modes (`B`/`BL`/`BLWP`: 1 `*R`, 2 `*R+`, 4 `@A`, 8 `@A(R)`; `XOP`: 1 `R`, 2 `*R`, 4 `*R+`, 8 `@A`, >10 `@A(R)`). `FFFF` means `XOP` hung.
* **Score** is out of 9900. See Score below.
* A `?` beside a summary row means its counts do not add up: something corrupted the counters, so no score is given.

## If it hangs, crashes or goes blank

* The name of a test is printed before it runs, so the last line on screen is the one to look at.
* Stuck on `IDLE WAITS FOR INTERRUPT`: `IDLE` never wakes.
* Stuck or crashed on an `ODD WP` line: WP bit 15 is not masked.
* The `XOP` watchdog only works if the CPU is still running and taking interrupts.

## How much to trust a FAIL

Real hardware is the authority, then TI's data manuals, then community hardware research. Agreement between emulators is only a hint.

* An earlier build containing pages 1-6 passed every test on a real console with real SAMS. That build froze before the summary. Tests added or changed since (including the new `IDLE` synchronisation) still need hardware confirmation.
* Pages 7-11, and the current build as a whole, are awaiting hardware results.
* `NO HIT: BOTH OFF LEFT` follows hardware and emulator results. It disagrees with a plain reading of the data manual.
* The GROM last-2K, fifth-sprite counter, read-ahead buffer and speech expectations rest on community research more than on TI documents.
* The interpreter used during development shares the author's assumptions and models no interrupts, sprites or speech. It checks the test code, not the hardware.

## F18A and PICO9918

The GROM/VDP page and the sprite page check for an F18A or PICO9918. If one answers, the fifth-sprite tests (flag and number, and the three number-counter tests) and `NO HIT: HIDDEN 5TH` show `PASS [F18A]` or `FAIL [F18A]`. They are scored like any other test. A board set to draw 32 sprites per line is expected to fail some of them; set to the standard four, they should pass. The tagged lines have no room for got and expected values.

## Score

The summary shows a score out of **9900**. The score starts at 9900 and subtracts the penalties accumulated by the tests; it is clamped at zero and can never become negative. Skipped tests cost nothing. The score is a weighted compatibility indicator, not a percentage or a direct measure of emulator quality. Penalties reflect a judgement about how much software a fault is likely to break.

The eight category rows and their **TOTAL** are the original functional-test tally. **TIMING TESTS** is a separate row immediately below TOTAL: it reports the timing suite's own PASS, FAIL and SKIP counts and does not change the functional-test totals. The final score includes timing penalties as well as the penalties listed below.

### Functional-test penalties

A failed test deducts the number of points shown here. For Page 1, the penalty is per failing opcode; for Page 5, it is per instruction with one or more failing addressing cases. For named tests, the penalty is per failed test.

| Failure | Points deducted |
|---|---:|
| Page 1: a common opcode (`A`, `AB`, `AI`, `ANDI`, `C`, `CB`, `CI`, `CLR`, `DEC`, `INC`, `INCT`, `DECT`, `LI`, `MOV`, `MOVB`, `ORI`, `S`, `SB`, `SLA`, `SRA`, `SRL`) | 200 |
| Page 1: any other opcode | 100 |
| Page 5: an instruction with any bad addressing case (details: `NO!`, failed count, first opcode or mode mask) | 100 |
| `ALL JUMPS VS ALL STATUS`, `BL SAVES RETURN IN R11`, `BLWP SAVES WP PC ST`, `RTWP LOADS STATUS`, `LIMI 2 TAKES INTERRUPT`, `GROM 0 STARTS WITH >AA` | 1000 |
| `MOV *R0+,*R0+ SRC ORDER`, `A R0,*R1+ DEST ORDER`, `WORD AT ODD ADDRESS`, `AUTOINC BYTE 1 WORD 2`, `MOVB KEEPS OTHER BYTE`, `LIMI 0 BLOCKS INTERRUPT`, `LIMI SETS STATUS MASK`, `VDP INT FLAG AND CRU BIT`, `SCRATCH READ VIA >8000`, `SCRATCH WRITE VIA >8100`, `SCRATCH MIRROR >8200`, `GROM WRAPS WITHIN 8K`, `GROM ADDR READS AS NEXT`, `ALL 16K VRAM, NO ALIASING`, `VRAM ADDRESS WRAPS 16K`, `VRAM READ AUTOINCREMENT`, `STATUS READ RESETS LATCH`, `DATA READ RESETS LATCH`, `HIT: SPRITES OVERLAP`, `NO HIT: ONLY TOUCHING`, `NO HIT: BLANK PATTERN`, `SBO SBZ TB ON 9901 PINS`, `STCR 1 TO 8 ON KEY ROWS`, `LDCR SENDS LSB FIRST`, `STCR PADS WITH ZEROS`, `REGISTERS ARE MEMORY` | 250 |
| `DIV OVERFLOW, NO CHANGE`, `SHIFT COUNT FROM R0`, `SHIFT R0=16 MEANS 16`, `SLA SETS OVERFLOW`, `SCRATCHPAD MIRRORS`, `BYTE WRITE TO 32K RAM`, `XOP 2 CONTEXT SWITCH`, `VDP PORT MIRRORS`, `CONSOLE ROM IGNORES WRITE`, `BL *R11 USES OLD R11`, `SAMS PAGES HOLD DATA`, `SAMS ONE PAGE, 2 WINDOWS`, `SAMS PASS MODE IS PAGE 2`, `SAMS REG READS BOTH BYTES`, `ALL RAM, ALL 4 MIRRORS`, `GROM READ VIA BASE 1`, `GROM ADDRESS VIA BASE 1`, `CONSOLE GROM ON 16 BASES`, `9901 MASK BLOCKS VDP INT`, `SPRITE HIT RELATCHES`, `FIFTH SPRITE FLAG AND NUM`, `WRITE FILLS READ BUFFER`, `INT OFF: FLAG, NO LINE`, `INT ON WITH FLAG SET`, `HIT: TRANSPARENT SPRITES`, `HIT: EARLY CLOCK IS -32`, `HIT: Y >FF IS TOP LINE`, `NO HIT: AFTER >D0`, `NO HIT: HIDDEN 5TH`, `HIT: MAGNIFIED REACHES`, `HIT: 16X16 REACHES`, `NO HIT: SCREEN BLANKED`, `SPRITE TABLE REG MASKS`, `SPEECH ROM BYTE 0 IS >AA`, `ROM ADDRESS STEPS ON`, `ROM ADDRESS RELOADS`, `IDLE STATUS AFTER RESET`, `SPEAK EXTERNAL TALKS`, `TALK ENDS, FIFO EMPTY`, `CRU DISPLACEMENT SIGNED`, `SBO SBZ KEEP STATUS`, `LDCR STCR 1 TO 6 BITS`, `LDCR ALL 5 MODES`, `STCR ALL 5 MODES`, `LDCR *R+ STEPS 1 OR 2`, `STCR *R+ STEPS 1 OR 2`, `LDCR BYTE AT ODD ADDRESS`, `LDCR BYTE STATUS, PARITY`, `LDCR WORD STATUS`, `STCR STATUS, PARITY`, `9901 TIMER COUNTS DOWN`, `STWP STORES WP`, `MOV *R1+,R1`, `MOV R1,*R1+`, `A *R1+,R1`, `DIV BY ZERO OVERFLOWS`, `OVERLAPPING WORKSPACES`, `RTWP RESTORES INT MASK`, `SWPB ODD ADDRESS` | 50 |
| `MPY R15 SPILLS PAST WS`, `X OF A JUMP`, `RSET CLEARS INT MASK`, `IDLE WAITS FOR INTERRUPT`, `SAMS REGS HIDE WHEN OFF`, `GROM ADDR VIA BASE 15`, `GROM LAST 2K OR-MIRRORS`, `5S NUMBER STOPS AT >D0 5`, `5S NUMBER STOPS AT >D0 20`, `5S NUMBER COUNTS TO 31`, `REGISTER NUMBER IS 3 BITS`, `NO HIT: BOTH OFF LEFT`, `NO HIT: TEXT MODE`, `R12 UNUSED BITS IGNORED`, `9901 REPEATS EVERY 32`, `CKON CKOF LREX HARMLESS`, `RUN JUST-WRITTEN CODE`, `INDEX ADDRESS WRAPS 64K`, `MPY >FFFF BY >FFFF`, `DIV LARGEST QUOTIENT`, `DIV R15 SPILLS PAST WS`, `X OF AN X`, `B *R11+ STEPS R11`, `ODD WP: WRITE A REGISTER`, `ODD WP: READ A REGISTER`, `ODD WP: BLWP`, `ODD WP: RTWP` | 10 |

### Timing-test penalties

The timing page is a scored compliance suite, not just an informational benchmark. It contains **14 timing rows**: 12 instruction/memory timing tests, `LOOP ONLY, CART`, and `ONE VIDEO FRAME`. Each row is run twice. The timing summary counts a row as:

- **PASS** when both readings are within that row's tolerance of the expected value (`OK`).
- **FAIL** when either reading is outside tolerance (`HI` or `LO`). A row can contribute only one pass or one fail, even if both runs are outside tolerance.
- **SKIP** when a timing row is explicitly skipped. The current timing suite does not define optional timing skips, so its normal summary has zero skips.

For scoring, the code uses the **worse of the two readings** (the one furthest from expected). It calculates the absolute difference from expected, then subtracts the row's allowed tolerance. Only the amount beyond tolerance is penalized:

`excess = max(0, abs(reading - expected) - tolerance)`

The penalty for a row is:

- `excess²` points when excess is 0 through 15 ticks.
- **250 points maximum** when excess is greater than 15 ticks.

In other words, small timing differences have a quadratic penalty, while a large outlier cannot take more than 250 points from the overall score for that row. The two runs are not penalized separately; the worst run determines the row's single penalty. The penalty is added to the same accumulated loss used by the functional tests.

Current expected values and tolerances are:

| Timing row | Expected ticks | Tolerance |
|---|---:|---:|
| LOOP ONLY, PAD | 627 | ±2 |
| MOV R,R | 1065 | ±2 |
| A R,R | 1065 | ±2 |
| SLA R,15 | 1940 | ±2 |
| MPY | 2252 | ±2 |
| DIV | 4091 | ±4 |
| MOV @PAD,R | 1314 | ±2 |
| MOV @ROM,R | 1440 | ±2 |
| MOV R,@32K | 1565 | ±2 |
| VDP DATA WRITE | 1565 | ±2 |
| VDP DATA READ | 1440 | ±2 |
| GROM DATA READ | 2097 | ±2 |
| LOOP ONLY, CART | 877 | ±2 |
| ONE VIDEO FRAME | 781 | ±2 |

The expected values above are the current **NTSC (60 Hz)** references. The video-frame test currently uses a fixed expected value of 781 ticks; it does not auto-detect PAL/50 Hz timing. A PAL system will therefore be judged against the NTSC reference until PAL detection/reference handling is added.

**Example:** if `GROM DATA READ` measures 2105 ticks, expected is 2097 and tolerance is 2. The deviation is 8 ticks, so excess is `8 - 2 = 6`; the penalty is `6² = 36` points. If the worse run is 2120, the deviation is 23, excess is 21, and the row reaches the 250-point cap.

The `OK`/`HI`/`LO` status describes timing accuracy, not whether the emulator is fast or slow in an absolute cross-platform sense. `HI` means the measured tick count is above expected; `LO` means it is below expected. The 9901 tick count is used as the measurement unit; one tick is 64 CPU clocks.


| Failure | Points |
|---|---|
| Page 1: a common opcode (`A`, `AB`, `AI`, `ANDI`, `C`, `CB`, `CI`, `CLR`, `DEC`, `INC`, `INCT`, `DECT`, `LI`, `MOV`, `MOVB`, `ORI`, `S`, `SB`, `SLA`, `SRA`, `SRL`) | 200 |
| Page 1: any other opcode | 100 |
| Page 5: an instruction with any bad addressing case (details: `NO!`, failed count, first opcode or mode mask) | 100 |
| `ALL JUMPS VS ALL STATUS`, `BL SAVES RETURN IN R11`, `BLWP SAVES WP PC ST`, `RTWP LOADS STATUS`, `LIMI 2 TAKES INTERRUPT`, `GROM 0 STARTS WITH >AA` | 1000 |
| `MOV *R0+,*R0+ SRC ORDER`, `A R0,*R1+ DEST ORDER`, `WORD AT ODD ADDRESS`, `AUTOINC BYTE 1 WORD 2`, `MOVB KEEPS OTHER BYTE`, `LIMI 0 BLOCKS INTERRUPT`, `LIMI SETS STATUS MASK`, `VDP INT FLAG AND CRU BIT`, `SCRATCH READ VIA >8000`, `SCRATCH WRITE VIA >8100`, `SCRATCH MIRROR >8200`, `GROM WRAPS WITHIN 8K`, `GROM ADDR READS AS NEXT`, `ALL 16K VRAM, NO ALIASING`, `VRAM ADDRESS WRAPS 16K`, `VRAM READ AUTOINCREMENT`, `STATUS READ RESETS LATCH`, `DATA READ RESETS LATCH`, `HIT: SPRITES OVERLAP`, `NO HIT: ONLY TOUCHING`, `NO HIT: BLANK PATTERN`, `SBO SBZ TB ON 9901 PINS`, `STCR 1 TO 8 ON KEY ROWS`, `LDCR SENDS LSB FIRST`, `STCR PADS WITH ZEROS`, `REGISTERS ARE MEMORY` | 250 |
| `DIV OVERFLOW, NO CHANGE`, `SHIFT COUNT FROM R0`, `SHIFT R0=16 MEANS 16`, `SLA SETS OVERFLOW`, `SCRATCHPAD MIRRORS`, `BYTE WRITE TO 32K RAM`, `XOP 2 CONTEXT SWITCH`, `VDP PORT MIRRORS`, `CONSOLE ROM IGNORES WRITE`, `BL *R11 USES OLD R11`, `SAMS PAGES HOLD DATA`, `SAMS ONE PAGE, 2 WINDOWS`, `SAMS PASS MODE IS PAGE 2`, `SAMS REG READS BOTH BYTES`, `ALL RAM, ALL 4 MIRRORS`, `GROM READ VIA BASE 1`, `GROM ADDRESS VIA BASE 1`, `CONSOLE GROM ON 16 BASES`, `9901 MASK BLOCKS VDP INT`, `SPRITE HIT RELATCHES`, `FIFTH SPRITE FLAG AND NUM`, `WRITE FILLS READ BUFFER`, `INT OFF: FLAG, NO LINE`, `INT ON WITH FLAG SET`, `HIT: TRANSPARENT SPRITES`, `HIT: EARLY CLOCK IS -32`, `HIT: Y >FF IS TOP LINE`, `NO HIT: AFTER >D0`, `NO HIT: HIDDEN 5TH`, `HIT: MAGNIFIED REACHES`, `HIT: 16X16 REACHES`, `NO HIT: SCREEN BLANKED`, `SPRITE TABLE REG MASKS`, `SPEECH ROM BYTE 0 IS >AA`, `ROM ADDRESS STEPS ON`, `ROM ADDRESS RELOADS`, `IDLE STATUS AFTER RESET`, `SPEAK EXTERNAL TALKS`, `TALK ENDS, FIFO EMPTY`, `CRU DISPLACEMENT SIGNED`, `SBO SBZ KEEP STATUS`, `LDCR STCR 1 TO 6 BITS`, `LDCR ALL 5 MODES`, `STCR ALL 5 MODES`, `LDCR *R+ STEPS 1 OR 2`, `STCR *R+ STEPS 1 OR 2`, `LDCR BYTE AT ODD ADDRESS`, `LDCR BYTE STATUS, PARITY`, `LDCR WORD STATUS`, `STCR STATUS, PARITY`, `9901 TIMER COUNTS DOWN`, `STWP STORES WP`, `MOV *R1+,R1`, `MOV R1,*R1+`, `A *R1+,R1`, `DIV BY ZERO OVERFLOWS`, `OVERLAPPING WORKSPACES`, `RTWP RESTORES INT MASK`, `SWPB ODD ADDRESS` | 50 |
| `MPY R15 SPILLS PAST WS`, `X OF A JUMP`, `RSET CLEARS INT MASK`, `IDLE WAITS FOR INTERRUPT`, `SAMS REGS HIDE WHEN OFF`, `GROM ADDR VIA BASE 15`, `GROM LAST 2K OR-MIRRORS`, `5S NUMBER STOPS AT >D0 5`, `5S NUMBER STOPS AT >D0 20`, `5S NUMBER COUNTS TO 31`, `REGISTER NUMBER IS 3 BITS`, `NO HIT: BOTH OFF LEFT`, `NO HIT: TEXT MODE`, `R12 UNUSED BITS IGNORED`, `9901 REPEATS EVERY 32`, `CKON CKOF LREX HARMLESS`, `RUN JUST-WRITTEN CODE`, `INDEX ADDRESS WRAPS 64K`, `MPY >FFFF BY >FFFF`, `DIV LARGEST QUOTIENT`, `DIV R15 SPILLS PAST WS`, `X OF AN X`, `B *R11+ STEPS R11`, `ODD WP: WRITE A REGISTER`, `ODD WP: READ A REGISTER`, `ODD WP: BLWP`, `ODD WP: RTWP` | 10 |

## 9901 timing page

Raw measurements vs actual hardware expectations. One tick is 64 CPU clocks. Each row times 2000 passes of a `DEC`/`JNE` loop around one instruction, twice; `ONE VIDEO FRAME` is interrupt to interrupt. Please report the whole screen, with the console type (50 or 60 Hz) and any expansion hardware.

## Test reference

### Page 1: data opcodes
Operands are `>0000 >0001 >7FFF >8000 >AAAA >FFFF`, in every pairing. Opcodes: `A`, `AB`, `ABS`, `AI`, `ANDI`, `C`, `CB`, `CI`, `COC`, `CLR`, `CZC`, `DEC`, `DECT`, `DIV`, `INC`, `INCT`, `INV`, `LI`, `MOV`, `MOVB`, `MPY`, `NEG`, `ORI`, `S`, `SB`, `SETO`, `SLA`, `SLA0`, `SOC`, `SOCB`, `SRA`, `SRA0`, `SRC`, `SRC0`, `SRL`, `SRL0`, `SWPB`, `SZC`, `SZCB`, `XOR`. A trailing `0` means the shift count comes from R0.

A failure in one opcode usually points to its flag logic (compare the flags columns) or, if the result differs too, the operation itself. Many failures at once suggest a shared flag or addressing routine. `XN` points to the `X` instruction.

Expected values come from `gen_expected.py`, which follows the data manual. They matched an earlier Classic99 capture on all 1440 vectors. One judgement call: `ABS` leaves carry clear.

### Page 2: CPU behavior
| Test on screen | What it does | A FAIL usually means |
|---|---|---|
| `MOV *R0+,*R0+ SRC ORDER` | MOV *R0+,*R0+ with R0=>8300. The source address is taken and R0 stepped before the destination address is formed, so >8302 lands at >8302 and R0 ends at >8304. | Source and destination operands are resolved in the wrong order, or the autoincrement is applied late. |
| `A R0,*R1+ DEST ORDER` | A R0,*R1+ . The destination value is read before R1 steps, and the step is seen afterwards. | The read-modify-write uses the stepped pointer, or R1 is stepped twice (once for read, once for write). |
| `BL SAVES RETURN IN R11` | BL must leave the address of the following instruction in R11. | Wrong return address from BL. |
| `BLWP SAVES WP PC ST` | BLWP stores the caller's WP, PC and ST in the new R13, R14 and R15. | Context switch saves the wrong values. |
| `RTWP LOADS STATUS` | RTWP loads WP, PC and ST from R13-R15. | ST is not fully restored from R15. |
| `ALL JUMPS VS ALL STATUS` | Forces all 64 combinations of the six status flags with RTWP and tries all 13 jumps against each. Got/expected is a bit mask of jumps taken for the first bad status. | One or more jump conditions are wrong. JH, JL, JHE and JLE (logical compares) and JGT, JLT (arithmetic) are the usual culprits. |
| `DIV OVERFLOW, NO CHANGE` | DIV where the divisor is not greater than the high word must set OV and leave the dividend alone. | Overflow case still writes a quotient, or OV is not set. |
| `MPY R15 SPILLS PAST WS` | MPY with destination R15 puts the low word in the memory word after the workspace. | Emulator wraps register 16 back to R0 or drops the word. |
| `SHIFT COUNT FROM R0` | Shift count 0 takes the count from R0, low 4 bits only. | More than 4 bits of R0 are used. |
| `SHIFT R0=16 MEANS 16` | A count of 0 in the low nibble of R0 means shift 16 places. | R0 low nibble 0 is treated as no shift. |
| `SLA SETS OVERFLOW` | SLA sets OV if the sign bit changes during the shift. | SLA does not track overflow. |
| `WORD AT ODD ADDRESS` | Word access to an odd address ignores address bit 15. | Unaligned word access is performed instead of being masked. |
| `AUTOINC BYTE 1 WORD 2` | *R+ steps by 1 for byte operations and 2 for word operations. | Wrong autoincrement size. |
| `MOVB KEEPS OTHER BYTE` | MOVB to an odd address changes only that byte. | Byte writes disturb the other half of the word. |
| `SCRATCHPAD MIRRORS` | The 256-byte scratchpad appears at >8000, >8100, >8200 and >8300. | Scratchpad mirrors are not decoded. |
| `BYTE WRITE TO 32K RAM` | Byte write into 32K expansion keeps the neighbouring byte. SKIP without memory expansion. | The 8-bit bus read-before-write handling is wrong. |
| `LIMI SETS STATUS MASK` | LIMI sets the interrupt mask visible to STST. | Mask bits not stored in ST. |
| `XOP 2 CONTEXT SWITCH` | XOP 2: new WP/PC from >0048, source address in new R11, old context in R13-R15, ST bit 6 set. SKIP if the ROM vector differs. A watchdog gives up after about 2 seconds (FFFF). | XOP is not implemented correctly. FFFF means it never came back. |
| `VDP INT FLAG AND CRU BIT` | The VDP frame flag shows in status and at CRU bit 2 (active low), and a status read releases both. | VDP interrupt line and status flag are not linked. |
| `LIMI 0 BLOCKS INTERRUPT` | With LIMI 0 a pending VDP interrupt must not be taken. | Interrupt mask ignored. |
| `LIMI 2 TAKES INTERRUPT` | With LIMI 2 the pending interrupt is taken exactly once, through the console ISR and its user hook at >83C4. | Interrupt never taken, or taken repeatedly. |

### Page 3: memory and quirks
| Test on screen | What it does | A FAIL usually means |
|---|---|---|
| `SCRATCH READ VIA >8000` | A word written at >8352 reads back at >8052. | Read mirror missing. |
| `SCRATCH WRITE VIA >8100` | A word written at >8152 appears at >8352. | Write mirror missing. |
| `SCRATCH MIRROR >8200` | Same for the >8200 mirror. | Mirror missing. |
| `VDP PORT MIRRORS` | VDP ports are partially decoded: writes through >8FFE/>8FFC and a read through >8BFC. | Only the canonical port addresses are recognised. |
| `CONSOLE ROM IGNORES WRITE` | A write to console ROM must have no effect. | ROM is writable. |
| `BL *R11 USES OLD R11` | BL *R11 jumps to the address R11 held before the link is stored. | R11 is overwritten before the target is read. |
| `X OF A JUMP` | X of a JMP instruction jumps relative to the X. | X does not apply PC-relative displacement. |
| `RSET CLEARS INT MASK` | RSET clears the interrupt mask. | RSET treated as a no-op. |
| `IDLE WAITS FOR INTERRUPT` | IDLE must wait for an interrupt, and the handler runs before the next instruction. Synchronised to a frame first to avoid a race. | IDLE is a no-op. If the cart hangs on this line, IDLE never wakes. |
| `SAMS PAGES HOLD DATA` | Two SAMS pages mapped in turn at >2000 keep separate data. All SAMS tests SKIP if paging is not detected. | Paging is broken. |
| `SAMS ONE PAGE, 2 WINDOWS` | One page mapped at >2000 and >3000 shows the same data in both. | Mapper copies memory instead of aliasing it. |
| `SAMS PASS MODE IS PAGE 2` | With the mapper off, >2000 shows page 2. | Pass-through mode wrong. |
| `SAMS REGS HIDE WHEN OFF` | With register access off, writes to >4004 change nothing. | Registers stay visible after SBZ 0. |
| `SAMS REG READS BOTH BYTES` | A 16-bit read of a mapper register returns the page number in both bytes. | Register read-back fills only one byte. |
| `ALL RAM, ALL 4 MIRRORS` | Every scratchpad word is written through each of the four mirrors and read through all four, plus an odd byte write. Got is the number of bad accesses. Contents are restored. | Some mirror or address range is not fully mirrored. |

### Page 4: GROM, VDP status and interrupts
| Test on screen | What it does | A FAIL usually means |
|---|---|---|
| `GROM 0 STARTS WITH >AA` | Console GROM 0 starts with >AA. | GROM reads or address writes do not work. |
| `GROM READ VIA BASE 1` | Set the address at base 0, read data at base 1 (>9804). | Only GROM base 0 is decoded. |
| `GROM ADDRESS VIA BASE 1` | Set the address through base 1 (>9C06), read at base 0. | Address writes to other bases ignored. |
| `CONSOLE GROM ON 16 BASES` | Console GROMs 0-2 answer identically on all 16 bases. Expects >0030 (48) matches. | Bases are not mirrored. Got is the number that matched. |
| `GROM ADDR READS AS NEXT` | Reading the address register returns the current address plus one. | Prefetch increment not modelled. |
| `GROM ADDR VIA BASE 15` | The same through base 15 (>983E). | Address port not mirrored. |
| `GROM WRAPS WITHIN 8K` | Reading past >1FFF wraps to >0000 of the same GROM. | Counter carries into the next GROM. |
| `9901 MASK BLOCKS VDP INT` | SBZ 2 masks the VDP interrupt at the 9901 even with LIMI 2. | 9901 mask bits are ignored when delivering interrupts. |
| `GROM LAST 2K OR-MIRRORS` | A console GROM holds 6K. >1800+x reads as (>0800+x OR >1000+x). Expects >0300 matches. | The last 2K is empty, zero or a straight mirror. |
| `SPRITE HIT RELATCHES` | Sprite pairs high and low on screen must set the coincidence flag twice in one frame. | Collisions are evaluated once per frame instead of as lines are drawn. |
| `FIFTH SPRITE FLAG AND NUM` | Five sprites on a line: flag set and number 4. Status is read once after a whole frame. | Fifth-sprite flag not set or lost. |
| `5S NUMBER STOPS AT >D0 5` | With no fifth sprite, the status number stops at the >D0 terminator (entry 5). | The number field does not act as a counter. |
| `5S NUMBER STOPS AT >D0 20` | Same with the terminator at entry 20. | The number field does not act as a counter. |
| `5S NUMBER COUNTS TO 31` | With no terminator the number reaches 31. | The number field does not act as a counter. |

### Page 5: addressing modes
Two-operand instructions (`SZC SZCB S SB C CB A AB MOV MOVB SOC SOCB`) run all 25 source/destination mode pairs, plus `*R1+,*R1+`, and byte forms add an odd-address case. One-operand instructions run 5 modes; `COC CZC XOR MPY DIV` and `X` run 5 source modes; shifts run counts 1-15. Each case runs twice with different starting flags and compares a signature of R1, R2, R3, both data buffers and the status bits. Use the reported opcode word to find the instruction and modes.

### Page 6: CRU and control
| Test on screen | What it does | A FAIL usually means |
|---|---|---|
| `SBO SBZ TB ON 9901 PINS` | SBO, SBZ and TB on 9901 output pins P0-P5 read back what was written. Expects 12 good reads. | Output pins cannot be read back. |
| `SBO SBZ KEEP STATUS` | SBO and SBZ leave the status register alone. | Single-bit CRU writes change flags. |
| `CRU DISPLACEMENT SIGNED` | The CRU bit offset is a signed 8-bit displacement from R12. | Negative offsets mishandled. |
| `R12 UNUSED BITS IGNORED` | R12 bit 15 and bits 0-2 do not take part in the CRU address. | R12 not masked. |
| `9901 REPEATS EVERY 32` | The 9901 repeats every 32 CRU bits. | 9901 decoded at one place only. |
| `LDCR SENDS LSB FIRST` | LDCR sends the least significant bit to the lowest CRU address. | Bit order reversed. |
| `STCR PADS WITH ZEROS` | STCR of fewer than 8 bits right-justifies, zero fills, and leaves the other register byte. | Unused bits not cleared. |
| `LDCR STCR 1 TO 6 BITS` | LDCR/STCR round trips for counts 1-6. | A particular bit count is wrong. |
| `STCR 1 TO 8 ON KEY ROWS` | STCR of 1-8 bits from idle keyboard rows returns all ones. Do not hold a key. | Wrong count handling on input, or a key held. |
| `LDCR *R+ STEPS 1 OR 2` | LDCR *R+ steps 1 for up to 8 bits, 2 for 9-16. | Wrong autoincrement. |
| `STCR *R+ STEPS 1 OR 2` | STCR *R+ steps 1 or 2 likewise. | Wrong autoincrement. |
| `LDCR ALL 5 MODES` | LDCR with each general addressing mode. Expects 5. | A source mode is broken. |
| `STCR ALL 5 MODES` | STCR with each general addressing mode. Expects 5. | A destination mode is broken. |
| `LDCR BYTE AT ODD ADDRESS` | Byte LDCR from an odd address takes the low byte. | Even byte used. |
| `LDCR BYTE STATUS, PARITY` | Byte LDCR sets L>, A>, EQ and odd parity. | LDCR status wrong. |
| `LDCR WORD STATUS` | Word LDCR sets L> and A>. | LDCR status wrong. |
| `STCR STATUS, PARITY` | STCR sets flags and parity from the stored byte. | STCR status wrong. |
| `9901 TIMER COUNTS DOWN` | The 9901 clock mode decrementer counts down. | Timer missing or frozen. |
| `CKON CKOF LREX HARMLESS` | CKON, CKOF and LREX change no registers or status. | External instructions have side effects or are illegal. |
| `STWP STORES WP` | STWP returns the workspace pointer. | STWP wrong. |

### Page 7: CPU edge cases
| Test on screen | What it does | A FAIL usually means |
|---|---|---|
| `MOV *R1+,R1` | MOV *R1+,R1: the loaded value replaces the stepped pointer. | Increment applied after the store. |
| `MOV R1,*R1+` | MOV R1,*R1+: the source is read before the step. | Stepped value is stored. |
| `A *R1+,R1` | A *R1+,R1 adds to the stepped R1. | Operand order wrong. |
| `RUN JUST-WRITTEN CODE` | Writes an instruction into RAM just ahead of execution and runs it. | Instructions are prefetched or cached. |
| `REGISTERS ARE MEMORY` | Writing >8306 changes R3. | Registers are cached outside memory. |
| `INDEX ADDRESS WRAPS 64K` | @>FFFE(R1) wraps around 64K. | Indexed address not truncated to 16 bits. |
| `MPY >FFFF BY >FFFF` | >FFFF times >FFFF gives >FFFE0001. | MPY is signed or truncated. |
| `DIV BY ZERO OVERFLOWS` | DIV by zero sets OV and changes nothing. | Divide by zero not handled. |
| `DIV LARGEST QUOTIENT` | Largest legal quotient >FFFF with remainder >FFFE. | 32-bit divide overflows internally. |
| `DIV R15 SPILLS PAST WS` | DIV with R15 uses the word after the workspace for the remainder. | Register 16 wraps. |
| `X OF AN X` | X of an X instruction executes the inner target. | Nested X not supported. |
| `OVERLAPPING WORKSPACES` | Workspaces two bytes apart share registers. | Workspaces are copied rather than addressed. |
| `RTWP RESTORES INT MASK` | RTWP restores the interrupt mask from R15. | Mask not restored. |
| `SWPB ODD ADDRESS` | SWPB on an odd address swaps the containing word. | Address not masked. |
| `B *R11+ STEPS R11` | B *R11+ branches and steps R11. | Autoincrement skipped on branch. |

### Page 8: VDP memory and registers
| Test on screen | What it does | A FAIL usually means |
|---|---|---|
| `ALL 16K VRAM, NO ALIASING` | Every one of the 16K VRAM bytes is inverted, checked and restored, then each address line is checked against >0000. Got is the error count. | VRAM missing, smaller than 16K, or aliased. |
| `VRAM ADDRESS WRAPS 16K` | The VRAM address wraps from >3FFF to >0000. | Address does not wrap at 14 bits. |
| `VRAM READ AUTOINCREMENT` | Data reads step the address. | No autoincrement on read. |
| `WRITE FILLS READ BUFFER` | A data write also loads the read-ahead buffer. | Read-ahead buffer not modelled. |
| `STATUS READ RESETS LATCH` | A status read resets the two-byte address latch. | Latch state survives a status read. |
| `DATA READ RESETS LATCH` | A data read resets the latch too. | Latch state survives a data read. |
| `REGISTER NUMBER IS 3 BITS` | Register numbers use 3 bits, so register 9 is register 1. An F18A may differ by design. | Register number not masked. |
| `INT OFF: FLAG, NO LINE` | With interrupts off the frame flag sets but the line stays inactive. | Interrupt raised regardless of register 1. |
| `INT ON WITH FLAG SET` | Enabling interrupts while the flag is set raises the line at once. | Interrupt only generated at the next frame. |

### Page 9: sprites
| Test on screen | What it does | A FAIL usually means |
|---|---|---|
| `HIT: SPRITES OVERLAP` | Two overlapping sprites collide. | Collision detection missing. |
| `NO HIT: ONLY TOUCHING` | Sprites that only touch do not collide. | Bounding box off by one. |
| `NO HIT: BLANK PATTERN` | A blank pattern cannot collide. | Boxes compared, not pixels. |
| `HIT: TRANSPARENT SPRITES` | Transparent (colour 0) sprites still collide. | Transparent sprites skipped. |
| `NO HIT: BOTH OFF LEFT` | Two sprites entirely off the left edge (early clock) give no hit on real hardware. | Off-screen pixels are being compared. |
| `HIT: EARLY CLOCK IS -32` | The early clock bit shifts a sprite 32 pixels left. | Early clock ignored in collisions. |
| `HIT: Y >FF IS TOP LINE` | Y=>FF is the top line, so it overlaps a sprite at Y=3. | No vertical wrap. |
| `NO HIT: AFTER >D0` | Sprites after the >D0 terminator are not processed. | Terminator ignored. |
| `NO HIT: HIDDEN 5TH` | A fifth sprite on a line is not drawn and cannot collide. | No four-per-line limit. |
| `HIT: MAGNIFIED REACHES` | Magnified sprites reach twice as far. | Magnify ignored in collisions. |
| `HIT: 16X16 REACHES` | 16x16 sprites reach 16 pixels. | Size bit ignored in collisions. |
| `NO HIT: SCREEN BLANKED` | A blanked screen reports no collision. | Sprites processed while blanked. |
| `NO HIT: TEXT MODE` | Text mode has no sprites. | Sprites processed in text mode. |
| `SPRITE TABLE REG MASKS` | Unused bits of the sprite table registers are ignored. | Registers 5 and 6 not masked. |

Table base masks that only change what is displayed (such as bitmap mode) cannot be read back by the CPU and are not tested.

### Page 10: speech
| Test on screen | What it does | A FAIL usually means |
|---|---|---|
| `SPEECH ROM BYTE 0 IS >AA` | Reads >AA from speech ROM address 0. All speech tests SKIP if it is not found. | Speech ROM not readable. |
| `ROM ADDRESS STEPS ON` | The ROM address steps after each byte. | No autoincrement. |
| `ROM ADDRESS RELOADS` | Loading the address again returns to the new place. | Address load ignored. |
| `IDLE STATUS AFTER RESET` | After reset the status shows buffer low and empty, not talking. | Status bits wrong. |
| `SPEAK EXTERNAL TALKS` | Speak External with 16 silent bytes starts talking with the buffer not low. | FIFO or talk status not modelled. |
| `TALK ENDS, FIFO EMPTY` | When the data runs out, talking stops with the buffer low and empty. | Speech never ends, or flags wrong. |

### Page 11: odd workspace pointer
| Test on screen | What it does | A FAIL usually means |
|---|---|---|
| `ODD WP: WRITE A REGISTER` | With WP=>83A1 a register write lands at >83A0. Simplest odd-WP step. | WP bit 15 not masked. Later steps are skipped. |
| `ODD WP: READ A REGISTER` | With an odd WP a register read comes from the even address. | Reads not masked. |
| `ODD WP: BLWP` | BLWP to an odd workspace. | Context switch does not mask WP. |
| `ODD WP: RTWP` | RTWP loading an odd WP. | RTWP does not mask WP. |

## Not covered

Cycle timing, visual output (modes, colors, bitmap masks), sound, disk and other peripherals, cartridge GROMs that differ per base, and SAMS pages beyond the first few (size detection).

## Credits

The original 'cputest' opcode tester was written from scratch in assembly by PeteE and has been extended with the help of Claude.AI in 2026 by wavemotion-dave

TI-ACID VERSION 0.6. AI wrangling by Wavemotion. Copyright 2026.
