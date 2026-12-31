* TI99-4A EMULATOR ACID TEST
* (c) 2026 by wavemotion-dave
*
* 128K cartridge: 16 x 8K banks, non-inverted ("8" type)
* Writing to >6000/>6002/>6004/>6006 selects bank 0/1/2/3 ... >601E selects 15
*
* Map of the cartridge, in the order the screens appear
*   screen  1  bank 0   all data opcodes, direct and via X
*   screen  2  bank 1   CPU behaviour, XOP, interrupts
*   screen  3  bank 2   mirrors, quirks, IDLE, SAMS
*   screen  4  bank 3   GROM, 5th sprite, 9901 mask
*   screen  5  bank 5   addressing-mode matrix
*   screen  6  bank 6   CRU and control instructions
*   screen  7  bank 7   CPU edge cases
*   screen  8  bank 8   VDP memory and registers
*   screen  9  bank 9   sprite collisions
*   screen 10  bank 10  speech
*   screen 11  bank 12  9901 timing
*   screen 12  bank 11  odd workspace pointer (may crash)
*   summary    bank 4
*
* READING THIS SOURCE (for emulator authors)
*   1. Find the text shown on screen, e.g. 'RTWP LOADS STATUS'.
*   2. The TEXT label next to it appears in a DATA table with the
*      routine name (e.g. T_RTWP) and the points it costs.
*   3. Read the notes above that routine. R3 = GOT, R4 = EXP.
*   Real hardware is the authority. If real hardware disagrees with
*   this cartridge, the cartridge is wrong: please report it.
*
* Assembler notes (xas99): '!' is an anonymous local label, -! is a
* backward reference, '>' marks hex, ';' starts an inline comment.
*
* Scratchpad use
*   >8300 main workspace      >8320 page 1 patch code, later tallies
*   >8352 TMP scratch words   >835E runner return address
*   >8360 page 1 results / RAM code stubs / matrix buffers
*   >8388 watchdog saves      >8390 pointers and far-call return
*   >83A0 spare workspace (BLWP, XOP)   >83C0 ISR   >83E0 GPL
* VRAM use
*   >0000 screen   >0400 result counters   >0800 font
*   >1000 sprite attributes   >1800 sprite patterns
*
* Test convention: R3 = got, R4 = expected, equal is a PASS.
* See README.md for what each failure means.
*
*
* Build: python3 build.py ~/path-to-tools/xdt99/  (needs xas99.py; runs gen_expected.py first)

VDPWD  EQU  >8C00             ; VDP write data
VDPWA  EQU  >8C02             ; VDP set read/write address
VDPRD  EQU  >8800             ; VDP read data (don't forget NOP after address)
VDPSTA EQU  >8802             ; VDP status
VDPWM  EQU  >4000             ; VDP address write mask
VDPRM  EQU  >8000             ; VDP address register mask

WRKSP  EQU  >8300             ; Workspace memory in fast RAM
R0LB   EQU  WRKSP+1           ; Register low byte address
R9LB   EQU  WRKSP+19          ; Register low byte address

SCRTCH EQU >83E0


RESB   EQU  >8360             ; page 1 results, 40 bytes
TALLY  EQU  >8322             ; 8 categories x (pass, fail, skip)
CATP   EQU  >8390             ; -> current page's tally
BANK4  EQU  >6008
WDCNT  EQU  >8388             ; watchdog
WDR7   EQU  >838A
WDR8   EQU  >838C
WDR9   EQU  >838E
WDBK   EQU  >8392
WDRET  EQU  >8394
BANK5  EQU  >600A
BANK6  EQU  >600C
BANK7  EQU  >600E
BANK8  EQU  >6010
BANK9  EQU  >6012
BANKA  EQU  >6014
VTAL   EQU  >0400             ; live result counters, in VRAM
VDPRD  EQU  >8800
BADF   EQU  >835A             ; summary: counters do not add up
ODDF   EQU  >835A             ; odd-WP page: an earlier step failed
BANKB  EQU  >6016
VLOSS  EQU  VTAL+48           ; points lost, in VRAM
TMCOUNT EQU >8398             ; timing passes (reuses F18 scratch after tests)
TMFAIL  EQU >839A             ; timing failures
TMSKIP  EQU >839C             ; timing skips
WEIGHT EQU  >839C             ; penalty of the running test
LOSSV  EQU  >839E             ; summary copy of VLOSS
BANKC  EQU  >6018
BANK0  EQU  >6000             ; bank select addresses (write)
BANK1  EQU  >6002
BANK2  EQU  >6004
BANK3  EQU  >6006
FARRET EQU  >8396             ; far call return address (scratchpad)
F18FLG EQU  >8398             ; set if an F18A answered
F18RET EQU  >839A             ; page return while the limit is forced

***********************************************************
* SHARED SECTION - identical in every bank.
* The power-up bank is random, so every bank needs the
* header, and code here can switch banks under its own feet.
***********************************************************
       BANK ALL,>6000
*
* NOTES:
* Standard TI cartridge header. The console reads it at >6000 to build
* the menu entry. Because this block is assembled into every bank, the
* menu works no matter which bank the cartridge powers up in.
*
HEADER
       BYTE >AA     ; Standard header
       BYTE >01     ; Version number 1
       BYTE >01     ; Number of programs (optional)
       BYTE >00     ; Reserved (for FG99 this can be G,R,or X)
       DATA >0000   ; Pointer to power-up list
       DATA PRGLST  ; Pointer to program list
       DATA >0000   ; Pointer to DSR list
       DATA >0000   ; Pointer to subprogram list


*----------------------------------------------------------
* Console menu entry.
*----------------------------------------------------------
PRGLST DATA >0000   ; Next program list entry
       DATA BOOT    ; Program address
       STRI 'TI99-4A EMU ACID TEST'
       EVEN


*----------------------------------------------------------
* Entry point from the console menu. Identical in every bank, because
* the power-up bank is random.
*----------------------------------------------------------
BOOT   CLR  @BANK0            ; whichever bank we're in, go to 0
       B    @START

* Call a routine in another bank, then return to bank 0.
*       BL   @FARCAL
*       DATA BANKn,ROUTINE
* Trashes R0,R1,R11. No nesting (one return slot).
*
* NOTES:
* How page switching works: any write to >6000+2n maps bank n. The
* data written does not matter (CLR is used). This routine sits at the
* same address in every bank, so the instruction stream stays valid
* across the switch.
* If your emulator crashes right after a key press, check bank
* selection first: this is a non-inverted "8" style cartridge, with 16
* banks of 8K.
*
FARCAL MOV  *R11+,R0
* (use X#label for the routine, to pass xas99 -X checks)
       MOV  *R11+,R1
       MOV  R11,@FARRET
       CLR  *R0               ; select target bank
       BL   *R1
       CLR  @BANK0            ; back to bank 0
       MOV  @FARRET,R11
       RT

* Print STRI at R9 to screen position R0. Trashes R0,R2,R9
*
* NOTES:
* STRI is an xas99 directive: one length byte, then the characters. R0
* is a screen offset (row*40+column). No font offset is applied:
* character codes are ASCII.
* The routine writes the VDP address as low byte, then high byte with
* >40 set (write mode), then streams bytes to >8C00 and relies on
* address autoincrement.
*
PRMSG  ORI  R0,VDPWM
       MOVB @R0LB,@VDPWA
       MOVB R0,@VDPWA
       MOVB *R9+,R2
       SRL  R2,8
!      MOVB *R9+,@VDPWD
       DEC  R2
       JNE  -!
       RT

* Clear the 40x24 screen. Trashes R0,R2
CLS    LI   R0,VDPWM
       MOVB @R0LB,@VDPWA
       MOVB R0,@VDPWA
       LI   R0,>2000
       LI   R2,960
!      MOVB R0,@VDPWD
       DEC  R2
       JNE  -!
       RT


* ---- test runner: R7 = table, R8 = screen pos, @RUNRET set ----
* Each test returns R3=got, R4=expected (equal = pass).
* Tests may use R0-R6,R9-R15; R7,R8 belong to the runner.
TMP    EQU  >8352             ; scratch words >8352->835D
RUNRET EQU  >835E


*----------------------------------------------------------
* Test runner loop: print the name, call the routine, compare R3 (got)
* with R4 (expected), count, print.
*----------------------------------------------------------
* NOTES:
* TABLE FORMAT, used by every page except the matrix and timing pages.
* Each row is three words:
*   name pointer (26 characters, not length prefixed), routine
*     address, points lost if the test fails.
* A zero name pointer ends the table.
*
* CONTRACT for a test routine: it is entered with BL, returns with RT
* (or B *R9 if it saved R11 there), and leaves R3 = what the machine
* did and R4 = what real hardware does. Only R3 = R4 matters. When
* they differ, both are printed in hex after FAIL, in that order: GOT,
* EXP. That pair is usually the fastest clue to what is wrong.
*
* Some tests put a count or a yes/no flag in R3 rather than a raw
* value. The notes above each test say which.
*
* @WEIGHT is loaded from the table before the call. A few tests
* overwrite it to charge a smaller or larger penalty depending on what
* went wrong.
*----------------------------------------------------------
NEXT   MOV  *R7+,R9           ; name
       JEQ  ENDRUN
       MOV  *R7+,R10          ; routine
       MOV  *R7+,@WEIGHT      ; points lost if it fails
       MOV  R8,R0              ; R8 = screen offset of this row
       BL   @SETPOS
       LI   R2,26
!      MOVB *R9+,@VDPWD
       DEC  R2
       JNE  -!
       CLR  R3                 ; preset so a silent test is visible
       CLR  R4
       BL   *R10               ; run the test
       LI   R9,MSG_PS
       C    R3,R4              ; got = expected?
       JEQ  CNT0
       LI   R9,MSG_FL
       MOV  @WEIGHT,R2         ; fail: add the penalty
       LI   R1,VLOSS
       BL   @ADDV
       MOV  @CATP,R1
       INCT R1                ; count as a fail
       JMP  COUNT
CNT0   MOV  @CATP,R1
COUNT  BL   @BUMP
SHOW   MOV  R8,R0
       AI   R0,26
       BL   @PRMSG             ; print the string at R9
       C    R3,R4
       JEQ  ADV
       LI   R5,VDPWD          ; show got and expected
       MOV  R3,R0
       BL   @PRHEX
       MOV  R4,R0
       BL   @PRHEX
ADV    AI   R8,40
       JMP  NEXT
ENDRUN MOV  @RUNRET,R11
       RT


*----------------------------------------------------------
* A test branches here to be counted and shown as SKIP (hardware not
* present).
*----------------------------------------------------------
* NOTES:
* SKIP means "optional hardware not detected" (SAMS, 32K, speech) or
* "unsafe to run" (XOP vector differs, earlier odd-WP step failed).
* Skips never cost points. If you expected your emulated device to be
* found, look at the detection code of that test.
*----------------------------------------------------------
SKIP   MOV  @CATP,R1
       AI   R1,4
       BL   @BUMP
       LI   R9,MSG_SK
       MOV  R8,R0
       AI   R0,26
       BL   @PRMSG             ; print the string at R9
       JMP  ADV


*----------------------------------------------------------
* Set the VDP write address to screen position R0.
*----------------------------------------------------------
SETPOS ORI  R0,VDPWM
       MOVB @R0LB,@VDPWA
       MOVB R0,@VDPWA
       RT

* BUMP adds 1 (ADDV adds R2) to the VRAM word at R1. Trashes R0-R2
*
* NOTES:
* The result counters live in VRAM, not in scratchpad, so tests are
* free to overwrite scratchpad. Layout from >0400: eight categories of
* three words (pass, fail, skip), then the points lost at >0430
* (VLOSS). Note that this means broken VRAM reads or writes show up as
* a corrupt summary ("?").
*
BUMP   LI   R2,1              ; add 1 ...
ADDV   MOVB @>8303,@VDPWA     ; ... or add R2
       MOVB R1,@VDPWA
       NOP
       MOVB @VDPRD,R0
       NOP
       MOVB @VDPRD,@>8301     ; R0 low byte
       A    R2,R0
       ORI  R1,VDPWM
       MOVB @>8303,@VDPWA
       MOVB R1,@VDPWA
       MOVB R0,@VDPWD
       MOVB @>8301,@VDPWD
       RT

* Make sure a fresh VDP interrupt is pending. R3=1 if seen.
*
* NOTES:
* Waits for the VDP interrupt using the 9901 pin (CRU bit 2, low =
* pending), not by polling VDP status. This matters for emulators:
* reading status clears the flags that several sprite tests want to
* inspect.
* Returns R3=1 if the interrupt was seen, R3=0 on timeout. The
* interrupt is left pending; LIMI is not changed.
* An emulator that does not reflect the VDP interrupt line into CRU
* bit 2 will fail many tests that look unrelated.
*
VWAIT  CLR  R12
       SBZ  0                 ; 9901 interrupt mode
       SBO  2                 ; enable VDP interrupt
       MOVB @VDPSTA,R0        ; clear old flag
       LI   R1,0
       CLR  R3
!      TB   2                 ; low = pending
       JNE  VSEEN
       DEC  R1
       JNE  -!
       RT
VSEEN  INC  R3
       RT

* Point the console interrupt hook at our counter
*
* NOTES:
* The console interrupt routine calls the address stored at >83C4 if
* it is not zero. This builds a two instruction hook in scratchpad
* (INC @TMP+4 / RT), so TMP+4 counts how many VDP interrupts were
* actually taken.
* It depends on a normal console ROM interrupt routine.
*
HOOKON CLR  @TMP+4
       CLR  @>83C2            ; no ISR features disabled
       SB   @>837A,@>837A     ; no sprite motion
       SB   @>83CE,@>83CE     ; no sound list
       LI   R0,>05A0          ; INC @TMP+4
       MOV  R0,@TMP+6
       LI   R0,TMP+4
       MOV  R0,@TMP+8
       LI   R0,>045B          ; RT
       MOV  R0,@TMP+10
       LI   R0,TMP+6
       MOV  R0,@>83C4
       RT

MSG_PS STRI 'PASS'
MSG_FL STRI 'FAIL'
MSG_SK STRI 'SKIP'
       EVEN

* Watchdog for tests that may run away: ~2 s of VDP frames.
* Set R0 = recovery address, R1 = its bank, then BL @WDARM.
* Needs a CPU that is still running and taking interrupts.
*
* NOTES:
* Safety net for tests that may never return (XOP). The user interrupt
* hook counts 120 frames, then abandons the test and jumps to the
* recovery address. It only works while interrupts are still being
* delivered.
*
WDARM  MOV  R0,@WDRET
       MOV  R1,@WDBK
       MOV  R7,@WDR7
       MOV  R8,@WDR8
       MOV  R9,@WDR9
       LI   R0,120             ; frames before giving up
       MOV  R0,@WDCNT
       CLR  @>83C2             ; all console ISR features on
       SB   @>837A,@>837A
       SB   @>83CE,@>83CE
       LI   R0,WDHOOK
       MOV  R0,@>83C4
       CLR  R12
       SBZ  0
       SBO  2
       MOVB @VDPSTA,R0         ; read VDP status (clears flags)
       LIMI 2
       RT
WDOFF  LIMI 0
       CLR  @>83C4             ; no user interrupt hook
       MOVB @VDPSTA,R0         ; read VDP status (clears flags)
       RT
WDHOOK DEC  @WDCNT
       JEQ  !
       RT
!      LWPI >8300
       LIMI 0                  ; interrupts off
       CLR  @>83C4             ; no user interrupt hook
       MOV  @WDR7,R7
       MOV  @WDR8,R8
       MOV  @WDR9,R9
       MOV  @WDBK,R1
       CLR  *R1
       MOV  @WDRET,R0
       B    *R0

*
* NOTES:
* Writes a VDP register. R0 = >8rvv: r is the register number, vv the
* value. The value byte goes to >8C02 first, then the >80+r byte.
*
VREG   SWPB R0                ; R0 = >8r00 + value
       MOVB R0,@VDPWA
       SWPB R0
       MOVB R0,@VDPWA
       RT

* (PRHEX expects R5=VDPWD)

*----------------------------------------------------------
* Print R0 as a space and four hex digits at the current VDP address.
* Needs R5=VDPWD.
*----------------------------------------------------------
PRHEX ; print R0 in hex, modifies R6
       LI R6,>2000
       MOVB R6,*R5

       MOV R0,R6
       SRL R6,4
       ANDI R6,>f00
       CI R6,>a00
       JL !
       AI R6,('A'-'0'->A)*>100
!      AI R6,('0')*>100
       MOVB R6,*R5

       MOV R0,R6
       ANDI R6,>f00
       CI R6,>a00
       JL !
       AI R6,('A'-'0'->A)*>100
!      AI R6,('0')*>100
       MOVB R6,*R5

       MOV R0,R6
       SLA R6,4
       ANDI R6,>f00
       CI R6,>a00
       JL !
       AI R6,('A'-'0'->A)*>100
!      AI R6,('0')*>100
       MOVB R6,*R5

       MOV R0,R6
       SWPB R6
       ANDI R6,>f00
       CI R6,>a00
       JL !
       AI R6,('A'-'0'->A)*>100
!      AI R6,('0')*>100
       MOVB R6,*R5
       
       RT

***********************************************************
* BANK 0 - CPU tests
***********************************************************
       BANK 0


*----------------------------------------------------------
* The six operand values. Page 1 runs each opcode on all 36 pairs.
*----------------------------------------------------------
INPUTS DATA 0,1,>7FFF,>8000,>AAAA,>FFFF
INPUTE


*----------------------------------------------------------
* Cold start: load the font, set text mode, run the page 1 opcode
* tests.
* Original opcode test design and code by the original author; see
* README.
*----------------------------------------------------------
* NOTES:
* Boot sequence: interrupts off, workspace at >8300, copy the
* character set out of console GROM (from GROM address >06B4, 7 bytes
* per character, padded to 8), copy the patchable immediate-operand
* routines to scratchpad, then set text mode.
* If text is garbled from the very first screen, suspect GROM address
* writes or GROM autoincrement.
*----------------------------------------------------------
START  LIMI 0
       LWPI >8300

       ; Set VDP write address to character pattern table starting at space(32)
       LI R0,VDPWM+>800+(32*8)
       MOVB @>8301,@VDPWA
       MOVB R0,@VDPWA

       LI R0,>06B4   ; regular upper case chars in grom
       MOVB R0,@>9C02          ; GROM address port
       SWPB R0
       MOVB R0,@>9C02          ; GROM address port
       LI R2,(96-32)
       LI R3,>9800  ; grom read data port
       LI R4,VDPWD  ; vdp write data port
!      MOVB *R3,*R4
       MOVB *R3,*R4
       MOVB *R3,*R4
       MOVB *R3,*R4
       MOVB *R3,*R4
       MOVB *R3,*R4
       MOVB *R3,*R4
       CLR *R4
       DEC R2
       JNE -!
       
       ; Copy self-modifying code to fast RAM
       LI R0,XO8320
       LI R1,>8320
       LI R2,(F_END-F_START)/2
!      MOV *R0+,*R1+
       DEC R2
       JNE -!


       LI R0,>01F0 + VDPRM  ; Set reg 1 to F0 (text mode)
       MOVB @>8301,@VDPWA
       MOVB R0,@VDPWA

       LI R0,>07F4 + VDPRM  ; Set reg 7 to F4 (white on blue)
       MOVB @>8301,@VDPWA
       MOVB R0,@VDPWA

       LI R0,VDPWM      ; Set VDP write address to zero for screen drawing
       MOVB @>8301,@VDPWA
       MOVB R0,@VDPWA

       LI R0,>2000      ; clear the 40x24 screen
       LI R2,960
!      MOVB R0,@VDPWD
       DEC R2
       JNE -!

       MOVB @>8301,@VDPWA   ; back to screen address zero (R0LB is 0)
       LI R0,VDPWM
       MOVB R0,@VDPWA

;       LI R5,MEMD2
;       LI R7,MEMDMP
;       BL @DAN2DC    ; decompress verify data
       
;       LI R9,MSG_32
;       C @MEMDMP+2,@MEMCHK
;       JNE PRIMSG


       ;LI R15,>A000  ; 32K high mem
       LI R9,MEMDMP  ; computed expected results
       LI R10,FUNCS
       LI R8,8            ; max failure detail lines
       LI R0,RESB         ; one result byte per opcode
!      CLR *R0+
       CI R0,RESB+40
       JNE -!
       LI R0,14*40        ; failure details start at row 14
       ORI R0,VDPWM
       MOVB @R0LB,@VDPWA
       MOVB R0,@VDPWA
       CLR R12

; test function in R7

*----------------------------------------------------------
* Page 1 main loop. Each vector runs twice with different starting
* flags, so flags an
* instruction should not touch are checked too. R9 walks expected.dat.
*----------------------------------------------------------
* NOTES:
* PAGE 1: every data opcode against 36 operand pairs, each pair run
* twice.
*   run 1 starts with L> A> C OV OP set and EQ clear
*   run 2 starts with only EQ set
* Running twice catches emulators that compute a flag an instruction
* should leave alone, or fail to clear one it should update.
* Register use inside the test routines: R0 = first operand, R1 =
* second operand / result, R12 = instruction for the X form.
* The expected table stores a result word and a flags word per pair.
* Flags are packed as: high byte = status from the run preset to EQ,
* low byte = status from the other run, both masked to the six flag
* bits (>FC).
*----------------------------------------------------------
TEST
       CI R10,XFUNCS
       JNE !
       LI R9,MEMDMP    ; X instructions use the same results data
!
       MOV *R10+,R7    ; load the instruction code address
       JEQ DONE

       LI R13,INPUTS
TEST2  LI R14,INPUTS
TEST3  MOV *R13,R0   ; get first operand
       MOV *R14,R1  ; get second operand
       
       CI R7,F_START   ; first immedate func in fast ram
       JL !     ; not an immediate
       MOV R0,@2(R7)   ; patch immediate
!
       MOV @XDELTA(R10),R12 ; This is only used by X instruction
       ; R12 points to the "real" instruction to be executed by X

       LI R2,>A000
       AB R2,R2   ; set status LGT AGT C OV P

       BL *R7     ; test the instruction
       STST R5    ; get status flags

       MOV *R13,R0   ; get first operand
       MOV *R14+,R1  ; get second operand

       CLR R2
       AB R2,R2   ; set status EQ

       BL *R7     ; test the instruction
       STST R3    ; get status flags
       MOVB R5,@>8307   ; R5 -> R3LB
       ANDI R3,>FCFC

       ;MOV R1,*R15+
       ;MOV R3,*R15+

       MOV *R9+,R2  ; get expected result
       MOV *R9+,R4  ; get expected flags

       C R1,R2    ; compare results
       JEQ !
       B @FAIL
!
       C R3,R4    ; compare status flags
       JEQ !
       B @FAIL
!

RESUME
       CI R14,INPUTE
       JNE TEST3
       INCT R13
       CI R13,INPUTE
       JNE TEST2
       JMP TEST


*----------------------------------------------------------
* Draw the 40-opcode grid from the result bytes at RESB.
*----------------------------------------------------------
* NOTES:
* Grid legend: OK = both forms pass, XN = the instruction passes
* directly but fails when executed through X, NO! = the direct form
* fails.
*----------------------------------------------------------
DONE   CLR R0
       LI R9,MSG_P1
       BL @PRMSG               ; print the string at R9
       CLR R7             ; opcode number
GCELL  MOV R7,R0          ; row = 2 + n/4, column = (n mod 4)*10
       SRL R0,2
       LI R1,40
       MPY R1,R0
       MOV R7,R2
       ANDI R2,3
       LI R3,10
       MPY R3,R2
       A R3,R1
       AI R1,2*40+VDPWM
       MOVB @>8303,@VDPWA ; R1 low byte
       MOVB R1,@VDPWA
       MOV R7,R9
       SLA R9,2
       AI R9,NAMES
       LI R2,4
!      MOVB *R9+,@VDPWD
       DEC R2
       JNE -!
       LI R9,MSG_OKS
       MOVB @RESB(R7),R0
       JEQ !
       LI R9,MSG_XN
       CI R0,>0100
       JEQ !
       LI R9,MSG_NO
!      LI R2,4
!      MOVB *R9+,@VDPWD
       DEC R2
       JNE -!
       INC R7
       CI R7,40
       JNE GCELL
       LI R0,13*40
       LI R9,MSG_LEG
       BL @PRMSG               ; print the string at R9

       BL @TALLY1


*----------------------------------------------------------
* Page sequence. Each page lives in its own bank and returns here.
*----------------------------------------------------------
DONE2  BL @PROMPT
       BL @FARCAL         ; page 2
       DATA BANK1,X#SUITE1
       BL @PROMPT              ; wait for a key
       BL @FARCAL         ; page 3
       DATA BANK2,X#SUITE2
       BL @PROMPT              ; wait for a key
       BL @FARCAL         ; page 4
       DATA BANK3,X#SUITE3
       BL @PROMPT              ; wait for a key
       BL @FARCAL         ; page 5
       DATA BANK5,X#MATRIX
       BL @PROMPT              ; wait for a key
       BL @FARCAL         ; page 6
       DATA BANK6,X#SUITE6
       BL @PROMPT              ; wait for a key
       BL @FARCAL
       DATA BANK7,X#SUITE7
       BL @PROMPT              ; wait for a key
       BL @FARCAL
       DATA BANK8,X#SUITE8
       BL @PROMPT              ; wait for a key
       BL @FARCAL
       DATA BANK9,X#SUITE9
       BL @PROMPT              ; wait for a key
       BL @FARCAL
       DATA BANKA,X#SUITE10
       BL @PROMPT              ; wait for a key
       BL @FARCAL         ; 9901 timing (scored)
       DATA BANKC,X#TIMING
       BL @PROMPT              ; wait for a key
       BL @FARCAL         ; odd WP, last because it can crash
       DATA BANKB,X#SUITEB
       BL @PROMPT              ; wait for a key
       BL @FARCAL         ; summary
       DATA BANK4,X#SUMM
       JMP $


*----------------------------------------------------------
* Record the failing opcode, then print: name, operand 1, operand 2,
* result,
* expected result, flags, expected flags (flags: high byte = EQ-preset
* run).
*----------------------------------------------------------
* NOTES:
* Reading a page 1 failure line:
*   name, operand 1, operand 2, result, expected result, flags,
*     expected flags
* A name prefixed with X means it failed when run through the X
* instruction. If the results match but the flags differ, compare the
* two flag words byte by byte: each byte is one of the two runs
* described above.
* Only the first 8 failures are printed; all of them are still scored.
*----------------------------------------------------------
FAIL   ; R0=operand1 R1=result R2=exp result R3=flags R4=exp flags
       MOV R10,R11        ; note which opcode failed
       LI R5,>0200        ; direct form
       CI R11,XFUNCS
       JLE !
       AI R11,FUNCS-XFUNCS
       LI R5,>0100        ; X form
!      AI R11,-FUNCS-2
       SRL R11,1
       SOCB R5,@RESB(R11)      ; >02 = direct failed, >01 = X failed
       MOV R8,R8
       JNE !       ; don't print if counter is zero
       B @RESUME
!
       DEC R8

       MOV R10,R11
       CI R11,XFUNCS
       JLE !
       MOVB @XNAME,@VDPWD
       MOVB @XNAME+1,@VDPWD
       AI R11,FUNCS-XFUNCS
!      AI R11,-FUNCS-2
       SLA R11,1
       AI R11,NAMES
FAIL2
       LI R5,VDPWD
       MOVB *R11+,*R5
       MOVB *R11+,*R5
       MOVB *R11+,*R5
       MOVB *R11+,*R5

       BL @PRHEX  ; input 1
       
       DECT R14
       MOV *R14+,R0
       BL @PRHEX  ; input 2
       
       MOV R1,R0
       BL @PRHEX  ; result
       
       MOV R2,R0
       BL @PRHEX  ; expected result

       LI R6,>2000
       MOVB R6,*R5

       MOV R3,R0
       BL @PRHEX  ; flags

       MOV R4,R0
       BL @PRHEX  ; expected flags

       LI R6,>2000
       MOVB R6,*R5
       MOVB R6,*R5
       MOVB R6,*R5
       CI R10,XFUNCS
       JLE !
       B @RESUME
!
       MOVB R6,*R5
       MOVB R6,*R5

       B @RESUME


*----------------------------------------------------------
* Pointers to one tiny subroutine per opcode (direct form).
*----------------------------------------------------------
FUNCS  DATA F_A, F_AB, F_ABS, F_AI, F_ANDI, F_C, F_CB, F_CI, F_COC, F_CLR, F_CZC
       DATA F_DEC, F_DECT, F_DIV, F_INC, F_INCT, F_INV, F_LI, F_MOV, F_MOVB, F_MPY, F_NEG
       DATA F_ORI, F_S, F_SB, F_SETO, F_SLA, F_SLA0, F_SOC, F_SOCB, F_SRA, F_SRA0, F_SRC
       DATA F_SRC0, F_SRL, F_SRL0, F_SWPB, F_SZC, F_SZCB, F_XOR

*----------------------------------------------------------
* The same list run through the X instruction.
*----------------------------------------------------------
XFUNCS DATA F_X, F_X, F_X, F_XI, F_XI, F_X, F_X, F_XI, F_X, F_X, F_X
       DATA F_X, F_X, F_X, F_X, F_X, F_X, F_XI, F_X, F_X, F_X, F_X
       DATA F_XI, F_X, F_X, F_X, F_X, F_X, F_X, F_X, F_X, F_X, F_X
       DATA F_X, F_X, F_X, F_X, F_X, F_X, F_X
       DATA 0 ; terminator
XDELTA EQU FUNCS-XFUNCS-2


*----------------------------------------------------------
* Four characters per opcode, same order as FUNCS.
*----------------------------------------------------------
NAMES  TEXT "A   AB  ABS AI  ANDIC   CB  CI  COC CLR CZC DEC DECTDIV INC INCTINV LI  MOV MOVB"
       TEXT "MPY NEG ORI S   SB  SETOSLA SLA0SOC SOCBSRA SRA0SRC SRC0SRL SRL0SWPBSZC SZCBXOR "
XNAME  TEXT "X "
       EVEN


*----------------------------------------------------------
* One subroutine per opcode under test: the instruction and a return.
*----------------------------------------------------------
F_A    A  R0,R1
       RT
F_AB   AB R0,R1
       RT
F_ABS  ABS R1
       RT
F_C    C  R0,R1
       RT
F_CB   CB R0,R1
       RT
F_COC  COC R0,R1
       RT
F_CLR  CLR R1
       RT
F_CZC  CZC R0,R1
       RT
F_DEC  DEC R1
       RT
F_DECT DECT R1
       RT
F_DIV  DIV R1,R0
       RT
F_INC  INC R1
       RT
F_INCT INCT R1
       RT
F_INV  INV R1
       RT
F_MOV  MOV R0,R1
       RT
F_MOVB MOVB R0,R1
       RT
F_MPY  MPY R1,R0
       RT
F_NEG  NEG R1
       RT
F_S    S R0,R1
       RT
F_SB   SB R0,R1
       RT
F_SETO SETO R1
       RT
F_SLA  SLA R1,1
       RT
F_SLA0 SLA R1,0
       RT
F_SOC  SOC R0,R1
       RT
F_SOCB SOCB R0,R1
       RT
F_SRA  SRA R1,1
       RT
F_SRA0 SRA R1,0
       RT
F_SRC  SRC R1,1
       RT
F_SRC0 SRC R1,0
       RT
F_SRL  SRL R1,1
       RT
F_SRL0 SRL R1,0
       RT
F_SWPB SWPB R1
       RT
F_SZC  SZC R0,R1
       RT
F_SZCB SZCB R0,R1
       RT
F_XOR  XOR R0,R1
       RT

*----------------------------------------------------------
* X form: R12 points at the real instruction.
*----------------------------------------------------------
F_X    X *R12
       RT


       

*----------------------------------------------------------
* Expected results, computed by gen_expected.py from the CPU's
* documented rules.
*----------------------------------------------------------
MEMDMP BCOPY "expected.dat"  ; made by gen_expected.py
;       COPY "dan2.asm"
;MEMDMP EQU >2000
;MEMD2  BCOPY "99test3.d2"
;MEMCHK DATA >2024   ; 2nd word in 99test3.dat to see if 32K is present

* Wait for all keys up, then any key down. Trashes R0,R1,R2,R12

*----------------------------------------------------------
* Wait for release, then a press. Resets the 9901 first, since tests
* (or external
* instructions on real hardware) may leave pins or modes changed.
* Gives up on a stuck key.
*----------------------------------------------------------
* NOTES:
* Keyboard is read straight from the 9901, bypassing the console KSCAN
* routine. An emulator that only maps keys for KSCAN, or does not
* decode column selects on CRU bits 18-20, will appear to hang here.
*----------------------------------------------------------
ANYKEY MOV  R11,R0
* A test may leave the 9901 in any state (external instructions
* pulse the CRU clock on real hardware), so reset it first.
       CLR  R12
       SBO  0
       SBZ  15                ; all I/O pins back to inputs
       SBZ  0
       LI   R12,>0006
       CLR  R1
       LDCR R1,12             ; keyboard interrupt masks off
       CLR  R12
       SBO  21                ; release alpha lock line
       LI   R5,>2000          ; give up on a stuck key after a while
!      BL   @KEYS
       JNE  !
       DEC  R5
       JNE  -!
!      BL   @KEYS             ; wait for the press ...
       JNE  -!
       CLR  R5                ; ... then for the release
!      BL   @KEYS
       JNE  !
       DEC  R5
       JNE  -!
!      B    *R0

*----------------------------------------------------------
* Scan keyboard columns 0-5. Returns EQ set if any key is down.
*----------------------------------------------------------
KEYS   CLR  R1                ; column 0..5
!      LI   R12,>0024
       LDCR R1,3
       LI   R12,>0006
       SETO R2
       STCR R2,8
       CI   R2,>FFFF
       JNE  KEYDN
       AI   R1,>0100
       CI   R1,>0600
       JNE  -!
       LI   R2,1              ; nothing: clear EQ
       CI   R2,0
       RT
KEYDN  C    R2,R2             ; set EQ
       RT

* Show the prompt and wait

*----------------------------------------------------------
* Show the prompt, wait for a key, then rebuild the video setup.
*----------------------------------------------------------
PROMPT MOV  R11,R10
       LI   R0,23*40
       LI   R9,MSG_KEY
       BL   @PRMSG             ; print the string at R9
       BL   @ANYKEY
       BL   @VDPINIT
       B    *R10


*----------------------------------------------------------
* Restore text mode, colours and font, so a test that wrecks video
* cannot spoil later pages.
*----------------------------------------------------------
* NOTES:
* Called between pages: registers 0, 1, 2, 4 and 7 are rewritten and
* the font is reloaded, so a test that damages video cannot make later
* pages unreadable.
*----------------------------------------------------------
VDPINIT MOV R11,R5
       LI   R0,>8000
       BL   @VREG              ; write VDP register
       LI   R0,>81F0
       BL   @VREG              ; write VDP register
       LI   R0,>8200
       BL   @VREG              ; write VDP register
       LI   R0,>8401
       BL   @VREG              ; write VDP register
       LI   R0,>87F4
       BL   @VREG              ; write VDP register
       CLR  R0                 ; font at >0900 (from space)
       MOVB R0,@VDPWA
       LI   R0,>4900
       MOVB R0,@VDPWA
       LI   R0,>06B4
       MOVB R0,@>9C02          ; GROM address port
       SWPB R0
       MOVB R0,@>9C02          ; GROM address port
       LI   R2,64
VFONT  LI   R3,7
!      MOVB @>9800,@VDPWD
       DEC  R3
       JNE  -!
       CLR  R0
       MOVB R0,@VDPWD
       DEC  R2
       JNE  VFONT
       B    *R5

* Tally page 1

*----------------------------------------------------------
* Count page 1 results (an opcode passes only if both forms passed)
* and
* initialise all the VRAM counters.
*----------------------------------------------------------
TALLY1 MOV  R11,R10          ; PUTW calls below use R11
       CLR  R5                ; opcodes passed
       CLR  R8                ; points lost / 10
       CLR  R7
TCNT   MOVB @RESB(R7),R0
       JNE  TBAD
       INC  R5
       JMP  !
TBAD   MOVB @OPW(R7),R2
       SRL  R2,8
       A    R2,R8
!      INC  R7
       CI   R7,40
       JNE  TCNT
       LI   R6,40
       S    R5,R6             ; failed
       CLR  R0                ; write address >0400
       MOVB R0,@VDPWA
       LI   R0,>4400
       MOVB R0,@VDPWA
       MOV  R5,R0
       BL   @PUTW
       MOV  R6,R0
       BL   @PUTW
       LI   R7,22             ; clear the other counters
!      CLR  R0
       BL   @PUTW
       DEC  R7
       JNE  -!
       LI   R0,10
       MPY  R8,R0             ; R1 = points lost so far
       MOV  R1,R0
       BL   @PUTW             ; lands at VLOSS
       B    *R10
* penalty / 10 for each opcode, FUNCS order
OPW    BYTE 20,20,10,20,20,20,20,20,10,20,10,20,20,10,20,20,10,20,20,20
       BYTE 10,10,20,20,20,10,20,10,10,10,20,10,10,10,20,10,10,10,10,10
       EVEN
PUTW   MOVB R0,@VDPWD
       SWPB R0
       MOVB R0,@VDPWD
       RT

MSG_P1 STRI "OPCODE TESTS - DIRECT AND VIA X"
MSG_LEG STRI "OK=PASS  NO!=FAIL  XN=ONLY X FORM FAILS"
MSG_OKS TEXT " OK "
MSG_XN TEXT " XN "
MSG_NO TEXT " NO!"
MSG_KEY STRI "PRESS ANY KEY FOR NEXT PAGE"
       EVEN



*----------------------------------------------------------
* Immediate-operand instructions run from scratchpad so their operand
* can be patched.
*----------------------------------------------------------
XO8320
       XORG >8320
F_START
F_AI
       AI R1,0
       RT
F_ANDI
       ANDI R1,0
       RT
F_CI
       CI R1,0
       RT
F_LI
       LI R1,0
       RT
F_ORI
       ORI R1,0
       RT
F_XI   X *R12
       DATA 0
       RT

F_END

***********************************************************
* BANK 1 - more CPU tests
* Each test returns R3=got, R4=expected (equal = pass).
* Tests may use R0-R6,R9-R15; R7,R8 belong to the runner.
***********************************************************
       BANK 1


*----------------------------------------------------------
* Page 2: CPU behaviour.
*----------------------------------------------------------
SUITE1 MOV  R11,@RUNRET
       LI   R0,VTAL+6
       MOV  R0,@CATP
       CLR  @>83C4             ; no stray user interrupt hook
       CLR  @>83C2             ; all console ISR features on
       BL   @CLS               ; clear the screen
       CLR  R0
       LI   R9,MSG_T2
       BL   @PRMSG             ; print the string at R9
       LI   R7,TABLE
       LI   R8,80              ; blank line under the title
       B    @NEXT              ; run this page's test table
* ---- addressing order ----

*----------------------------------------------------------
* MOV *R0+,*R0+ SRC ORDER
* MOV *R0+,*R0+ with R0=>8300. The source address is taken and R0
* stepped before the destination address is formed, so >8302 lands at
* >8302 and R0 ends at >8304.
* If it fails: Source and destination operands are resolved in the
* wrong order, or the autoincrement is applied late.
*----------------------------------------------------------
* NOTES:
* Hardware order for a two-operand instruction: resolve the source
* address, apply its autoincrement, read the source, THEN resolve the
* destination using the updated register.
* R3 = the value loaded into R1 (or R0 if the value was right), R4 =
* what it should be.
*----------------------------------------------------------
T_TS   LI   R0,>8300
       MOV  *R0+,*R0+          ; R1 gets >8302, R0 ends >8304
       MOV  R1,R3
       LI   R4,>8302
       C    R1,R4              ; first check the loaded value
       JNE  !
       MOV  R0,R3
       LI   R4,>8304
!      RT


*----------------------------------------------------------
* A R0,*R1+ DEST ORDER
* A R0,*R1+ . The destination value is read before R1 steps, and the
* step is seen afterwards.
* If it fails: The read-modify-write uses the stepped pointer, or R1
* is stepped twice (once for read, once for write).
*----------------------------------------------------------
* NOTES:
* For *R+ as a destination the CPU does read, modify, write at ONE
* address and increments the register once. R3 = final R1. The
* expected value is the original >1234 plus the word at >8302 as it
* stood (>8304).
*----------------------------------------------------------
T_TD   LI   R0,>1234
       LI   R1,>8302
       A    R0,*R1+
       MOV  R1,R3
       LI   R4,>1234+>8304
       RT

* ---- subroutines and context switches ----

*----------------------------------------------------------
* BL SAVES RETURN IN R11
* BL must leave the address of the following instruction in R11.
* If it fails: Wrong return address from BL.
*----------------------------------------------------------
* NOTES:
* R3 = what BL left in R11, R4 = address of the instruction after the
* BL.
*----------------------------------------------------------
T_BL   MOV  R11,R9
       BL   @BLSUB
BLHERE LI   R4,BLHERE
       B    *R9
BLSUB  MOV  R11,R3
       RT


*----------------------------------------------------------
* BLWP SAVES WP PC ST
* BLWP stores the caller's WP, PC and ST in the new R13, R14 and R15.
* If it fails: Context switch saves the wrong values.
*----------------------------------------------------------
* NOTES:
* The vector at VEC is new WP (>83A0) then new PC. The subroutine
* checks R13 = old WP, R14 = return address, and that the interrupt
* mask saved in R15 is 0. R3 = 1 only if all three were right.
*----------------------------------------------------------
T_BLWP BLWP @VEC              ; context switch through the vector
BWHERE MOV  @TMP,R3           ; 1 = all three were right
       LI   R4,1
       RT
VEC    DATA >83A0,SUB
SUB    CLR  @TMP
       CI   R13,>8300
       JNE  !
       CI   R14,BWHERE
       JNE  !
       MOV  R15,R0
       ANDI R0,>000F          ; mask was 0
       JNE  !
       INC  @TMP
!      RTWP


*----------------------------------------------------------
* RTWP LOADS STATUS
* RTWP loads WP, PC and ST from R13-R15.
* Loads all six status flags with the interrupt mask at 0.
* If it fails: ST is not fully restored from R15.
* Penalty: 100 if only OP is wrong, else the table's 1000.
*----------------------------------------------------------
* NOTES:
* R3 = status read back after RTWP, masked to the flags and interrupt
* mask. Many other tests (the jump test and the addressing matrix)
* rely on RTWP to force a status value, so fix this first if it fails.
*----------------------------------------------------------
T_RTWP LI   R13,>8300         ; WP to return to (same as now)
       LI   R14,RT1           ; PC to return to
       LI   R15,>FC00         ; L> A> EQ C OV OP
       RTWP
RT1    STST R3
       ANDI R3,>FC0F
       LI   R4,>FC00
       MOV  R3,R0
       XOR  R4,R0             ; 1 = this bit was wrong
       CI   R0,>0400          ; only OP?
       JNE  !
       LI   R0,100
       MOV  R0,@WEIGHT        ; replaces the table's penalty
!      RT

* ---- jumps: RTWP forces each status, then try every jump ----

*----------------------------------------------------------
* ALL JUMPS VS ALL STATUS
* Forces all 64 combinations of the six status flags with RTWP and
* tries all 13 jumps against each. Got/expected is a bit mask of jumps
* taken for the first bad status.
* Penalty is per jump that is wrong in any status (see JWGT): 250 for
* JMP, JEQ, JNE and JLT, 100 for each of the other nine.
* If it fails: One or more jump conditions are wrong. JH, JL, JHE and
* JLE (logical compares) and JGT, JLT (arithmetic) are the usual
* culprits.
*----------------------------------------------------------
* NOTES:
* The rules (L> = logical greater, A> = arithmetic greater):
*   JMP always        JEQ EQ=1          JNE EQ=0
*   JGT A>=1          JLT A>=0 and EQ=0
*   JH  L>=1 and EQ=0     JL  L>=0 and EQ=0
*   JHE L>=1 or EQ=1      JLE L>=0 or EQ=1
*   JOC C=1           JNC C=0
*   JNO OV=0          JOP OP=1
*
* A common mistake is to drop the EQ term from JH or JLE. A normal
* compare never sets L> and EQ together, but COC, CZC and TB change
* only EQ, so both can be set in real programs.
*
* Reading GOT / EXP: bit values are JMP >0001, JLT >0002, JLE >0004,
* JEQ >0008, JHE >0010, JGT >0020, JNE >0040, JNC >0080, JOC >0100,
* JNO >0200, JL >0400, JH >0800, JOP >1000. GOT XOR EXP is the set of
* jumps that are wrong.
*----------------------------------------------------------
T_JMP  MOV  R11,R9
       CLR  R6                ; status value
       CLR  R0                ; jumps wrong in any status
JSTAT  CLR  R1                ; bit mask of jumps taken
       LI   R2,1              ; current bit
       LI   R10,JTAB
JONE   LI   R13,>8300
       MOV  *R10+,R14
       MOV  R6,R15             ; status to load
       RTWP                    ; load ST and go to the stub
JYES   SOC  R2,R1
JNOT   SLA  R2,1
       CI   R10,JTABE
       JNE  JONE
       MOV  R6,R3
       SRL  R3,9              ; index into expected table
       MOV  @JEXP(R3),R4
       MOV  R1,R3
       XOR  R4,R3             ; 1 = this jump was wrong
       JEQ  JNXT
       MOV  R0,R0
       JNE  !                 ; only the first bad status is shown
       MOV  R1,R5
       MOV  R4,R12
!      SOC  R3,R0
JNXT   AI   R6,>0400
       JNE  JSTAT
       CLR  R3                ; all right: got = expected
       CLR  R4
       MOV  R0,R0
       JEQ  JDONE
       CLR  R1                ; add up the penalties
       LI   R2,1              ; R2 walks one bit per jump
       LI   R10,JWGT
JSUM   COC  R2,R0             ; was this jump ever wrong?
       JNE  !
       A    *R10,R1
!      INCT R10
       SLA  R2,1
       CI   R10,JWGTE
       JNE  JSUM
       MOV  R1,@WEIGHT        ; replaces the table's penalty
       MOV  R5,R3
       MOV  R12,R4
JDONE  B    *R9
* points per jump, same order as JTAB
JWGT   DATA 250,250,100,250,100,100,250     ; JMP JLT JLE JEQ JHE JGT JNE
       DATA 100,100,100,100,100,100         ; JNC JOC JNO JL JH JOP
JWGTE
JTAB   DATA S_JMP,S_JLT,S_JLE,S_JEQ,S_JHE,S_JGT,S_JNE
       DATA S_JNC,S_JOC,S_JNO,S_JL,S_JH,S_JOP
JTABE
S_JMP  JMP  !
       B    @JNOT
!      B    @JYES
S_JLT  JLT  !
       B    @JNOT
!      B    @JYES
S_JLE  JLE  !
       B    @JNOT
!      B    @JYES
S_JEQ  JEQ  !
       B    @JNOT
!      B    @JYES
S_JHE  JHE  !
       B    @JNOT
!      B    @JYES
S_JGT  JGT  !
       B    @JNOT
!      B    @JYES
S_JNE  JNE  !
       B    @JNOT
!      B    @JYES
S_JNC  JNC  !
       B    @JNOT
!      B    @JYES
S_JOC  JOC  !
       B    @JNOT
!      B    @JYES
S_JNO  JNO  !
       B    @JNOT
!      B    @JYES
S_JL   JL   !
       B    @JNOT
!      B    @JYES
S_JH   JH   !
       B    @JNOT
!      B    @JYES
S_JOP  JOP  !
       B    @JNOT
!      B    @JYES
JEXP
       DATA >06C7,>16C7,>04C7,>14C7,>0747,>1747,>0547,>1547
       DATA >029D,>129D,>009D,>109D,>031D,>131D,>011D,>111D
       DATA >06E5,>16E5,>04E5,>14E5,>0765,>1765,>0565,>1565
       DATA >02BD,>12BD,>00BD,>10BD,>033D,>133D,>013D,>113D
       DATA >0AD3,>1AD3,>08D3,>18D3,>0B53,>1B53,>0953,>1953
       DATA >029D,>129D,>009D,>109D,>031D,>131D,>011D,>111D
       DATA >0AF1,>1AF1,>08F1,>18F1,>0B71,>1B71,>0971,>1971
       DATA >02BD,>12BD,>00BD,>10BD,>033D,>133D,>013D,>113D

* ---- arithmetic and shifts ----

*----------------------------------------------------------
* DIV OVERFLOW, NO CHANGE
* DIV where the divisor is not greater than the high word must set OV
* and leave the dividend alone.
* If it fails: Overflow case still writes a quotient, or OV is not
* set.
*----------------------------------------------------------
* NOTES:
* DIV overflows when divisor <= high word of the dividend. Then OV is
* set and BOTH dividend registers stay as they were. R3 = >1234 when
* correct.
*----------------------------------------------------------
T_DIV  LI   R1,5              ; divisor <= high word: overflow
       LI   R2,5
       LI   R3,>1234
       DIV  R1,R2             ; must overflow
       JNO  !
       CI   R2,5
       JNE  !
       LI   R4,>1234
       RT
!      LI   R4,1
       CLR  R3
       RT


*----------------------------------------------------------
* MPY R15 SPILLS PAST WS
* MPY with destination R15 puts the low word in the memory word after
* the workspace.
* If it fails: Emulator wraps register 16 back to R0 or drops the
* word.
*----------------------------------------------------------
* NOTES:
* The 32 bit product goes to Rn and Rn+1. There is no register 16: for
* R15 the second word is simply the next memory word after the
* workspace (WP+32).
*----------------------------------------------------------
T_MPY  CLR  @>8320
       LI   R15,>1234
       LI   R1,>0100          ; product >00123400
       MPY  R1,R15            ; product high in R15, low after it
       MOV  @>8320,R3         ; low word lands after R15
       CI   R15,>0012
       JNE  !
       LI   R4,>3400
       RT
!      MOV  R15,R3
       LI   R4,>0012
       RT


*----------------------------------------------------------
* SHIFT COUNT FROM R0
* Shift count 0 takes the count from R0, low 4 bits only.
* If it fails: More than 4 bits of R0 are used.
*----------------------------------------------------------
* NOTES:
* A shift count field of 0 means: take the count from the low nibble
* of R0. Here R0 = >0014, so the shift is 4.
*----------------------------------------------------------
T_SHR0 LI   R0,>0014          ; only low 4 bits count: 4
       LI   R3,>0123
       SLA  R3,0
       LI   R4,>1230
       RT


*----------------------------------------------------------
* SHIFT R0=16 MEANS 16
* A count of 0 in the low nibble of R0 means shift 16 places.
* If it fails: R0 low nibble 0 is treated as no shift.
*----------------------------------------------------------
* NOTES:
* If that nibble is 0 as well, the shift is 16 places. SRL by 16
* leaves zero.
*----------------------------------------------------------
T_SH16 LI   R0,>0010          ; low nibble 0 = shift 16
       LI   R3,>FFFF
       SRL  R3,0
       CLR  R4
       RT


*----------------------------------------------------------
* SLA SETS OVERFLOW
* SLA sets OV if the sign bit changes during the shift.
* If it fails: SLA does not track overflow.
*----------------------------------------------------------
* NOTES:
* OV is set if the most significant bit changes at ANY step of the
* shift, not only if it differs at the end.
*----------------------------------------------------------
T_SLAOV LI  R1,>4000
       SLA  R1,1
       STST R3
       ANDI R3,>0800
       LI   R4,>0800
       RT

* ---- bytes and words ----

*----------------------------------------------------------
* WORD AT ODD ADDRESS
* Word access to an odd address ignores address bit 15.
* If it fails: Unaligned word access is performed instead of being
* masked.
*----------------------------------------------------------
* NOTES:
* The TMS9900 has 15 address lines for words: A15 does not exist for
* word access, so an odd address accesses the containing even word.
*----------------------------------------------------------
T_ODD  LI   R0,>CAFE
       MOV  R0,@TMP+1         ; A15 ignored for words
       MOV  @TMP,R3
       LI   R4,>CAFE
       RT


*----------------------------------------------------------
* AUTOINC BYTE 1 WORD 2
* *R+ steps by 1 for byte operations and 2 for word operations.
* If it fails: Wrong autoincrement size.
*----------------------------------------------------------
* NOTES:
* R3 = final pointer. It starts at TMP, steps 1 for the byte read and
* 2 for the word read.
*----------------------------------------------------------
T_INC  LI   R1,TMP
       MOVB *R1+,R0
       MOV  *R1+,R0
       MOV  R1,R3
       LI   R4,TMP+3
       RT


*----------------------------------------------------------
* MOVB KEEPS OTHER BYTE
* MOVB to an odd address changes only that byte.
* If it fails: Byte writes disturb the other half of the word.
*----------------------------------------------------------
* NOTES:
* The CPU always moves 16 bits on the bus. A byte write is a read of
* the word, replacement of one byte, and a write back.
*----------------------------------------------------------
T_MOVB LI   R0,>1234
       MOV  R0,@TMP
       LI   R0,>ABCD
       MOVB R0,@TMP+1
       MOV  @TMP,R3
       LI   R4,>12AB
       RT


*----------------------------------------------------------
* SCRATCHPAD MIRRORS
* The 256-byte scratchpad appears at >8000, >8100, >8200 and >8300.
* If it fails: Scratchpad mirrors are not decoded.
*----------------------------------------------------------
* NOTES:
* The 256 bytes of console RAM are partially decoded and repeat four
* times between >8000 and >83FF.
*----------------------------------------------------------
T_MIRR LI   R0,>BEEF
       MOV  R0,@>8052         ; same RAM as >8352
       MOV  @>8252,R3
       LI   R4,>BEEF
       RT


*----------------------------------------------------------
* BYTE WRITE TO 32K RAM
* Byte write into 32K expansion keeps the neighbouring byte. SKIP
* without memory expansion.
* If it fails: The 8-bit bus read-before-write handling is wrong.
*----------------------------------------------------------
* NOTES:
* 32K expansion sits on the 8 bit side of the console. The write is
* read back first to detect the card. Without it the test is skipped.
*----------------------------------------------------------
T_32K  LI   R0,>A5A5
       MOV  R0,@>2000
       C    @>2000,R0         ; did the write stick?
       JNE  !                 ; no memory expansion
       LI   R0,>5A00
       MOVB R0,@>2001
       MOV  @>2000,R3
       LI   R4,>A55A
       RT
!      B    @SKIP

* ---- status mask, XOP ----

*----------------------------------------------------------
* LIMI SETS STATUS MASK
* LIMI sets the interrupt mask visible to STST.
* If it fails: Mask bits not stored in ST.
*----------------------------------------------------------
* NOTES:
* LIMI loads the low 4 bits of ST. STST returns them in the low
* nibble.
*----------------------------------------------------------
T_LIMI MOVB @VDPSTA,R0        ; nothing pending yet
       LIMI 5
       STST R3
       LIMI 0                 ; interrupts off
       ANDI R3,>000F
       LI   R4,5
       RT


*----------------------------------------------------------
* XOP 2 CONTEXT SWITCH
* XOP 2: new WP/PC from >0048, source address in new R11, old context
* in R13-R15, ST bit 6 set. SKIP if the ROM vector differs. A watchdog
* gives up after about 2 seconds (FFFF).
* If it fails: XOP is not implemented correctly. FFFF means it never
* came back.
*----------------------------------------------------------
* NOTES:
* XOP 2 reads its new WP and PC from >0048 and >004A. This needs the
* usual console ROM values (>83A0 and >8300), otherwise the test is
* skipped. R3 = 1 when the handler saw: the XOP status bit, R11 =
* effective source address, R13 = old WP, R14 = return address. FFFF =
* the watchdog fired.
*----------------------------------------------------------
T_XOP  MOV  @>0048,R0         ; XOP 2 vector in console ROM
       CI   R0,>83A0
       JNE  XSKIP
       MOV  @>004A,R0
       CI   R0,>8300
       JNE  XSKIP
       MOV  R11,R9
       LI   R0,XHUNG
       LI   R1,BANK1
       BL   @WDARM
       LI   R0,>0460          ; put B @XOPH at >8300
       LI   R1,XOPH
       CLR  @TMP+2
* Trap for a core that uses the XOP number as the vector address:
* XOP 2 then loads WP from >0002 and PC from >0004, which is >83C0.
* Put B @XTRAP there so it reports FAIL instead of running wild.
       MOV  @>83C0,@TMP+4     ; keep the random seed
       MOV  R0,@>83C0         ; R0 is still >0460 = B @
       LI   R0,XTRAP
       MOV  R0,@>83C2
       LI   R0,>0460
       XOP  @TMP,2            ; source address is TMP
XBACK  BL   @WDOFF
       CLR  @>83C2            ; remove the trap
       MOV  @TMP+4,@>83C0
       LI   R4,1
       MOV  @TMP+2,R3
       B    *R9
XTRAP  LWPI >8300             ; wrong vector: get our registers back
       BL   @WDOFF
XHUNG  CLR  @>83C2
       MOV  @TMP+4,@>83C0
       LI   R3,>FFFF          ; never came back
       LI   R4,1
       B    *R9
XSKIP  B    @SKIP
XOPH   STST R0
       CLR  @TMP+2
       ANDI R0,>0200          ; XOP status bit set?
       JEQ  !
       CI   R11,TMP           ; R11 = source address
       JNE  !
       CI   R13,>8300
       JNE  !
       CI   R14,XBACK
       JNE  !
       INC  @TMP+2
!      RTWP

* ---- interrupts ----

*----------------------------------------------------------
* VDP INT FLAG AND CRU BIT
* The VDP frame flag shows in status and at CRU bit 2 (active low),
* and a status read releases both.
* If it fails: VDP interrupt line and status flag are not linked.
*----------------------------------------------------------
* NOTES:
* R3 counts three things: interrupt seen on CRU bit 2 (1), status flag
* set (2), line released after the status read (3). So GOT tells you
* which step broke.
*----------------------------------------------------------
T_VINT MOV  R11,R9
       BL   @VWAIT            ; wait for the VDP interrupt line
       LI   R4,3
       MOVB @VDPSTA,R0        ; read VDP status (clears flags)
       JLT  !                 ; flag bit is the sign bit
       B    *R9
!      INC  R3
       NOP
       TB   2                 ; reading status releases it
       JNE  !
       INC  R3
!      B    *R9


*----------------------------------------------------------
* LIMI 0 BLOCKS INTERRUPT
* With LIMI 0 a pending VDP interrupt must not be taken.
* If it fails: Interrupt mask ignored.
*----------------------------------------------------------
* NOTES:
* R3 = number of interrupts taken while LIMI 0 was in force. Must be
* 0.
*----------------------------------------------------------
T_MASK MOV  R11,R9
       BL   @HOOKON            ; count interrupts in TMP+4
       BL   @VWAIT             ; pending, but mask is 0
       CLR  @>83C4             ; no user interrupt hook
       MOV  @TMP+4,R3
       CLR  R4
       MOVB @VDPSTA,R0         ; read VDP status (clears flags)
       B    *R9


*----------------------------------------------------------
* LIMI 2 TAKES INTERRUPT
* With LIMI 2 the pending interrupt is taken exactly once, through the
* console ISR and its user hook at >83C4.
* If it fails: Interrupt never taken, or taken repeatedly.
*----------------------------------------------------------
* NOTES:
* R3 = number of interrupts taken. 0 means never delivered. More than
* 1 usually means the handler's status read did not release the
* interrupt line.
*----------------------------------------------------------
T_TAKE MOV  R11,R9
       BL   @HOOKON            ; count interrupts in TMP+4
       BL   @VWAIT             ; wait for the VDP interrupt line
       LIMI 2                  ; let the interrupt in
       NOP
       NOP
       LIMI 0                  ; and close again
       CLR  @>83C4             ; no user interrupt hook
       MOV  @TMP+4,R3          ; exactly one interrupt
       LI   R4,1
       B    *R9

MSG_T2 STRI 'CPU TESTS PART 2               GOT  EXP'
TABLE
       DATA N0,T_TS,250
       DATA N1,T_TD,250
       DATA N2,T_BL,1000
       DATA N3,T_BLWP,1000
       DATA N4,T_RTWP,1000
       DATA N5,T_JMP,1000
       DATA N6,T_DIV,50
       DATA N7,T_MPY,10
       DATA N8,T_SHR0,50
       DATA N9,T_SH16,50
       DATA N10,T_SLAOV,50
       DATA N11,T_ODD,250
       DATA N12,T_INC,250
       DATA N13,T_MOVB,250
       DATA N14,T_MIRR,50
       DATA N15,T_32K,50
       DATA N16,T_LIMI,250
       DATA N17,T_XOP,50
       DATA N18,T_VINT,250
       DATA N19,T_MASK,250
       DATA N20,T_TAKE,1000
       DATA 0
N0     TEXT 'MOV *R0+,*R0+ SRC ORDER   '
N1     TEXT 'A R0,*R1+ DEST ORDER      '
N2     TEXT 'BL SAVES RETURN IN R11    '
N3     TEXT 'BLWP SAVES WP PC ST       '
N4     TEXT 'RTWP LOADS STATUS         '
N5     TEXT 'ALL JUMPS VS ALL STATUS   '
N6     TEXT 'DIV OVERFLOW, NO CHANGE   '
N7     TEXT 'MPY R15 SPILLS PAST WS    '
N8     TEXT 'SHIFT COUNT FROM R0       '
N9     TEXT 'SHIFT R0=16 MEANS 16      '
N10    TEXT 'SLA SETS OVERFLOW         '
N11    TEXT 'WORD AT ODD ADDRESS       '
N12    TEXT 'AUTOINC BYTE 1 WORD 2     '
N13    TEXT 'MOVB KEEPS OTHER BYTE     '
N14    TEXT 'SCRATCHPAD MIRRORS        '
N15    TEXT 'BYTE WRITE TO 32K RAM     '
N16    TEXT 'LIMI SETS STATUS MASK     '
N17    TEXT 'XOP 2 CONTEXT SWITCH      '
N18    TEXT 'VDP INT FLAG AND CRU BIT  '
N19    TEXT 'LIMI 0 BLOCKS INTERRUPT   '
N20    TEXT 'LIMI 2 TAKES INTERRUPT    '
       EVEN


***********************************************************
* BANK 2 - memory and CPU quirks
* SAMS: CRU >1E00 bit 0 shows the registers at >4000,
* bit 1 turns mapping on. Page number is in the high byte.
***********************************************************
       BANK 2


*----------------------------------------------------------
* Page 3: memory and CPU quirks, including SAMS.
*----------------------------------------------------------
SUITE2 MOV  R11,@RUNRET
       LI   R0,VTAL+12
       MOV  R0,@CATP
       CLR  @>83C4             ; no user interrupt hook
       CLR  @>83C2             ; all console ISR features on
       BL   @CLS               ; clear the screen
       CLR  R0
       LI   R9,MSG_T3
       BL   @PRMSG             ; print the string at R9
       LI   R7,QTAB
       LI   R8,80              ; blank line under the title
       B    @NEXT              ; run this page's test table


*----------------------------------------------------------
* SCRATCH READ VIA >8000
* A word written at >8352 reads back at >8052.
* If it fails: Read mirror missing.
*----------------------------------------------------------
* NOTES:
* @TMP->0300 is xas99 syntax for the address TMP minus >0300, that is
* the >8000 mirror of >8352. The next two tests use the >8100 and
* >8200 mirrors.
*----------------------------------------------------------
Q_M0   LI   R0,>1357
       MOV  R0,@TMP
       MOV  @TMP->0300,R3
       MOV  R0,R4
       RT

*----------------------------------------------------------
* SCRATCH WRITE VIA >8100
* A word written at >8152 appears at >8352.
* If it fails: Write mirror missing.
*----------------------------------------------------------
Q_M1   LI   R4,>2468
       MOV  R4,@TMP->0200
       MOV  @TMP,R3
       RT

*----------------------------------------------------------
* SCRATCH MIRROR >8200
* Same for the >8200 mirror.
* If it fails: Mirror missing.
*----------------------------------------------------------
Q_M2   LI   R4,>9BDF
       MOV  R4,@TMP->0100
       MOV  @TMP,R3
       RT


*----------------------------------------------------------
* VDP PORT MIRRORS
* VDP ports are partially decoded: writes through >8FFE/>8FFC and a
* read through >8BFC.
* If it fails: Only the canonical port addresses are recognised.
*----------------------------------------------------------
* NOTES:
* The VDP ports are partially decoded: even addresses in >8800->8BFF
* read and in >8C00->8FFF write. One low address bit selects data or
* status/address. R3 = the byte read back.
*----------------------------------------------------------
Q_VDPM CLR  R0                ; write VRAM >1F00 via mirrored ports
       MOVB R0,@>8FFE         ; address low byte
       LI   R0,>5F00
       MOVB R0,@>8FFE         ; high byte + write bit
       LI   R0,>A700
       MOVB R0,@>8FFC
       CLR  R0
       MOVB R0,@VDPWA
       LI   R0,>1F00
       MOVB R0,@VDPWA
       NOP
       CLR  R3
       MOVB @>8BFC,R3
       LI   R4,>A700
       RT


*----------------------------------------------------------
* CONSOLE ROM IGNORES WRITE
* A write to console ROM must have no effect.
* If it fails: ROM is writable.
*----------------------------------------------------------
* NOTES:
* R3 = word at >0000 after trying to overwrite it with its complement.
*----------------------------------------------------------
Q_ROM  MOV  @>0000,R4
       MOV  R4,R0
       INV  R0
       MOV  R0,@>0000
       MOV  @>0000,R3
       RT


*----------------------------------------------------------
* BL *R11 USES OLD R11
* BL *R11 jumps to the address R11 held before the link is stored.
* If it fails: R11 is overwritten before the target is read.
*----------------------------------------------------------
* NOTES:
* The source address of BL is evaluated before R11 receives the return
* address. R3 = 2 if it jumped to the old R11.
*----------------------------------------------------------
Q_BLR11 MOV R11,R9
       LI   R11,BLT
       BL   *R11              ; must go to BLT
       LI   R3,1              ; fell through
       JMP  BLX
BLT    LI   R3,2
BLX    LI   R4,2
       B    *R9


*----------------------------------------------------------
* X OF A JUMP
* X of a JMP instruction jumps relative to the X.
* If it fails: X does not apply PC-relative displacement.
*----------------------------------------------------------
* NOTES:
* A jump executed through X is relative to the address following the
* X. R3 = 2 when exactly the two INC instructions are skipped.
*----------------------------------------------------------
Q_XJMP LI   R1,>1002          ; JMP over 2 words
       CLR  R3
       X    R1
       INC  R3                ; skipped
       INC  R3                ; skipped
       INCT R3
       LI   R4,2
       RT


*----------------------------------------------------------
* RSET CLEARS INT MASK
* RSET clears the interrupt mask.
* If it fails: RSET treated as a no-op.
*----------------------------------------------------------
* NOTES:
* On the TI-99/4A the external instructions (RSET, CKON, CKOF, LREX,
* IDLE) only pulse the CRU bus, but RSET also clears the interrupt
* mask inside the CPU.
*----------------------------------------------------------
Q_RSET MOVB @VDPSTA,R0
       LIMI 2
       RSET
       STST R3
       LIMI 0                  ; interrupts off
       ANDI R3,>000F
       CLR  R4
       RT


*----------------------------------------------------------
* IDLE WAITS FOR INTERRUPT
* IDLE must wait for an interrupt, and the handler runs before the
* next instruction. Synchronised to a frame first to avoid a race.
* If it fails: IDLE is a no-op. If the cart hangs on this line, IDLE
* never wakes.
*----------------------------------------------------------
* NOTES:
* R3 = interrupts counted by the time the instruction after IDLE runs.
* IDLE ends only on an interrupt that the current mask allows.
*----------------------------------------------------------
Q_IDLE MOV  R11,R9
       BL   @HOOKON           ; count interrupts in TMP+4
       CLR  R12
       SBZ  0
       SBO  2
       BL   @VWAIT            ; sit right at a vertical interrupt
       MOVB @VDPSTA,R0        ; next interrupt is a full frame away
       LIMI 2
       IDLE                   ; sleep until the next frame interrupt
       MOV  @TMP+4,R3         ; must already have been taken
       LIMI 0                 ; interrupts off
       CLR  @>83C4            ; no user interrupt hook
       LI   R4,1
       B    *R9

* ---- SAMS ----
* Map pages 16/17 at >2000. No SAMS -> the second write
* lands on the same RAM and we report "not present".

*----------------------------------------------------------
* Turn the mapper on with test pages at >2000.
*----------------------------------------------------------
* NOTES:
* SAMS programming model: CRU >1E00 bit 0 = make the mapper registers
* visible at >4000, bit 1 = mapping on. The register for a 4K block at
* address >x000 is at >4000+2x (so >2000 is >4004). The page number
* goes in the high byte.
*----------------------------------------------------------
SAMSON LI   R12,>1E00
       SBO  0                  ; registers visible
       LI   R0,>1000
       MOV  R0,@>4004
       SBO  1                  ; mapping on
       SBZ  0
       LI   R0,>1111
       MOV  R0,@>2000
       SBO  0
       LI   R0,>1100
       MOV  R0,@>4004
       SBZ  0
       LI   R0,>2222
       MOV  R0,@>2000
       SBO  0
       LI   R0,>1000
       MOV  R0,@>4004
       SBZ  0
       RT

*----------------------------------------------------------
* Restore default pages and turn the mapper off.
*----------------------------------------------------------
SAMSOF SBO  0                 ; restore >2000/>3000, mapper off
       LI   R0,>0200
       MOV  R0,@>4004
       LI   R0,>0300
       MOV  R0,@>4006
       SBZ  0
       SBZ  1                 ; mapping off
       CLR  R12
       RT

* Every SAMS test starts here; skips if no SAMS is found

*----------------------------------------------------------
* Guard for SAMS tests: SKIP unless paging is detected.
*----------------------------------------------------------
NEEDS  MOV  R11,R10
       BL   @SAMSON
       MOV  @>2000,R0
       CI   R0,>1111
       JEQ  !
       BL   @SAMSOF            ; restore SAMS defaults
       B    @SKIP              ; report SKIP
!      B    *R10


*----------------------------------------------------------
* SAMS PAGES HOLD DATA
* Two SAMS pages mapped in turn at >2000 keep separate data. All SAMS
* tests SKIP if paging is not detected.
* If it fails: Paging is broken.
*----------------------------------------------------------
* NOTES:
* R3 = what page 17 holds after page 16 was mapped and written. >2222
* means the pages are independent.
*----------------------------------------------------------
Q_SAMS MOV  R11,R9
       BL   @NEEDS             ; SKIP if no SAMS
       SBO  0
       LI   R0,>1100
       MOV  R0,@>4004
       SBZ  0
       MOV  @>2000,R3         ; page 17 kept its value
       LI   R4,>2222
       JMP  QDONE

*----------------------------------------------------------
* SAMS ONE PAGE, 2 WINDOWS
* One page mapped at >2000 and >3000 shows the same data in both.
* If it fails: Mapper copies memory instead of aliasing it.
*----------------------------------------------------------
* NOTES:
* Mapping is a view, not a copy: a write through one window must be
* visible through the other immediately.
*----------------------------------------------------------
Q_ALIAS MOV  R11,R9
       BL   @NEEDS            ; SKIP if no SAMS
       SBO  0
       LI   R0,>1000
       MOV  R0,@>4006         ; page 16 at >3000 too
       SBZ  0
       LI   R4,>3C3C
       MOV  R4,@>3010
       MOV  @>2010,R3
       JMP  QDONE

*----------------------------------------------------------
* SAMS PASS MODE IS PAGE 2
* With the mapper off, >2000 shows page 2.
* If it fails: Pass-through mode wrong.
*----------------------------------------------------------
* NOTES:
* With mapping off the card behaves like a plain 32K expansion: block
* >2000 shows page 2.
*----------------------------------------------------------
Q_PASS MOV  R11,R9
       BL   @NEEDS            ; SKIP if no SAMS
       SBO  0
       LI   R0,>0200
       MOV  R0,@>4004
       SBZ  0
       LI   R4,>BEEF
       MOV  R4,@>2020
       SBZ  1                 ; pass-through
       MOV  @>2020,R3
       JMP  QDONE

*----------------------------------------------------------
* SAMS REGS HIDE WHEN OFF
* With register access off, writes to >4004 change nothing.
* If it fails: Registers stay visible after SBZ 0.
*----------------------------------------------------------
* NOTES:
* With CRU bit 0 off the registers are not at >4000, so writes there
* must not change the mapping.
*----------------------------------------------------------
Q_HIDE MOV  R11,R9
       BL   @NEEDS            ; SKIP if no SAMS
       LI   R0,>1100          ; registers hidden: no effect
       MOV  R0,@>4004
       MOV  @>2000,R3
       LI   R4,>1111
QDONE  MOV  R3,R5
       BL   @SAMSOF            ; restore SAMS defaults
       MOV  R5,R3
       B    *R9

* Every word of >8300->83FF through each mirror, read back
* through all four. Contents are restored. Got = bad accesses.

*----------------------------------------------------------
* ALL RAM, ALL 4 MIRRORS
* Every scratchpad word is written through each of the four mirrors
* and read through all four, plus an odd byte write. Got is the number
* of bad accesses. Contents are restored.
* If it fails: Some mirror or address range is not fully mirrored.
*----------------------------------------------------------
* NOTES:
* The second pass switches the workspace to >83E0 so that the normal
* workspace at >8300 can be tested too. R3 = number of bad accesses, 0
* expected.
*----------------------------------------------------------
Q_MALL MOV  R11,R9
       CLR  R3
       LI   R1,>0020          ; all but our own workspace
       LI   R0,>0100
       BL   @MLOOP
       LWPI >83E0             ; now move, and do >8300->831F
       CLR  R1
       LI   R0,>0020
       CLR  R3
       BL   @MLOOP
       A    R3,@>8306         ; add to the main R3
       LWPI >8300
       CLR  R4
       B    *R9

*----------------------------------------------------------
* Mirror sweep. R1=first offset, R0=end offset, R3=error count.
*----------------------------------------------------------
MLOOP  MOV  @>8300(R1),R2     ; original
       MOV  R2,R4
       INV  R4                ; test pattern
       LI   R5,>8000          ; mirror to write through
MW     MOV  R5,R6
       A    R1,R6
       MOV  R4,*R6
       C    @>8000(R1),R4
       JNE  MBAD
       C    @>8100(R1),R4
       JNE  MBAD
       C    @>8200(R1),R4
       JNE  MBAD
       C    @>8300(R1),R4
       JNE  MBAD
       MOV  R2,*R6
       MOVB R4,@1(R6)         ; byte write, odd address
       CB   @>8301(R1),R4
       JEQ  MNEXT
MBAD   INC  R3
MNEXT  MOV  R2,*R6            ; restore
       AI   R5,>0100
       CI   R5,>8400
       JNE  MW
       INCT R1
       C    R1,R0
       JNE  MLOOP
       RT

MSG_T3 STRI 'MEMORY AND CPU QUIRKS          GOT  EXP'
       EVEN
QTAB
       DATA M0,Q_M0,250
       DATA M1,Q_M1,250
       DATA M2,Q_M2,250
       DATA M3,Q_VDPM,50
       DATA M4,Q_ROM,50
       DATA M5,Q_BLR11,50
       DATA M6,Q_XJMP,10
       DATA M7,Q_RSET,10
       DATA M8,Q_IDLE,10
       DATA M9,Q_SAMS,50
       DATA M10,Q_ALIAS,50
       DATA M11,Q_PASS,50
       DATA M12,Q_HIDE,10
       DATA M13,Q_MALL,50
       DATA 0
M0     TEXT 'SCRATCH READ VIA >8000    '
M1     TEXT 'SCRATCH WRITE VIA >8100   '
M2     TEXT 'SCRATCH MIRROR >8200      '
M3     TEXT 'VDP PORT MIRRORS          '
M4     TEXT 'CONSOLE ROM IGNORES WRITE '
M5     TEXT 'BL *R11 USES OLD R11      '
M6     TEXT 'X OF A JUMP               '
M7     TEXT 'RSET CLEARS INT MASK      '
M8     TEXT 'IDLE WAITS FOR INTERRUPT  '
M9     TEXT 'SAMS PAGES HOLD DATA      '
M10    TEXT 'SAMS ONE PAGE, 2 WINDOWS  '
M11    TEXT 'SAMS PASS MODE IS PAGE 2  '
M12    TEXT 'SAMS REGS HIDE WHEN OFF   '
M13    TEXT 'ALL RAM, ALL 4 MIRRORS    '
       EVEN

***********************************************************
* BANK 3 - GROM bases and interrupts
* Base n: read data >9800+4n, read address >9802+4n,
* write address >9C02+4n. The console does not decode the
* base, so its own GROMs answer identically on all of them.
***********************************************************
       BANK 3


*----------------------------------------------------------
* Page 4: GROM, VDP status and interrupts.
*----------------------------------------------------------
SUITE3 MOV  R11,@RUNRET
       BL   @F18C3             ; detect F18A (label only)
       LI   R0,VTAL+18
       MOV  R0,@CATP
       CLR  @>83C4             ; no user interrupt hook
       CLR  @>83C2             ; all console ISR features on
       BL   @CLS               ; clear the screen
       CLR  R0
       LI   R9,MSG_T4
       BL   @PRMSG             ; print the string at R9
       LI   R7,GTAB
       LI   R8,80              ; blank line under the title
       B    @NEXT              ; run this page's test table

* Set GROM address R0 using base offset R1 (0,4,...60)

*----------------------------------------------------------
* Set a GROM address. R0=address, R1=base offset (0,4..60).
*----------------------------------------------------------
* NOTES:
* GROM ports: write the address high byte then low byte to >9C02; read
* data at >9800; read the address back at >9802. The chips keep an
* internal prefetch buffer and autoincrementing counter.
*----------------------------------------------------------
GSET   MOVB R0,@>9C02(R1)
       SWPB R0
       MOVB R0,@>9C02(R1)
       SWPB R0
       RT
* Read two data bytes into R5 using base offset R1
GRD    MOVB @>9800(R1),R5
       MOVB @>9800(R1),@>830B  ; R5 low byte
       RT
* R4 = first word of GROM 0 read the normal way
GREF   MOV  R11,R10
       CLR  R0
       CLR  R1
       BL   @GSET              ; set GROM address
       BL   @GRD
       MOV  R5,R4
       B    *R10


*----------------------------------------------------------
* GROM 0 STARTS WITH >AA
* Console GROM 0 starts with >AA.
* If it fails: GROM reads or address writes do not work.
*----------------------------------------------------------
* NOTES:
* If this fails, nearly every other GROM result is meaningless.
*----------------------------------------------------------
G_HDR  MOV  R11,R9
       BL   @GREF
       MOV  R4,R3
       ANDI R3,>FF00
       LI   R4,>AA00
       B    *R9


*----------------------------------------------------------
* GROM READ VIA BASE 1
* Set the address at base 0, read data at base 1 (>9804).
* If it fails: Only GROM base 0 is decoded.
*----------------------------------------------------------
* NOTES:
* All GROMs watch the same address writes, so the base used to set the
* address need not be the base used to read. R3 = word read, R4 = the
* word read the normal way.
*----------------------------------------------------------
G_RD1  MOV  R11,R9
       BL   @GREF
       CLR  R0
       BL   @GSET             ; set via base 0
       LI   R1,4
       BL   @GRD              ; read via base 1
       MOV  R5,R3
       B    *R9


*----------------------------------------------------------
* GROM ADDRESS VIA BASE 1
* Set the address through base 1 (>9C06), read at base 0.
* If it fails: Address writes to other bases ignored.
*----------------------------------------------------------
* NOTES:
* The counter is first parked at >0100 so that an ignored write is
* visible.
*----------------------------------------------------------
G_WR1  MOV  R11,R9
       BL   @GREF
       LI   R0,>0100          ; park the counter elsewhere
       BL   @GSET             ; set GROM address
       CLR  R0
       LI   R1,4
       BL   @GSET             ; set via base 1
       CLR  R1
       BL   @GRD              ; read via base 0
       MOV  R5,R3
       B    *R9


*----------------------------------------------------------
* CONSOLE GROM ON 16 BASES
* Console GROMs 0-2 answer identically on all 16 bases. Expects >0030
* (48) matches.
* If it fails: Bases are not mirrored. Got is the number that matched.
*----------------------------------------------------------
* NOTES:
* R3 = number of matching reads out of 48 (3 GROMs x 16 bases).
*----------------------------------------------------------
G_ALL  MOV  R11,R9            ; GROMs 0-2 on 16 bases: 48 matches
       CLR  R3
       CLR  R6                ; GROM address
GA1    MOV  R6,R0
       CLR  R1
       BL   @GSET             ; set GROM address
       BL   @GRD
       MOV  R5,R4             ; reference, base 0
       CLR  R2
GA2    MOV  R2,R1
       MOV  R6,R0
       BL   @GSET             ; set GROM address
       BL   @GRD
       C    R5,R4
       JNE  !
       INC  R3
!      AI   R2,4
       CI   R2,64
       JNE  GA2
       AI   R6,>2000
       CI   R6,>6000
       JNE  GA1
       LI   R4,48
       B    *R9

* A console GROM holds 6K. Reading >1800+x gives the OR of
* >0800+x and >1000+x. 256 bytes checked in each of GROMs 0-2.

*----------------------------------------------------------
* GROM LAST 2K OR-MIRRORS
* A console GROM holds 6K. >1800+x reads as (>0800+x OR >1000+x).
* Expects >0300 matches.
* If it fails: The last 2K is empty, zero or a straight mirror.
*----------------------------------------------------------
* NOTES:
* Each console GROM is 8K of address space with 6K of ROM. R3 =
* matching bytes out of 768 (>0300).
*----------------------------------------------------------
G_OR   MOV  R11,R9
       CLR  R1
       CLR  R3                ; matching bytes
       CLR  R6                ; GROM address
OR1    CLR  R2                ; offset
OR2    MOV  R6,R0
       A    R2,R0
       AI   R0,>0800
       BL   @GSET             ; set GROM address
       MOVB @>9800,R4
       AI   R0,>0800
       BL   @GSET             ; set GROM address
       MOVB @>9800,R5
       SOCB R5,R4
       AI   R0,>0800
       BL   @GSET             ; set GROM address
       MOVB @>9800,R5
       CB   R5,R4
       JNE  !
       INC  R3
!      INC  R2
       CI   R2,256
       JNE  OR2
       AI   R6,>2000
       CI   R6,>6000
       JNE  OR1
       LI   R4,768
       B    *R9


*----------------------------------------------------------
* GROM ADDR READS AS NEXT
* Reading the address register returns the current address plus one.
* If it fails: Prefetch increment not modelled.
*----------------------------------------------------------
* NOTES:
* Because of prefetch, the address read back is one more than the
* address written.
*----------------------------------------------------------
G_ADR  MOV  R11,R9
       LI   R0,>0100
       CLR  R1
       BL   @GSET             ; set GROM address
       MOVB @>9802,R3
       MOVB @>9802,@>8307     ; R3 low byte
       LI   R4,>0101
       B    *R9


*----------------------------------------------------------
* GROM ADDR VIA BASE 15
* The same through base 15 (>983E).
* If it fails: Address port not mirrored.
*----------------------------------------------------------
G_ADR15 MOV R11,R9
       LI   R0,>0100
       CLR  R1
       BL   @GSET              ; set GROM address
       MOVB @>983E,R3
       MOVB @>983E,@>8307
       LI   R4,>0101
       B    *R9


*----------------------------------------------------------
* GROM WRAPS WITHIN 8K
* Reading past >1FFF wraps to >0000 of the same GROM.
* If it fails: Counter carries into the next GROM.
*----------------------------------------------------------
* NOTES:
* The counter is 13 bits within one GROM: the 3 bits that select the
* GROM do not take the carry. R3 = the byte after >1FFF, expected to
* be the >AA at >0000.
*----------------------------------------------------------
G_WRAP MOV  R11,R9
       LI   R0,>1FFF
       CLR  R1
       BL   @GSET             ; set GROM address
       BL   @GRD              ; >1FFF then >0000
       MOV  R5,R3
       SLA  R3,8
       LI   R4,>AA00
       B    *R9


*----------------------------------------------------------
* 9901 MASK BLOCKS VDP INT
* SBZ 2 masks the VDP interrupt at the 9901 even with LIMI 2.
* If it fails: 9901 mask bits are ignored when delivering interrupts.
*----------------------------------------------------------
* NOTES:
* The interrupt must pass BOTH the 9901 mask (CRU bit 2) and the CPU
* mask (LIMI). R3 = interrupts taken, 0 expected.
*----------------------------------------------------------
G_9901 LIMI 0
       MOV  R11,R9
       BL   @HOOKON           ; count interrupts in TMP+4
       BL   @VWAIT            ; VDP interrupt pending
       SBZ  2                 ; mask VDP interrupt at the 9901

       ; Allow the 9901 mask change time to take effect.
       LI   R1,32
!      DEC  R1
       JNE  -!

       LIMI 2
       NOP
       NOP
       LIMI 0                 ; interrupts off
       SBO  2                 ; restore VDP interrupt enable
       CLR  @>83C4            ; no user interrupt hook
       MOVB @VDPSTA,R0        ; clear pending VDP status
       MOV  @TMP+4,R3         ; handler must not have run
       CLR  R4
       B    *R9
       
* ---- VDP sprites (graphics mode 1, SAT >1000, SPT >1800) ----

*----------------------------------------------------------
* Set the VDP write address to the sprite attribute table (>1000).
*----------------------------------------------------------
VADR   CLR  R0                ; write address >1000
       MOVB R0,@VDPWA
       LI   R0,>5000
       MOVB R0,@VDPWA
       RT

*----------------------------------------------------------
* Write a solid pattern and switch to graphics mode 1 for sprite
* tests.
*----------------------------------------------------------
SPRON  MOV  R11,R10
       CLR  R0                ; write address >1800
       MOVB R0,@VDPWA
       LI   R0,>5800
       MOVB R0,@VDPWA
       LI   R1,8
       LI   R0,>FF00
!      MOVB R0,@VDPWD         ; solid 8x8 pattern 0
       DEC  R1
       JNE  -!
       LI   R0,>8520
       BL   @VREG             ; write VDP register
       LI   R0,>8603
       BL   @VREG             ; write VDP register
       LI   R0,>81E0          ; display and interrupt on
       BL   @VREG             ; write VDP register
       B    *R10

*----------------------------------------------------------
* Back to text mode.
*----------------------------------------------------------
SPROFF MOV  R11,R10
       LI   R0,>81F0          ; back to text mode
       BL   @VREG             ; write VDP register
       B    *R10
* Wait for the frame flag. R0 = the status that had it.

*----------------------------------------------------------
* Poll status until the frame flag. Reading clears the other flags
* too.
*----------------------------------------------------------
VFRAME LI   R1,0
!      MOVB @VDPSTA,R0
       JLT  !
       DEC  R1
       JNE  -!
!      RT


*----------------------------------------------------------
* SPRITE HIT RELATCHES
* Sprite pairs high and low on screen must set the coincidence flag
* twice in one frame.
* If it fails: Collisions are evaluated once per frame instead of as
* lines are drawn.
*----------------------------------------------------------
* NOTES:
* R3 = how many separate times the coincidence flag was seen within
* one frame. Expect 2: once for the sprite pair near the top, again
* for the pair lower down after clearing it. Needs line by line sprite
* processing.
*----------------------------------------------------------
V_HIT  MOV  R11,R9
       BL   @VADR
       LI   R1,HITSAT
       LI   R2,17
!      MOVB *R1+,@VDPWD
       DEC  R2
       JNE  -!
       BL   @SPRON
       BL   @VFRAME
       BL   @VFRAME
       CLR  R3                ; hits seen within one frame
       LI   R4,2
VH1    LI   R1,>4000
!      MOVB @VDPSTA,R0
       JLT  VHEND             ; frame over
       SLA  R0,2              ; coincidence -> sign bit
       JLT  VHIT
       DEC  R1
       JNE  -!
       JMP  VHEND
VHIT   INC  R3
       CI   R3,2
       JEQ  VHEND
       LI   R1,500            ; get past the upper pair
!      DEC  R1
       JNE  -!
       MOVB @VDPSTA,R0        ; clear, then look again
       JLT  VHEND
       JMP  VH1
VHEND  BL   @SPROFF
       B    *R9
HITSAT BYTE 20,10,0,15, 20,10,0,15, 150,10,0,15, 150,10,0,15
       BYTE >D0
       EVEN


*----------------------------------------------------------
* FIFTH SPRITE FLAG AND NUM
* Five sprites on a line: flag set and number 4. Status is read once
* after a whole frame.
* If it fails: Fifth-sprite flag not set or lost.
*----------------------------------------------------------
* NOTES:
* R3 = status AND >5F: bit >40 is the fifth sprite flag, the low five
* bits the sprite number. Expected >44.
*----------------------------------------------------------
V_5TH  MOV  R11,R9
       BL   @VADR
       LI   R1,FIVSAT
       LI   R2,21
!      MOVB *R1+,@VDPWD
       DEC  R2
       JNE  -!
       LI   R4,>0044          ; flag set, sprite number 4
       JMP  VSTAT
FIVSAT BYTE 50,10,0,15, 50,40,0,15, 50,70,0,15, 50,100,0,15
       BYTE 50,130,0,15, >D0
       EVEN


*----------------------------------------------------------
* 5S NUMBER STOPS AT >D0 5
* With no fifth sprite, the status number stops at the >D0 terminator
* (entry 5).
* If it fails: The number field does not act as a counter.
*----------------------------------------------------------
V_C5   LI   R2,5
       JMP  VCNT

*----------------------------------------------------------
* 5S NUMBER STOPS AT >D0 20
* Same with the terminator at entry 20.
* If it fails: The number field does not act as a counter.
*----------------------------------------------------------
V_C20  LI   R2,20
       JMP  VCNT

*----------------------------------------------------------
* 5S NUMBER COUNTS TO 31
* With no terminator the number reaches 31.
* If it fails: The number field does not act as a counter.
*----------------------------------------------------------
V_C31  LI   R2,32             ; no terminator at all

*----------------------------------------------------------
* Build a 32-entry sprite list with a terminator at entry R2 (32 =
* none).
*----------------------------------------------------------
* NOTES:
* When no line has five sprites, the low five status bits follow the
* last sprite the chip examined. R3 = status AND >5F, R4 = terminator
* entry (31 if none).
*----------------------------------------------------------
VCNT   MOV  R11,R9
       MOV  R2,R4
       CI   R4,32
       JNE  !
       LI   R4,31
!      BL   @VADR
       CLR  R5                ; sprite number
       CLR  R6                ; Y in high byte, 5 lines apart
VC1    MOV  R6,R0
       C    R5,R2
       JNE  !
       LI   R0,>D000
!      MOVB R0,@VDPWD         ; Y
       MOVB R6,@VDPWD         ; X
       CLR  R0
       MOVB R0,@VDPWD         ; pattern
       LI   R0,>0F00
       MOVB R0,@VDPWD         ; colour
       AI   R6,>0500
       INC  R5
       CI   R5,32
       JNE  VC1
* Reading status clears the 5S flag, so it must not be polled
* during the frame: watch the interrupt line at the 9901 instead.
VSTAT  BL   @SPRON
       BL   @VWAIT            ; wait for the VDP interrupt line
       BL   @VWAIT            ; one whole frame with no reads
       CLR  R3
       MOVB @VDPSTA,R3        ; the only read
       SRL  R3,8
       ANDI R3,>005F          ; 5S flag and number
       BL   @SPROFF
       MOV  @F18FLG,R0
       JEQ  !
       B    @F18TG3
!      B    *R9

F18TG3 MOV  @CATP,R1          ; scored as usual, tagged [F18A]
       LI   R9,MSG_P3
       C    R3,R4
       JEQ  !
       LI   R9,MSG_X3
       MOV  @WEIGHT,R2
       LI   R1,VLOSS
       BL   @ADDV
       MOV  @CATP,R1
       INCT R1                ; count as a fail
!      BL   @BUMP
       MOV  R8,R0
       AI   R0,26
       BL   @PRMSG            ; print the string at R9
       B    @ADV              ; no room for got/expected

MSG_T4 STRI 'GROM, VDP AND INTERRUPTS       GOT  EXP'
       EVEN
*----------------------------------------------------------
* 5TH SPRITE FLAG CLEARS
* Five sprites on a line set the flag. They are then removed,
* the status is read to discard it, and after a clean frame it
* must be clear. R3 = 1 when correct; bit 0 = flag was set the
* first time, bit 1 = flag was still set afterwards.
*----------------------------------------------------------
V_5CLR MOV  R11,R9
       BL   @VADR
       LI   R1,FIVSAT
       LI   R2,21
!      MOVB *R1+,@VDPWD
       DEC  R2
       JNE  -!
       BL   @SPRON
       BL   @VWAIT
       BL   @VWAIT
       MOVB @VDPSTA,@TMP      ; should have the flag
       BL   @VADR
       LI   R0,>D000          ; no sprites at all
       MOVB R0,@VDPWD
       BL   @VWAIT
       MOVB @VDPSTA,R0        ; discard
       BL   @VWAIT
       BL   @VWAIT
       CLR  R3
       MOVB @VDPSTA,R3
       ANDI R3,>4000
       SRL  R3,13             ; 2 if still set
       MOV  @TMP,R0
       ANDI R0,>4000
       SRL  R0,14             ; 1 if it was set
       A    R0,R3
       MOV  R3,@TMP
       BL   @SPROFF
       MOV  @TMP,R3
       LI   R4,1
       B    *R9

*----------------------------------------------------------
* GROM ADDRESS READ RESETS LATCH
* Writes only one address byte, reads the address back, then
* sets address >0000 normally. R3 = first GROM byte, >AA00.
* If it fails: reading the address does not reset the
* high/low byte sequence of address writes.
*----------------------------------------------------------
G_LAT  MOV  R11,R9
       LI   R0,>1200
       MOVB R0,@>9C02         ; half an address
       MOVB @>9802,R0
       MOVB @>9802,R0         ; read it back
       CLR  R0
       CLR  R1
       BL   @GSET
       CLR  R5
       BL   @GRD
       MOV  R5,R3
       ANDI R3,>FF00
       LI   R4,>AA00
       B    *R9

GTAB
       DATA G0,G_HDR,1000
       DATA G1,G_RD1,50
       DATA G2,G_WR1,50
       DATA G3,G_ALL,50
       DATA G4,G_ADR,250
       DATA G5,G_ADR15,10
       DATA G6,G_WRAP,250
       DATA G7,G_9901,50
       DATA G8,G_OR,10
       DATA G9,V_HIT,50
       DATA G10,V_5TH,50
       DATA G11,V_C5,10
       DATA G12,V_C20,10
       DATA G13,V_C31,10
       DATA GN14,V_5CLR,50
       DATA GN15,G_LAT,10
       DATA 0
GN14   TEXT '5TH SPRITE FLAG CLEARS    '
GN15   TEXT 'GROM LATCH RESETS ON READ '
G0     TEXT 'GROM 0 STARTS WITH >AA    '
G1     TEXT 'GROM READ VIA BASE 1      '
G2     TEXT 'GROM ADDRESS VIA BASE 1   '
G3     TEXT 'CONSOLE GROM ON 16 BASES  '
G4     TEXT 'GROM ADDR READS AS NEXT   '
G5     TEXT 'GROM ADDR VIA BASE 15     '
G6     TEXT 'GROM WRAPS WITHIN 8K      '
G7     TEXT '9901 MASK BLOCKS VDP INT  '
G8     TEXT 'GROM LAST 2K OR-MIRRORS    '
G9     TEXT 'SPRITE HIT RELATCHES      '
G10    TEXT 'FIFTH SPRITE FLAG AND NUM '
G11    TEXT '5S NUMBER STOPS AT >D0 5  '
G12    TEXT '5S NUMBER STOPS AT >D0 20 '
G13    TEXT '5S NUMBER COUNTS TO 31    '
       EVEN

***********************************************************
* BANK 4 - summary. See the notes at SUMM for the scoring.
***********************************************************

*----------------------------------------------------------
* Set F18FLG if an F18A or PICO9918 answers. It only changes how
* sprite-limit results are labelled. Unlock with >1C to VR57
* twice; status register 1 then has 111 in its top bits. A stock
* 9918A sees these as registers 1, 7 and 2, so all are restored.
*----------------------------------------------------------
F18C3  MOV  R11,R10
       CLR  @F18FLG
       LI   R0,>B91C
       BL   @VREG              ; write VDP register
       BL   @VREG              ; write VDP register
       LI   R0,>8F01           ; read status register 1
       BL   @VREG              ; write VDP register
       MOVB @VDPSTA,R0         ; first read clears stock flags
       MOVB @VDPSTA,R0         ; read VDP status (clears flags)
       ANDI R0,>E000
       CI   R0,>E000
       JNE  F18RS3
       SETO @F18FLG
F18RS3 LI   R0,>8F00
       BL   @VREG              ; write VDP register
       LI   R0,>B280           ; F18A reset, which also locks it
       BL   @VREG              ; write VDP register
       LI   R0,>8000
       BL   @VREG              ; write VDP register
       LI   R0,>81F0
       BL   @VREG              ; write VDP register
       LI   R0,>8200
       BL   @VREG              ; write VDP register
       LI   R0,>8401
       BL   @VREG              ; write VDP register
       LI   R0,>87F4
       BL   @VREG              ; write VDP register
       B    *R10

MSG_P3 STRI 'PASS [F18A]'
       EVEN
MSG_X3 STRI 'FAIL [F18A]'
       EVEN

       BANK 4


*----------------------------------------------------------
* Summary: fetch counters from VRAM, check each row adds up, print the
* score.
*----------------------------------------------------------
* NOTES:
* The score is 9900 minus the points lost, not below zero. The
* percentage is score / 99 rounded down. Each category's
* pass+fail+skip must equal its entry in EXPT, otherwise "?" is shown
* and no score: that means a test did not complete or the VRAM
* counters were damaged.
*----------------------------------------------------------
SUMM   MOV  R11,R14
       CLR  R0                ; fetch the counters from VRAM
       MOVB R0,@VDPWA
       LI   R0,>0400
       MOVB R0,@VDPWA
       LI   R1,TALLY
       LI   R2,48
!      MOVB @VDPRD,*R1+
       DEC  R2
       JNE  -!
       MOVB @VDPRD,@LOSSV
       MOVB @VDPRD,@LOSSV+1
       CLR  @BADF
       BL   @CLS              ; clear the screen
       LI   R0,1*40+11
       LI   R9,MSG_S1
       BL   @PRMSG            ; print the string at R9
       LI   R0,4*40
       LI   R9,MSG_S2
       BL   @PRMSG            ; print the string at R9
       CLR  R5                ; total pass
       CLR  R6                ; total fail
       CLR  R8                ; total skip
       CLR  R7                ; page number
       LI   R15,6*40
       LI   R12,SLAB
       LI   R13,TALLY
SLINE  MOV  R15,R0
       MOV  *R12+,R9
       BL   @PRMSG            ; print the string at R9
       A    *R13,R5
       A    @2(R13),R6
       A    @4(R13),R8
       BL   @ROW3             ; three columns from R13
       MOV  *R13,R0           ; does the row add up?
       A    @2(R13),R0
       A    @4(R13),R0
       MOV  R7,R1
       SLA  R1,1
       C    R0,@EXPT(R1)
       JEQ  !
       SETO @BADF
       LI   R0,>3F00          ; '?'
       MOVB R0,@VDPWD
!
       AI   R13,6
       AI   R15,40
       INC  R7
       CI   R7,8
       JNE  SLINE

* Add timing-test results into the grand totals before printing TOTAL.
       LI   R0,15              ; 13 instruction tests + CART + video frame
       S    @TMCOUNT,R0
       MOV  R0,@TMFAIL
       CLR  @TMSKIP
       A    @TMCOUNT,R5
       A    @TMFAIL,R6
       A    @TMSKIP,R8

       AI   R15,40            ; totals line
       MOV  R15,R0
       LI   R9,MSG_TOT
       BL   @PRMSG            ; print the string at R9
       MOV  R5,@TALLY
       MOV  R6,@TALLY+2
       MOV  R8,@TALLY+4
       LI   R13,TALLY
       BL   @ROW3

       LI   R0,18*40+2
       LI   R9,MSG_SC
       BL   @PRMSG            ; print the string at R9
       MOV  @BADF,R0          ; bad counters: no score
       JEQ  !
       LI   R9,MSG_NA
       LI   R0,18*40+6
       BL   @PRMSG            ; print the string at R9
       B    @FOOT
!      LI   R0,9900           ; score = 9900 - points lost
       C    @LOSSV,R0
       JH   !
       S    @LOSSV,R0
       JMP  SHSC
!      CLR  R0
SHSC   MOV  R0,R5             ; keep the score (PRNUM trashes R0-R4)
       BL   @PRNUM
       LI   R0,18*40+22
       LI   R9,MSG_OF
       BL   @PRMSG            ; print the string at R9
       CLR  R1                ; percentage = score / 99, rounded down
       MOV  R5,R2             ; so 100% means a full 9900
       LI   R0,99
       DIV  R0,R1             ; R1 = 0..100
       LI   R0,18*40+30
       LI   R9,MSG_LP
       BL   @PRMSG            ; R1 survives; digits follow on
       CI   R1,100
       JNE  !
       LI   R0,>3100          ; '1', leaving 00
       MOVB R0,@VDPWD
       LI   R0,>3000
       MOVB R0,@VDPWD
       MOVB R0,@VDPWD
       JMP  PCEND
!      MOV  R1,R2
       CLR  R1
       LI   R0,10
       DIV  R0,R1             ; R1 = tens, R2 = ones
       MOV  R1,R1
       JEQ  !                 ; no leading zero
       SLA  R1,8
       AI   R1,>3000
       MOVB R1,@VDPWD
!      SLA  R2,8
       AI   R2,>3000
       MOVB R2,@VDPWD
PCEND  LI   R0,>2500          ; '%'
       MOVB R0,@VDPWD
       LI   R0,>2900          ; ')'
       MOVB R0,@VDPWD
       LI   R0,14*40
       LI   R9,MSG_TMP
       BL   @PRMSG            ; print the string at R9
       LI   R13,TMCOUNT       ; pass, fail, skip columns
       LI   R15,14*40
       BL   @ROW3
       LI   R0,20*40+6
       LI   R9,MSG_NS
       BL   @PRMSG             ; print the string at R9
FOOT   LI   R0,22*40+10
       LI   R9,MSG_V1
       BL   @PRMSG             ; print the string at R9
       LI   R0,23*40+7
       LI   R9,MSG_V2
       BL   @PRMSG             ; print the string at R9

* Leave the summary screen displayed until FCTN + '=' (QUIT).
* Column 0 has FCTN on row bit 4 and '=' on row bit 0.
* STCR with an 8-bit count places the row bits in the high byte.
SUMWAIT
       CLR  R12
       SBO  0                 ; select 9901 I/O mode
       SBZ  15                ; all I/O pins back to inputs
       SBZ  0                 ; keyboard scan mode
       LI   R12,>0006
       CLR  R1
       LDCR R1,12             ; keyboard interrupt masks off
       CLR  R12
       SBO  21                ; release alpha lock line
SUMLOOP
       LI   R12,>0024         ; select keyboard column 0
       CLR  R1
       LDCR R1,3
       LI   R12,>0006         ; read keyboard rows
       SETO R2
       STCR R2,8
       ANDI R2,>1100          ; FCTN (bit 4) + '=' (bit 0)
       JEQ  SUMQUIT           ; both keys are pressed (active low)
       JMP  SUMLOOP
SUMQUIT
       BLWP @>0000            ; console cold-start vector -> master title screen

* Print pass, fail, skip from (R13) at column 24 of row R15
ROW3   MOV  R11,@RUNRET
       MOV  R15,R0
       AI   R0,22+VDPWM
       MOVB @R0LB,@VDPWA
       MOVB R0,@VDPWA
       MOV  *R13,R0
       BL   @PRNUM
       MOV  @2(R13),R0
       BL   @PRNUM
       MOV  @4(R13),R0
       BL   @PRNUM
       MOV  @RUNRET,R11
       RT

* Print R0 right-aligned in 5 columns. Trashes R0-R4

*----------------------------------------------------------
* Print R0 in decimal, right-justified in 5 columns.
*----------------------------------------------------------
PRNUM  MOV  R0,R2
       LI   R4,10
       LI   R3,TMP+5
PN1    CLR  R1
       DIV  R4,R1             ; R1 = quotient, R2 = digit
       SLA  R2,8
       AI   R2,>3000
       DEC  R3
       MOVB R2,*R3
       MOV  R1,R2
       JNE  PN1
       LI   R2,>2000
PN2    CI   R3,TMP
       JEQ  PN3
       DEC  R3
       MOVB R2,*R3
       JMP  PN2
PN3    LI   R2,5
!      MOVB *R3+,@VDPWD
       DEC  R2
       JNE  -!
       RT

SLAB   DATA L0,L1,L2,L3,L4,L5,L6,L7
L0     STRI 'OPCODES'
       EVEN
L1     STRI 'CPU BEHAVIOR'
       EVEN
L2     STRI 'MEMORY AND QUIRKS'
       EVEN
L7     STRI 'SPEECH SYNTHESIZER'
       EVEN
L6     STRI 'TMS9918 VDP'
       EVEN
L5     STRI 'CRU AND CONTROL OPS'
       EVEN
L4     STRI 'ADDRESSING MODES'
       EVEN
L3     STRI 'GROM, VDP, INTERRUPT'
       EVEN
MSG_S1 STRI 'ACID TEST RESULTS'
       EVEN
MSG_S2 STRI 'CATEGORY               PASS FAIL SKIP'
       EVEN
MSG_TOT STRI 'TOTAL'
       EVEN
MSG_TMP STRI 'TIMING TESTS'
       EVEN
MSG_SC STRI 'TI99/4A SCORE: '
       EVEN
MSG_OF STRI ' OF 9900'
       EVEN
MSG_LP STRI ' ('
       EVEN
MSG_NS STRI 'SKIPPED TESTS ARE NOT SCORED'
       EVEN
MSG_V1 STRI 'TI-ACID VERSION 1.0'
       EVEN
MSG_V2 STRI 'AI WRANGLING BY WAVEMOTION'
       EVEN
MSG_NA STRI '? COUNTS CORRUPT - NO SCORE'
       EVEN

*----------------------------------------------------------
* Number of tests in each category, used to detect damaged counters.
*----------------------------------------------------------
EXPT   DATA 40,37,18,16,36,21,22,6
       EVEN

***********************************************************
* BANK 5 - addressing-mode matrix
* Each case is built in RAM, entered with RTWP to force the
* status, and run twice. Registers, both buffers and status
* are folded into a signature. See gen_expected.py.
***********************************************************
       BANK 5

CODE   EQU  >8360             ; 3 words + B @BACK
MRET   EQU  >836A
MRES   EQU  >836C
SBUF   EQU  >8370
DBUF   EQU  >8378


*----------------------------------------------------------
* Page 5: every general addressing mode. Cases come from matrix.asm.
*----------------------------------------------------------
* NOTES:
* Each cell on screen is one instruction group: OK, NO! or --
* (skipped). After NO! come two hex words: the number of failing
* cases, then the first failing opcode word. Disassemble that opcode
* to get the instruction and the two addressing modes. A failing group
* costs 100 points.
* For the hand written B, BL, BLWP and XOP groups the second word is a
* mask of the bad modes instead.
*----------------------------------------------------------
MATRIX MOV  R11,@RUNRET
       BL   @CLS               ; clear the screen
       CLR  R0
       LI   R9,MSG_T5
       BL   @PRMSG             ; print the string at R9
       LI   R0,>0460
       MOV  R0,@CODE+6
       LI   R0,BACK
       MOV  R0,@CODE+8
       LI   R7,GROUPS
       LI   R8,80             ; 20 columns per cell
GRP    MOV  R8,R0
       BL   @SETPOS
       LI   R2,4
!      MOVB *R7+,@VDPWD
       DEC  R2
       JNE  -!
       CLR  R5                ; first failing opcode
       CLR  R6                ; failures
       MOV  *R7+,R10
       JNE  CASE
       MOV  *R7+,R9           ; hand-written group
       BL   *R9
       JMP  SHOWG
CASE   CLR  R12               ; signature
       LI   R15,>DC00
       BL   @RUN
       LI   R15,>2000
       BL   @RUN
       C    R12,@12(R7)
       JEQ  !
       INC  R6
       MOV  R5,R5
       JNE  !
       MOV  *R7,R5             ; remember the first failing opcode
!      AI   R7,14
       DEC  R10
       JNE  CASE
SHOWG
       LI   R9,MSG_GSK
       LI   R1,VTAL+28
       CI   R6,>FFFF
       JEQ  GPUT
       LI   R9,MSG_GOK
       LI   R1,VTAL+24
       MOV  R6,R6
       JEQ  GPUT
       LI   R9,MSG_GNO
       LI   R2,100            ; penalty per broken instruction
       LI   R1,VLOSS
       BL   @ADDV
       LI   R1,VTAL+26
GPUT   BL   @BUMP
       MOV  R8,R0
       AI   R0,4
       BL   @SETPOS
       LI   R2,4
!      MOVB *R9+,@VDPWD
       DEC  R2
       JNE  -!
       MOV  R6,R0
       JEQ  GNEXT
       CI   R0,>FFFF
       JEQ  GNEXT
       MOV  R5,R9
       LI   R5,VDPWD
       BL   @PRHEX            ; how many failed
       MOV  R9,R0
       BL   @PRHEX            ; first failing opcode
GNEXT  AI   R8,20
       CI   R7,GEND
       JEQ  !
       B    @GRP
!
MXDONE MOV  @RUNRET,R11
       RT


*----------------------------------------------------------
* Run one case: copy the instruction to RAM, load registers and
* buffers, enter with
* RTWP to force the flags, then fold registers, buffers and ST into a
* signature (R12).
*----------------------------------------------------------
* NOTES:
* HOW THE SIGNATURE IS BUILT, if you want to reproduce it in your own
* test harness:
* start with R12 = 0 (once per case, covering both runs, entered with
* ST = >DC00 and then >2000).
* For each value in the order R1, R2, R3, SBUF, SBUF+2, DBUF, DBUF+2,
* ST AND >FC00: rotate R12 left by one bit (SRC R12,15), then XOR the
* value into R12.
* The result is compared with the signature stored in matrix.asm.
*----------------------------------------------------------
RUN    MOV  R11,@MRET
       MOV  *R7,@CODE
       MOV  @2(R7),@CODE+2
       MOV  @4(R7),@CODE+4
       MOV  @6(R7),R1
       MOV  @8(R7),R2
       MOV  @10(R7),@SBUF
       LI   R0,>7F02
       MOV  R0,@SBUF+2
       LI   R0,>7FFF
       MOV  R0,@DBUF
       LI   R0,>00F0
       MOV  R0,@DBUF+2
       LI   R3,2
       LI   R4,2
       LI   R13,>8300
       LI   R14,CODE
       RTWP
BACK   STST R0
       ANDI R0,>FC00
       SRC  R12,15
       XOR  R1,R12
       SRC  R12,15
       XOR  R2,R12
       SRC  R12,15
       XOR  R3,R12
       SRC  R12,15
       XOR  @SBUF,R12
       SRC  R12,15
       XOR  @SBUF+2,R12
       SRC  R12,15
       XOR  @DBUF,R12
       SRC  R12,15
       XOR  @DBUF+2,R12
       SRC  R12,15
       XOR  R0,R12
       MOV  @MRET,R11
       RT

* ---- B, BL, BLWP, XOP: R6 = failures, R5 = mask of modes
* mode bits: >01 *Rn  >02 *Rn+  >04 @addr  >08 @addr(Rn)
BAD    INC  R6                ; R0 = mode bit
       SOC  R0,R5
       RT


*----------------------------------------------------------
* B in four addressing modes. R6=failures, R5=mask of bad modes.
*----------------------------------------------------------
MXB    MOV  R11,R10
       LI   R1,B1
       B    *R1
       LI   R0,1
       BL   @BAD
B1     LI   R1,B2
       B    *R1+
       JMP  !
B2     CI   R1,B2+2
       JEQ  B3
!      LI   R0,2
       BL   @BAD
B3     B    @B4
       LI   R0,4
       BL   @BAD
B4     LI   R4,2
       B    @B5-2(R4)
       LI   R0,8
       BL   @BAD
B5     B    *R10


*----------------------------------------------------------
* BL in four modes, checking R11.
*----------------------------------------------------------
MXBL   MOV  R11,R10
       LI   R1,L1A
       BL   *R1
R1A    JMP  !
L1A    CI   R11,R1A
       JEQ  K2
!      LI   R0,1
       BL   @BAD
K2     LI   R1,L2A
       BL   *R1+
R2A    JMP  !
L2A    CI   R11,R2A
       JNE  !
       CI   R1,L2A+2
       JEQ  K3
!      LI   R0,2
       BL   @BAD
K3     BL   @L3A
R3A    JMP  !
L3A    CI   R11,R3A
       JEQ  K4
!      LI   R0,4
       BL   @BAD
K4     LI   R4,2
       BL   @L4A-2(R4)
R4A    JMP  !
L4A    CI   R11,R4A
       JEQ  K5
!      LI   R0,8
       BL   @BAD
K5     B    *R10

MVEC   DATA >83A0,MSUB
MSUB   INC  *R13              ; bump the caller's R0
       RTWP

*----------------------------------------------------------
* BLWP in four modes.
*----------------------------------------------------------
MXBLWP MOV  R11,R10
       CLR  R0
       LI   R1,MVEC
       BLWP *R1
       CI   R0,1
       JEQ  !
       LI   R0,1
       BL   @BAD
!      CLR  R0
       BLWP *R1+
       CI   R0,1
       JNE  !
       CI   R1,MVEC+2
       JEQ  W3
!      LI   R0,2
       BL   @BAD
W3     CLR  R0
       BLWP @MVEC
       CI   R0,1
       JEQ  W4
       LI   R0,4
       BL   @BAD
W4     CLR  R0
       LI   R4,2
       BLWP @MVEC-2(R4)
       CI   R0,1
       JEQ  W5
       LI   R0,8
       BL   @BAD
W5     B    *R10

* XOP 2: R11 must be the source address in every mode.
* mode bits: >01 Rn >02 *Rn >04 *Rn+ >08 @addr >10 @addr(Rn)
XH     MOV  R11,@MRES
       RTWP

*----------------------------------------------------------
* XOP 2 in five modes, checking the source address placed in R11.
*----------------------------------------------------------
MXXOP  MOV  R11,R10
       MOV  @>0048,R0
       CI   R0,>83A0
       JNE  XNONE
       MOV  @>004A,R0
       CI   R0,>8300
       JNE  XNONE
       MOV  R10,R9
       LI   R0,XOUT
       LI   R1,BANK5
       BL   @WDARM
       LI   R0,>0460
* Same trap as T_XOP: a core using vector >0002 lands at >83C0.
       MOV  R0,@>83C0         ; B @XTRP2
       LI   R0,XTRP2
       MOV  R0,@>83C2
       LI   R0,>0460
       LI   R1,XH
       LI   R2,SBUF
       LI   R4,2
       XOP  R2,2
       LI   R3,1
       LI   R12,>8304
       BL   @XCHK
       XOP  *R2,2
       LI   R3,2
       LI   R12,SBUF
       BL   @XCHK
       XOP  *R2+,2
       LI   R3,4
       BL   @XCHK
       CI   R2,SBUF+2
       JEQ  !
       SOC  R3,R5
       INC  R6
!      XOP  @SBUF,2
       LI   R3,8
       BL   @XCHK
       XOP  @SBUF-2(R4),2
       LI   R3,16
       BL   @XCHK
       BL   @WDOFF            ; disarm the watchdog
       CLR  @>83C2            ; remove the trap
       B    *R9
XTRP2  LWPI >8300             ; wrong vector: get our registers back
       BL   @WDOFF
XOUT   CLR  @>83C2
       LI   R6,5              ; hung
       LI   R5,>FFFF
       B    *R9
XNONE  SETO R6
       B    *R10
XCHK   C    @MRES,R12
       JEQ  !
       SOC  R3,R5
       INC  R6
!      RT

MSG_T5 STRI 'ADDRESSING MODES'
MSG_GOK TEXT " OK "
MSG_GNO TEXT " NO!"
MSG_GSK TEXT " -- "
       EVEN
       COPY "matrix.asm"

***********************************************************
* BANK 6 - CRU and the remaining opcodes
* 9901 pins P0-P5 (CRU bits 16-21, R12 >0020) are used as
* read-back storage: an output pin reads as last written.
* >1800 is an unused CRU area.
***********************************************************
       BANK 6


*----------------------------------------------------------
* Page 6: CRU and remaining opcodes.
*----------------------------------------------------------
SUITE6 MOV  R11,@RUNRET
       LI   R0,VTAL+30
       MOV  R0,@CATP
       CLR  R12
       SBZ  0                  ; 9901 I/O mode
       BL   @CLS               ; clear the screen
       CLR  R0
       LI   R9,MSG_T6
       BL   @PRMSG             ; print the string at R9
       LI   R7,CTAB
       LI   R8,80
       B    @NEXT              ; run this page's test table


*----------------------------------------------------------
* Point R12 at 9901 pin P0 (CRU bit 16).
*----------------------------------------------------------
* NOTES:
* 9901 pins P0-P5 are used as scratch storage: once written they are
* outputs and read back the last value.
*----------------------------------------------------------
PINS   LI   R12,>0020         ; base = P0
       RT


*----------------------------------------------------------
* SBO SBZ TB ON 9901 PINS
* SBO, SBZ and TB on 9901 output pins P0-P5 read back what was
* written. Expects 12 good reads.
* If it fails: Output pins cannot be read back.
*----------------------------------------------------------
* NOTES:
* R3 = number of correct read-backs out of 12: each pin set then
* cleared.
*----------------------------------------------------------
C_BIT  CLR  R3                ; good reads, expect 12
       LI   R12,>0020
CB1    SBO  0
       TB   0
       JNE  !
       INC  R3
!      SBZ  0
       TB   0
       JEQ  !
       INC  R3
!      INCT R12
       CI   R12,>002C
       JNE  CB1
       LI   R4,12
       RT


*----------------------------------------------------------
* SBO SBZ KEEP STATUS
* SBO and SBZ leave the status register alone.
* If it fails: Single-bit CRU writes change flags.
*----------------------------------------------------------
* NOTES:
* R3 = flags after SBO/SBZ, R4 = flags before. TB does change EQ; SBO
* and SBZ must not.
*----------------------------------------------------------
C_ST   LI   R12,>0020
       C    R12,R12
       STST R5
       SBO  0
       SBZ  0
       STST R3
       ANDI R3,>FC00
       MOV  R5,R4
       ANDI R4,>FC00
       RT


*----------------------------------------------------------
* CRU DISPLACEMENT SIGNED
* The CRU bit offset is a signed 8-bit displacement from R12.
* If it fails: Negative offsets mishandled.
*----------------------------------------------------------
* NOTES:
* The operand of SBO, SBZ and TB is a signed byte added to R12 divided
* by 2. R3 = correct bits out of 2.
*----------------------------------------------------------
C_DISP LI   R12,>0024         ; bit 18
       CLR  R3
       SBZ  -2
       SBZ  1
       SBO  -2                ; bit 16
       SBO  1                 ; bit 19
       LI   R12,>0020
       TB   0
       JNE  !
       INC  R3
!      TB   3
       JNE  !
       INC  R3
!      LI   R4,2
       RT


*----------------------------------------------------------
* R12 UNUSED BITS IGNORED
* R12 bit 15 and bits 0-2 do not take part in the CRU address.
* If it fails: R12 not masked.
*----------------------------------------------------------
C_R12  LI   R12,>0020
       SBZ  0
       LI   R12,>E021         ; same CRU bit
       SBO  0
       LI   R12,>0020
       CLR  R3
       TB   0
       JNE  !
       INC  R3
!      LI   R4,1
       RT


*----------------------------------------------------------
* 9901 REPEATS EVERY 32
* The 9901 repeats every 32 CRU bits.
* If it fails: 9901 decoded at one place only.
*----------------------------------------------------------
C_MIR  CLR  R12
       SBZ  16
       LI   R12,>0040         ; 32 bits higher
       SBO  16
       CLR  R12
       CLR  R3
       TB   16
       JNE  !
       INC  R3
!      LI   R4,1
       RT


*----------------------------------------------------------
* LDCR SENDS LSB FIRST
* LDCR sends the least significant bit to the lowest CRU address.
* If it fails: Bit order reversed.
*----------------------------------------------------------
* NOTES:
* R3 = bit pattern seen on pins P0-P4, lowest pin = >01. Expected
* >000D.
*----------------------------------------------------------
C_LSB  MOV  R11,R9
       BL   @PINS
       LI   R1,>0D00
       LDCR R1,5
       CLR  R3
       TB   0
       JNE  !
       ORI  R3,1
!      TB   1
       JNE  !
       ORI  R3,2
!      TB   2
       JNE  !
       ORI  R3,4
!      TB   3
       JNE  !
       ORI  R3,8
!      TB   4
       JNE  !
       ORI  R3,16
!      LI   R4,>000D
       B    *R9


*----------------------------------------------------------
* STCR PADS WITH ZEROS
* STCR of fewer than 8 bits right-justifies, zero fills, and leaves
* the other register byte.
* If it fails: Unused bits not cleared.
*----------------------------------------------------------
* NOTES:
* Transfers of 1-8 bits use the HIGH byte of the register. R3 =
* register after STCR: >1F in the high byte, >AA kept in the low byte.
*----------------------------------------------------------
C_PAD  MOV  R11,R9
       BL   @PINS
       LI   R1,>3F00
       LDCR R1,6
       LI   R3,>AAAA
       STCR R3,5
       LI   R4,>1FAA          ; other byte untouched
       B    *R9


*----------------------------------------------------------
* LDCR STCR 1 TO 6 BITS
* LDCR/STCR round trips for counts 1-6.
* If it fails: A particular bit count is wrong.
*----------------------------------------------------------
* NOTES:
* The LDCR/STCR instruction is built in R6/R10 and run with X. The bit
* count is in bits 6-9 of the opcode. R3 = counts that round tripped,
* out of 6.
*----------------------------------------------------------
C_CNT  MOV  R11,R9
       BL   @PINS
       CLR  R3
       LI   R5,1              ; bit count
CC1    CLR  R1
       LDCR R1,6
       LI   R1,>2D00
       MOV  R5,R6
       SLA  R6,6
       MOV  R6,R10
       ORI  R6,>3001          ; LDCR R1,n
       ORI  R10,>3402         ; STCR R2,n
       X    R6
       SETO R2
       X    R10
       MOV  R5,R0
       LI   R4,>00FF
       SLA  R4,0              ; ones from bit n up (R0 = n)
       SWPB R4
       LI   R1,>2D00
       SZC  R4,R1
       SRL  R2,8
       SRL  R1,8
       C    R1,R2
       JNE  !
       INC  R3
!      INC  R5
       CI   R5,7
       JNE  CC1
       LI   R4,6
       B    *R9


*----------------------------------------------------------
* STCR 1 TO 8 ON KEY ROWS
* STCR of 1-8 bits from idle keyboard rows returns all ones. Do not
* hold a key.
* If it fails: Wrong count handling on input, or a key held.
*----------------------------------------------------------
* NOTES:
* Unused keyboard lines read 1. R3 = counts (1-8) that returned that
* many one bits, out of 8.
*----------------------------------------------------------
C_ROWS MOV  R11,R9
       LI   R12,>0024
       CLR  R1
       LDCR R1,3              ; keyboard column 0
       LI   R12,>002A
       SBO  0                 ; alpha lock line released
       LI   R12,>0006
       CLR  R1
CR0    SETO R2                ; wait for all keys up
       STCR R2,8
       CI   R2,>FFFF
       JEQ  CR1
       DEC  R1
       JNE  CR0
CR1    CLR  R3
       LI   R5,1
CR2    MOV  R5,R6
       SLA  R6,6
       ORI  R6,>3402          ; STCR R2,n
       CLR  R2
       X    R6
       LI   R4,1
       MOV  R5,R0
       SLA  R4,0
       DEC  R4
       CI   R5,8
       JNE  !
       LI   R4,>00FF
!      SWPB R4
       C    R2,R4
       JNE  !
       INC  R3
!      INC  R5
       CI   R5,9
       JNE  CR2
       LI   R4,8
       B    *R9


*----------------------------------------------------------
* LDCR *R+ STEPS 1 OR 2
* LDCR *R+ steps 1 for up to 8 bits, 2 for 9-16.
* If it fails: Wrong autoincrement.
*----------------------------------------------------------
* NOTES:
* A count of 0 means 16 bits. R3 = total pointer movement: 1 + 2 + 2 =
* 5.
*----------------------------------------------------------
C_LINC LI   R12,>1800
       LI   R1,TMP
       CLR  @TMP
       CLR  @TMP+2
       CLR  @TMP+4
       LDCR *R1+,8
       LDCR *R1+,9
       LDCR *R1+,0            ; 16 bits
       MOV  R1,R3
       S    @CTMP,R3
       LI   R4,5
       RT

*----------------------------------------------------------
* STCR *R+ STEPS 1 OR 2
* STCR *R+ steps 1 or 2 likewise.
* If it fails: Wrong autoincrement.
*----------------------------------------------------------
C_SINC LI   R12,>1800
       LI   R1,TMP
       STCR *R1+,8
       STCR *R1+,9
       STCR *R1+,0
       MOV  R1,R3
       S    @CTMP,R3
       LI   R4,5
       RT
CTMP   DATA TMP

* each mode writes a different value and reads it back

*----------------------------------------------------------
* LDCR ALL 5 MODES
* LDCR with each general addressing mode. Expects 5.
* If it fails: A source mode is broken.
*----------------------------------------------------------
C_LMOD MOV  R11,R9
       BL   @PINS
       CLR  R3
       LI   R2,>1100
       LDCR R2,5
       BL   @CHK
       DATA >1100
       LI   R1,TMP
       LI   R0,>1200
       MOV  R0,@TMP
       LDCR *R1,5
       BL   @CHK
       DATA >1200
       LI   R0,>0900
       MOV  R0,@TMP
       LDCR *R1+,5
       BL   @CHK
       DATA >0900
       LI   R0,>0600
       MOV  R0,@TMP
       LDCR @TMP,5
       BL   @CHK
       DATA >0600
       LI   R0,>1B00
       MOV  R0,@TMP
       LI   R4,2
       LDCR @TMP-2(R4),5
       BL   @CHK
       DATA >1B00
       LI   R4,5
       B    *R9
* count a match if the pins hold the word after the BL
CHK    CLR  R6
       STCR R6,5
       C    R6,*R11+
       JNE  !
       INC  R3
!      RT


*----------------------------------------------------------
* STCR ALL 5 MODES
* STCR with each general addressing mode. Expects 5.
* If it fails: A destination mode is broken.
*----------------------------------------------------------
C_SMOD MOV  R11,R9
       BL   @PINS
       LI   R1,>1300
       LDCR R1,5
       CLR  R3
       CLR  R2
       STCR R2,5
       CI   R2,>1300
       JNE  !
       INC  R3
!      LI   R1,TMP
       CLR  @TMP
       STCR *R1,5
       BL   @CHKT
       CLR  @TMP
       STCR *R1+,5
       BL   @CHKT
       CLR  @TMP
       STCR @TMP,5
       BL   @CHKT
       CLR  @TMP
       LI   R4,2
       STCR @TMP-2(R4),5
       BL   @CHKT
       LI   R4,5
       B    *R9
CHKT   MOV  @TMP,R0
       CI   R0,>1300
       JNE  !
       INC  R3
!      RT


*----------------------------------------------------------
* LDCR BYTE AT ODD ADDRESS
* Byte LDCR from an odd address takes the low byte.
* If it fails: Even byte used.
*----------------------------------------------------------
* NOTES:
* With a count of 8 or less the source is a BYTE operand, so an odd
* address is meaningful.
*----------------------------------------------------------
C_ODD  MOV  R11,R9
       BL   @PINS
       LI   R0,>0015
       MOV  R0,@TMP
       LDCR @TMP+1,5
       CLR  R3
       STCR R3,5
       LI   R4,>1500
       B    *R9


*----------------------------------------------------------
* LDCR BYTE STATUS, PARITY
* Byte LDCR sets L>, A>, EQ and odd parity.
* If it fails: LDCR status wrong.
*----------------------------------------------------------
* NOTES:
* For 1-8 bits, status compares the byte with zero and sets OP from
* its parity. R3 packs both checks into one word.
*----------------------------------------------------------
C_LST  LI   R12,>1800
       LI   R1,>0100
       LDCR R1,8
       STST R3
       ANDI R3,>E400          ; L> A> and odd parity
       LI   R1,>0000
       LDCR R1,8
       STST R5
       ANDI R5,>2000          ; EQ
       SRL  R5,8
       SOC  R5,R3
       LI   R4,>C420
       RT


*----------------------------------------------------------
* LDCR WORD STATUS
* Word LDCR sets L> and A>.
* If it fails: LDCR status wrong.
*----------------------------------------------------------
C_LSTW LI   R12,>1800
       LI   R1,>0001
       LDCR R1,9
       STST R3
       ANDI R3,>E000
       LI   R4,>C000
       RT


*----------------------------------------------------------
* STCR STATUS, PARITY
* STCR sets flags and parity from the stored byte.
* If it fails: STCR status wrong.
*----------------------------------------------------------
C_SST  MOV  R11,R9
       BL   @PINS
       LI   R1,>0100
       LDCR R1,5
       CLR  R2
       STCR R2,5
       STST R3
       ANDI R3,>E400
       LI   R4,>C400
       B    *R9


*----------------------------------------------------------
* 9901 TIMER COUNTS DOWN
* The 9901 clock mode decrementer counts down.
* If it fails: Timer missing or frozen.
*----------------------------------------------------------
* NOTES:
* 9901 clock mode: CRU bit 0 = 1. Bits 1-14 load the decrementer,
* which counts down every 64 CPU clocks (about 21.3 microseconds).
* Writing 1 to bit 0 again latches a readable copy. The timing page
* depends on this.
*----------------------------------------------------------
C_TIM  CLR  R12
       SBZ  3                 ; no timer interrupt
       LI   R1,>7FFF          ; clock mode + >3FFF
       LDCR R1,15
       SBZ  0                 ; start
       LI   R1,200
!      DEC  R1
       JNE  -!
       SBO  0                 ; freeze the read register
       STCR R2,15
       SBZ  0
       LI   R1,200
!      DEC  R1
       JNE  -!
       SBO  0
       STCR R5,15
       LI   R1,>0001          ; clock value 0 stops it
       LDCR R1,15
       SBZ  0
       SRL  R2,1
       SRL  R5,1
       CLR  R3
       C    R5,R2             ; later reading is lower
       JHE  !
       INC  R3
!      LI   R4,1
       RT


*----------------------------------------------------------
* CKON CKOF LREX HARMLESS
* CKON, CKOF and LREX change no registers or status.
* If it fails: External instructions have side effects or are illegal.
*----------------------------------------------------------
* NOTES:
* These only output a code on the CRU address lines on the TI-99/4A.
*----------------------------------------------------------
C_EXT  LI   R1,>1234
       C    R1,R1
       STST R5
       CKON
       CKOF
       LREX
       STST R6
       CLR  R3
       C    R5,R6
       JNE  !
       CI   R1,>1234
       JNE  !
       INC  R3
!      LI   R4,1
       RT


*----------------------------------------------------------
* STWP STORES WP
* STWP returns the workspace pointer.
* If it fails: STWP wrong.
*----------------------------------------------------------
* NOTES:
* R3 = >83A0, the workspace in use when STWP ran.
*----------------------------------------------------------
C_STWP LWPI >83A0
       STWP R3
       MOV  R3,@TMP
       LWPI >8300
       MOV  @TMP,R3
       LI   R4,>83A0
       RT

MSG_T6 STRI 'CRU AND CONTROL OPCODES        GOT  EXP'
       EVEN
*----------------------------------------------------------
* 9901 TIMER INTERRUPTS
* Loads a 5 ms timer, enables CRU bit 3 and waits at LIMI 1.
* R3 = 1 if the interrupt arrived, 0 after about 70 ms.
* If it fails: the timer counts but never interrupts.
*
* The console ISR at >0900 tests bit >20 of >83FD. When set,
* it takes the cassette timer path at >1404: SBO 3 (which
* acknowledges the timer), then, if >83E2 is negative, it
* returns to the address held in >83EC. That is how this test
* hears about the interrupt. A core that does not clear the
* interrupt on that SBO 3 will loop here.
*----------------------------------------------------------
C_TINT MOV  R11,R9
       CLR  @>83C4
       MOV  @>83E2,@TMP       ; save the GPL workspace words
       MOV  @>83EC,@TMP+2
       MOV  @>83FC,@TMP+4
       SOC  @K0020,@>83FC     ; select the timer path
       SETO @>83E2            ; "return to >83EC"
       LI   R0,TINOK
       MOV  R0,@>83EC
       CLR  R3
       CLR  R12
       SBZ  1                 ; no external interrupt
       SBZ  2                 ; no VDP interrupt
       LI   R0,>0201          ; clock mode, count >100
       LDCR R0,15
       SBZ  0                 ; back to interrupt mode
       SBO  3                 ; clear old request, enable
       LI   R2,>2000
       LIMI 1
!      DEC  R2
       JNE  -!
       JMP  TINEND
TINOK  LIMI 0
       INC  R3
TINEND LIMI 0
       SBZ  3
       LI   R0,>0001          ; clock mode, count 0 = stopped
       LDCR R0,15
       SBZ  0
       SBO  1                 ; console defaults
       SBO  2
       MOV  @TMP,@>83E2
       MOV  @TMP+2,@>83EC
       MOV  @TMP+4,@>83FC
       LI   R4,1
       B    *R9
K0020  DATA >0020

CTAB
       DATA Z0,C_BIT,250
       DATA Z1,C_ST,50
       DATA Z2,C_DISP,50
       DATA Z3,C_R12,10
       DATA Z4,C_MIR,10
       DATA Z5,C_LSB,250
       DATA Z6,C_PAD,250
       DATA Z7,C_CNT,50
       DATA Z8,C_ROWS,250
       DATA Z9,C_LINC,50
       DATA Z10,C_SINC,50
       DATA Z11,C_LMOD,50
       DATA Z12,C_SMOD,50
       DATA Z13,C_ODD,50
       DATA Z14,C_LST,50
       DATA Z15,C_LSTW,50
       DATA Z16,C_SST,50
       DATA Z17,C_TIM,50
       DATA Z18,C_EXT,10
       DATA Z19,C_STWP,50
       DATA Z20,C_TINT,50
       DATA 0
Z20    TEXT '9901 TIMER INTERRUPTS     '
Z0     TEXT 'SBO SBZ TB ON 9901 PINS   '
Z1     TEXT 'SBO SBZ KEEP STATUS       '
Z2     TEXT 'CRU DISPLACEMENT SIGNED   '
Z3     TEXT 'R12 UNUSED BITS IGNORED   '
Z4     TEXT '9901 REPEATS EVERY 32     '
Z5     TEXT 'LDCR SENDS LSB FIRST      '
Z6     TEXT 'STCR PADS WITH ZEROS      '
Z7     TEXT 'LDCR STCR 1 TO 6 BITS     '
Z8     TEXT 'STCR 1 TO 8 ON KEY ROWS   '
Z9     TEXT 'LDCR *R+ STEPS 1 OR 2     '
Z10    TEXT 'STCR *R+ STEPS 1 OR 2     '
Z11    TEXT 'LDCR ALL 5 MODES          '
Z12    TEXT 'STCR ALL 5 MODES          '
Z13    TEXT 'LDCR BYTE AT ODD ADDRESS  '
Z14    TEXT 'LDCR BYTE STATUS, PARITY  '
Z15    TEXT 'LDCR WORD STATUS          '
Z16    TEXT 'STCR STATUS, PARITY       '
Z17    TEXT '9901 TIMER COUNTS DOWN    '
Z18    TEXT 'CKON CKOF LREX HARMLESS   '
Z19    TEXT 'STWP STORES WP            '
       EVEN

***********************************************************
       BANK 7


*----------------------------------------------------------
* Page 7: CPU edge cases.
*----------------------------------------------------------
SUITE7 MOV R11,@RUNRET
       LI   R0,VTAL+6
       MOV  R0,@CATP
       CLR  @>83C4             ; no user interrupt hook
       CLR  @>83C2             ; all console ISR features on
       BL   @CLS               ; clear the screen
       CLR  R0
       LI   R9,MSG_T7
       BL   @PRMSG             ; print the string at R9
       LI   R7,TAB7
       LI   R8,80
       B    @NEXT              ; run this page's test table


*----------------------------------------------------------
* MOV *R1+,R1
* MOV *R1+,R1: the loaded value replaces the stepped pointer.
* If it fails: Increment applied after the store.
*----------------------------------------------------------
* NOTES:
* Source autoincrement happens first, then the destination is written,
* so the loaded value >1357 is what remains in R1.
*----------------------------------------------------------
E_1    LI   R4,>1357
       MOV  R4,@TMP
       LI   R1,TMP
       MOV  *R1+,R1           ; loaded value wins over increment
       MOV  R1,R3
       RT

*----------------------------------------------------------
* MOV R1,*R1+
* MOV R1,*R1+: the source is read before the step.
* If it fails: Stepped value is stored.
*----------------------------------------------------------
E_2    CLR  @TMP
       LI   R1,TMP
       MOV  R1,*R1+           ; source read before the increment
       MOV  @TMP,R3
       LI   R4,TMP
       RT

*----------------------------------------------------------
* A *R1+,R1
* A *R1+,R1 adds to the stepped R1.
* If it fails: Operand order wrong.
*----------------------------------------------------------
E_3    LI   R0,>0100
       MOV  R0,@TMP
       LI   R1,TMP
       A    *R1+,R1
       MOV  R1,R3
       LI   R4,TMP+2+>0100
       RT

*----------------------------------------------------------
* RUN JUST-WRITTEN CODE
* Writes an instruction into RAM just ahead of execution and runs it.
* If it fails: Instructions are prefetched or cached.
*----------------------------------------------------------
* NOTES:
* The code at >8360 overwrites the instruction that is about to
* execute next. R3 = 1 means the NEW instruction (INC R3) ran. Cached
* or pre-decoded emulator cores must invalidate on writes.
*----------------------------------------------------------
E_4    LI   R0,>C802          ; MOV R2,@>8364
       MOV  R0,@>8360
       LI   R0,>8364
       MOV  R0,@>8362
       LI   R0,>0584          ; INC R4, to be overwritten
       MOV  R0,@>8364
       LI   R0,>045B
       MOV  R0,@>8366
       MOV  R11,R9
       CLR  R3
       CLR  R4
       LI   R2,>0583          ; INC R3
       BL   @>8360
       LI   R4,1
       B    *R9

*----------------------------------------------------------
* REGISTERS ARE MEMORY
* Writing >8306 changes R3.
* If it fails: Registers are cached outside memory.
*----------------------------------------------------------
* NOTES:
* The TMS9900 has no register file. R3 is the memory word at WP+6.
*----------------------------------------------------------
E_5    LI   R4,>2468
       MOV  R4,@>8306         ; that is R3
       RT

*----------------------------------------------------------
* INDEX ADDRESS WRAPS 64K
* @>FFFE(R1) wraps around 64K.
* If it fails: Indexed address not truncated to 16 bits.
*----------------------------------------------------------
E_6    LI   R4,>9ABC
       MOV  R4,@TMP
       LI   R1,TMP+2
       MOV  @>FFFE(R1),R3
       RT

*----------------------------------------------------------
* MPY >FFFF BY >FFFF
* >FFFF times >FFFF gives >FFFE0001.
* If it fails: MPY is signed or truncated.
*----------------------------------------------------------
E_7    LI   R1,>FFFF
       LI   R2,>FFFF
       MPY  R1,R2
       LI   R4,1              ; low word
       CI   R2,>FFFE          ; high word
       JEQ  !
       MOV  R2,R3
       LI   R4,>FFFE
!      EVEN
       RT

*----------------------------------------------------------
* DIV BY ZERO OVERFLOWS
* DIV by zero sets OV and changes nothing.
* If it fails: Divide by zero not handled.
*----------------------------------------------------------
E_8    CLR  R1
       CLR  R2
       LI   R3,>1234
       DIV  R1,R2
       JNO  !
       LI   R4,>1234
       RT
!      CLR  R3
       LI   R4,1
       RT

*----------------------------------------------------------
* DIV LARGEST QUOTIENT
* Largest legal quotient >FFFF with remainder >FFFE.
* If it fails: 32-bit divide overflows internally.
*----------------------------------------------------------
E_9    LI   R1,>FFFF
       LI   R2,>FFFE
       LI   R3,>FFFF
       DIV  R1,R2
       LI   R4,>FFFE          ; remainder
       CI   R2,>FFFF          ; quotient
       JEQ  !
       MOV  R2,R3
       LI   R4,>FFFF
!      RT

*----------------------------------------------------------
* DIV R15 SPILLS PAST WS
* DIV with R15 uses the word after the workspace for the remainder.
* If it fails: Register 16 wraps.
*----------------------------------------------------------
E_10   LI   R4,>000A
       MOV  R4,@>8320
       CLR  R15
       LI   R1,3
       DIV  R1,R15
       MOV  @>8320,R3         ; remainder
       LI   R4,1
       CI   R15,3
       JEQ  !
       MOV  R15,R3
       LI   R4,3
!      RT

*----------------------------------------------------------
* X OF AN X
* X of an X instruction executes the inner target.
* If it fails: Nested X not supported.
*----------------------------------------------------------
* NOTES:
* R1 holds "X R2" and R2 holds "INC R3", so one X leads to another.
*----------------------------------------------------------
E_11   LI   R1,>0482          ; X R2
       LI   R2,>0583          ; INC R3
       CLR  R3
       X    R1
       LI   R4,1
       RT

*----------------------------------------------------------
* OVERLAPPING WORKSPACES
* Workspaces two bytes apart share registers.
* If it fails: Workspaces are copied rather than addressed.
*----------------------------------------------------------
* NOTES:
* With WP = >83A2, R0 is the same memory word as R1 of the workspace
* at >83A0.
*----------------------------------------------------------
E_12   LWPI >83A0
       LI   R1,>5A5A
       LWPI >83A2             ; our R0 is the old R1
       MOV  R0,@TMP
       LWPI >8300
       MOV  @TMP,R3
       LI   R4,>5A5A
       RT

*----------------------------------------------------------
* RTWP RESTORES INT MASK
* RTWP restores the interrupt mask from R15.
* If it fails: Mask not restored.
*----------------------------------------------------------
* NOTES:
* R15 = >0005 is loaded by RTWP; STST must then show mask 5.
*----------------------------------------------------------
E_13   MOVB @VDPSTA,R0
       LI   R13,>8300
       LI   R14,E13B
       LI   R15,>0005
       RTWP
E13B   STST R3
       LIMI 0                  ; interrupts off
       ANDI R3,>000F
       LI   R4,5
       RT

*----------------------------------------------------------
* SWPB ODD ADDRESS
* SWPB on an odd address swaps the containing word.
* If it fails: Address not masked.
*----------------------------------------------------------
E_14   LI   R0,>12EF
       MOV  R0,@TMP
       SWPB @TMP+1
       MOV  @TMP,R3
       LI   R4,>EF12
       RT

*----------------------------------------------------------
* B *R11+ STEPS R11
* B *R11+ branches and steps R11.
* If it fails: Autoincrement skipped on branch.
*----------------------------------------------------------
E_15   MOV  R11,R9
       LI   R11,E15B
       B    *R11+
E15B   MOV  R11,R3
       LI   R4,E15B+2
       B    *R9

MSG_T7 STRI 'CPU EDGE CASES                 GOT  EXP'
       EVEN
*----------------------------------------------------------
* LIMI 1 TAKES VDP INTERRUPT
* The VDP interrupt arrives at level 1, so any mask of 1 or
* more must let it in. R3 = interrupts taken, expected 1.
* If it fails: the core only accepts the interrupt at LIMI 2.
*----------------------------------------------------------
E_LIM1 MOV  R11,R9
       BL   @HOOKON           ; count interrupts in TMP+4
       BL   @VWAIT            ; make one pending
       LIMI 1
       NOP
       NOP
       LIMI 0
       CLR  @>83C4
       MOV  @TMP+4,R3
       LI   R4,1
       B    *R9

TAB7
       DATA EN0,E_1,50
       DATA EN1,E_2,50
       DATA EN2,E_3,50
       DATA EN3,E_4,10
       DATA EN4,E_5,250
       DATA EN5,E_6,10
       DATA EN6,E_7,10
       DATA EN7,E_8,50
       DATA EN8,E_9,10
       DATA EN9,E_10,10
       DATA EN10,E_11,10
       DATA EN11,E_12,50
       DATA EN12,E_13,50
       DATA EN13,E_14,50
       DATA EN14,E_15,10
       DATA EN15,E_LIM1,10
       DATA 0
EN0   TEXT 'MOV *R1+,R1               '
EN1   TEXT 'MOV R1,*R1+               '
EN2   TEXT 'A *R1+,R1                 '
EN3   TEXT 'RUN JUST-WRITTEN CODE     '
EN4   TEXT 'REGISTERS ARE MEMORY      '
EN5   TEXT 'INDEX ADDRESS WRAPS 64K   '
EN6   TEXT 'MPY >FFFF BY >FFFF        '
EN7   TEXT 'DIV BY ZERO OVERFLOWS     '
EN8   TEXT 'DIV LARGEST QUOTIENT      '
EN9   TEXT 'DIV R15 SPILLS PAST WS    '
EN10  TEXT 'X OF AN X                 '
EN11  TEXT 'OVERLAPPING WORKSPACES    '
EN12  TEXT 'RTWP RESTORES INT MASK    '
EN13  TEXT 'SWPB ODD ADDRESS          '
EN14  TEXT 'B *R11+ STEPS R11         '
EN15  TEXT 'LIMI 1 TAKES VDP INT      '
       EVEN

***********************************************************
       BANK 8


*----------------------------------------------------------
* Page 8: VDP memory and registers.
*----------------------------------------------------------
SUITE8 MOV R11,@RUNRET
       LI   R0,VTAL+36
       MOV  R0,@CATP
       CLR  @>83C4             ; no user interrupt hook
       CLR  @>83C2             ; all console ISR features on
       BL   @CLS               ; clear the screen
       CLR  R0
       LI   R9,MSG_T8
       BL   @PRMSG             ; print the string at R9
       LI   R7,TAB8
       LI   R8,80
       B    @NEXT              ; run this page's test table

VRADR  EQU  >8800
* R0 = VRAM address

*----------------------------------------------------------
* Set VRAM write (VSETW) or read (VSETR) address from R0.
*----------------------------------------------------------
* NOTES:
* 14 bit VRAM address, low byte first. >40 in the high byte selects
* write mode. VSETR is the same routine entered without that bit.
*----------------------------------------------------------
VSETW  ORI  R0,VDPWM
VSETR  SWPB R0
       MOVB R0,@VDPWA
       SWPB R0
       MOVB R0,@VDPWA
       NOP
       RT


*----------------------------------------------------------
* ALL 16K VRAM, NO ALIASING
* Every one of the 16K VRAM bytes is inverted, checked and restored,
* then each address line is checked against >0000. Got is the error
* count.
* If it fails: VRAM missing, smaller than 16K, or aliased.
*----------------------------------------------------------
* NOTES:
* Slow by design (16K bytes, one at a time), so WAIT is shown
* meanwhile. R3 = number of bad bytes plus bad address lines.
*----------------------------------------------------------
W_1    MOV  R11,R10           ; keep the return address over PRMSG
       MOV  R8,R0             ; R8 = this test's screen row
       AI   R0,26             ; the PASS/FAIL column
       LI   R9,MSG_WT
       BL   @PRMSG            ; the runner overwrites this when we return
       MOV  R10,R9            ; all 16K, restored as we go
       CLR  R3                ; errors
       CLR  R1
W1L    MOV  R1,R0
       BL   @VSETR
       MOVB @VRADR,R2         ; original
       MOV  R1,R0
       BL   @VSETW
       MOV  R2,R4
       INV  R4
       MOVB R4,@VDPWD
       MOV  R1,R0
       BL   @VSETR
       CB   @VRADR,R4
       JEQ  !
       INC  R3
!      MOV  R1,R0
       BL   @VSETW
       MOVB R2,@VDPWD
       INC  R1
       CI   R1,>4000
       JNE  W1L
       LI   R1,1              ; no address line may alias >0000
W1A    CLR  R4
       CLR  R0
       BL   @VSETR
       MOVB @VRADR,R2
       MOV  R1,R0
       BL   @VSETR
       MOVB @VRADR,R5
       CLR  R0
       BL   @VSETW
       LI   R0,>5500
       MOVB R0,@VDPWD
       MOV  R1,R0
       BL   @VSETW
       LI   R0,>AA00
       MOVB R0,@VDPWD
       CLR  R0
       BL   @VSETR
       MOVB @VRADR,R4
       CI   R4,>5500
       JEQ  !
       INC  R3
!      MOV  R1,R0
       BL   @VSETW
       MOVB R5,@VDPWD
       CLR  R0
       BL   @VSETW
       MOVB R2,@VDPWD
       SLA  R1,1
       CI   R1,>4000
       JNE  W1A
       CLR  R4
       B    *R9


*----------------------------------------------------------
* VRAM ADDRESS WRAPS 16K
* The VRAM address wraps from >3FFF to >0000.
* If it fails: Address does not wrap at 14 bits.
*----------------------------------------------------------
* NOTES:
* R3 = the two bytes read at >3FFF and then >0000: expected >5AA5.
*----------------------------------------------------------
W_2    MOV  R11,R9
       CLR  R0
       BL   @VSETR
       MOVB @VRADR,R6         ; save screen byte 0
       LI   R0,>3FFF          ; last VRAM byte
       BL   @VSETW
       LI   R0,>5A00
       MOVB R0,@VDPWD
       LI   R0,>A500
       MOVB R0,@VDPWD         ; lands at >0000
       LI   R0,>3FFF
       BL   @VSETR
       CLR  R3
       CLR  R5
       MOVB @VRADR,R3
       NOP
       MOVB @VRADR,R5
       SRL  R5,8
       SOC  R5,R3
       CLR  R0
       BL   @VSETW
       MOVB R6,@VDPWD
       LI   R4,>5AA5
       B    *R9


*----------------------------------------------------------
* VRAM READ AUTOINCREMENT
* Data reads step the address.
* If it fails: No autoincrement on read.
*----------------------------------------------------------
* NOTES:
* Reads three bytes and adds them: >11+>22+>33 = >66. A stuck address
* gives a different sum.
*----------------------------------------------------------
W_3    MOV  R11,R9
       LI   R0,>2000
       BL   @VSETW
       LI   R0,>1100
       MOVB R0,@VDPWD
       LI   R0,>2200
       MOVB R0,@VDPWD
       LI   R0,>3300
       MOVB R0,@VDPWD
       LI   R0,>2000
       BL   @VSETR
       CLR  R3
       MOVB @VRADR,R3
       NOP
       AB   @VRADR,R3
       NOP
       AB   @VRADR,R3
       LI   R4,>6600
       B    *R9

* writing data also loads the read-ahead buffer

*----------------------------------------------------------
* WRITE FILLS READ BUFFER
* A data write also loads the read-ahead buffer.
* If it fails: Read-ahead buffer not modelled.
*----------------------------------------------------------
* NOTES:
* After a data write the read buffer holds the byte just written, so
* an immediate data read returns it even though no read address was
* set.
*----------------------------------------------------------
W_4    MOV  R11,R9
       LI   R0,>2100
       BL   @VSETW
       LI   R0,>C300
       MOVB R0,@VDPWD
       NOP
       CLR  R3
       MOVB @VRADR,R3
       LI   R4,>C300
       B    *R9

* half an address, then a status / data read, then a full one

*----------------------------------------------------------
* STATUS READ RESETS LATCH
* A status read resets the two-byte address latch.
* If it fails: Latch state survives a status read.
*----------------------------------------------------------
* NOTES:
* The test sends only the first byte of an address, then does the
* read. If the latch resets correctly, the next two bytes form a fresh
* address and R3 = >7E00.
*----------------------------------------------------------
W_5    MOV  R11,R9
       BL   @W56SET
       MOVB @VDPSTA,R0         ; read VDP status (clears flags)
       JMP  W56

*----------------------------------------------------------
* DATA READ RESETS LATCH
* A data read resets the latch too.
* If it fails: Latch state survives a data read.
*----------------------------------------------------------
W_6    MOV  R11,R9
       BL   @W56SET
       MOVB @VRADR,R0

W56    LI   R0,>2200
       BL   @VSETR
       CLR  R3
       MOVB @VRADR,R3
       LI   R4,>7E00

* If the latch-reset test failed, the VDP is probably
* still expecting the second byte of an address.
* Consume that byte so the next test starts cleanly.

       C    R3,R4
       JEQ  W56OK
       CLR  R0
       MOVB R0,@VDPWA

W56OK  B    *R9
W56SET MOV  R11,R10
       LI   R0,>2200
       BL   @VSETW
       LI   R0,>7E00
       MOVB R0,@VDPWD
       CLR  R0
       MOVB R0,@VDPWA         ; first byte only
       B    *R10


*----------------------------------------------------------
* REGISTER NUMBER IS 3 BITS
* Register numbers use 3 bits, so register 9 is register 1. An F18A
* may differ by design.
* If it fails: Register number not masked.
*----------------------------------------------------------
W_7    MOV  R11,R9
       LI   R0,>81C0          ; interrupt off
       BL   @VREG             ; write VDP register
       LI   R0,>89E0          ; "register 9" is register 1
       BL   @VREG             ; write VDP register
       BL   @VWAIT            ; R3=1 if the line fired
       LI   R4,1
       JMP  WDONE

*----------------------------------------------------------
* INT OFF: FLAG, NO LINE
* With interrupts off the frame flag sets but the line stays inactive.
* If it fails: Interrupt raised regardless of register 1.
*----------------------------------------------------------
* NOTES:
* R3 = 1 if the line stayed inactive, plus 2 if the status flag was
* set. Expected 3.
*----------------------------------------------------------
W_8    MOV  R11,R9
       BL   @WFLAG
       CLR  R3
       TB   2                 ; high = no interrupt
       JNE  !
       INC  R3
!      MOVB @VDPSTA,R0
       JGT  !
       JEQ  !
       INCT R3                ; flag was set
!      LI   R4,3
       JMP  WDONE

*----------------------------------------------------------
* INT ON WITH FLAG SET
* Enabling interrupts while the flag is set raises the line at once.
* If it fails: Interrupt only generated at the next frame.
*----------------------------------------------------------
W_9    MOV  R11,R9
       BL   @WFLAG
       LI   R0,>81E0          ; enable with the flag pending
       BL   @VREG             ; write VDP register
       CLR  R3
       TB   2
       JEQ  !
       INC  R3
!      LI   R4,1
WDONE  LI   R0,>81F0
       BL   @VREG             ; write VDP register
       MOVB @VDPSTA,R0        ; read VDP status (clears flags)
       B    *R9
* interrupt off, then wait long enough for the frame flag
WFLAG  MOV  R11,R10
       CLR  R12
       SBZ  0
       SBO  2
       LI   R0,>81C0
       BL   @VREG             ; write VDP register
       MOVB @VDPSTA,R0        ; read VDP status (clears flags)
       LI   R1,>2000          ; well over one frame
!      DEC  R1
       JNE  -!
       B    *R10

MSG_WT STRI 'WAIT'
       EVEN
MSG_T8 STRI 'TMS9918 MEMORY AND REGISTERS   GOT  EXP'
       EVEN
TAB8
       DATA WN0,W_1,250
       DATA WN1,W_2,250
       DATA WN2,W_3,250
       DATA WN3,W_4,50
       DATA WN4,W_5,250
       DATA WN5,W_6,250
       DATA WN6,W_7,10
       DATA WN7,W_8,50
       DATA WN8,W_9,50
       DATA 0
WN0   TEXT 'ALL 16K VRAM, NO ALIASING '
WN1   TEXT 'VRAM ADDRESS WRAPS 16K    '
WN2   TEXT 'VRAM READ AUTOINCREMENT   '
WN3   TEXT 'WRITE FILLS READ BUFFER   '
WN4   TEXT 'STATUS READ RESETS LATCH  '
WN5   TEXT 'DATA READ RESETS LATCH    '
WN6   TEXT 'REGISTER NUMBER IS 3 BITS '
WN7   TEXT 'INT OFF: FLAG, NO LINE    '
WN8   TEXT 'INT ON WITH FLAG SET      '
       EVEN

***********************************************************
       BANK 9


*----------------------------------------------------------
* Page 9: sprite collisions.
*----------------------------------------------------------
SUITE9 MOV R11,@RUNRET
       BL   @F18C9             ; detect F18A (label only)
       LI   R0,VTAL+36
       MOV  R0,@CATP
       CLR  @>83C4             ; no user interrupt hook
       CLR  @>83C2             ; all console ISR features on
       BL   @CLS               ; clear the screen
       CLR  R0
       LI   R9,MSG_T9
       BL   @PRMSG             ; print the string at R9
       LI   R7,TAB9
       LI   R8,80
       B    @NEXT              ; run this page's test table

*----------------------------------------------------------
* HIT: SPRITES OVERLAP
* Two overlapping sprites collide.
* If it fails: Collision detection missing.
*----------------------------------------------------------
P_0    LI   R6,PD0
       B    @SPR

*----------------------------------------------------------
* NO HIT: ONLY TOUCHING
* Sprites that only touch do not collide.
* If it fails: Bounding box off by one.
*----------------------------------------------------------
P_1    LI   R6,PD1
       B    @SPR

*----------------------------------------------------------
* NO HIT: BLANK PATTERN
* A blank pattern cannot collide.
* If it fails: Boxes compared, not pixels.
*----------------------------------------------------------
P_2    LI   R6,PD2
       B    @SPR

*----------------------------------------------------------
* HIT: TRANSPARENT SPRITES
* Transparent (colour 0) sprites still collide.
* If it fails: Transparent sprites skipped.
*----------------------------------------------------------
P_3    LI   R6,PD3
       B    @SPR

*----------------------------------------------------------
* NO HIT: BOTH OFF LEFT
* Two sprites entirely off the left edge (early clock) give no hit on
* real hardware.
* If it fails: Off-screen pixels are being compared.
*----------------------------------------------------------
P_4    LI   R6,PD4
       B    @SPR

*----------------------------------------------------------
* HIT: EARLY CLOCK IS -32
* The early clock bit shifts a sprite 32 pixels left.
* If it fails: Early clock ignored in collisions.
*----------------------------------------------------------
P_5    LI   R6,PD5
       B    @SPR

*----------------------------------------------------------
* HIT: Y >FF IS TOP LINE
* Y=>FF is the top line, so it overlaps a sprite at Y=3.
* If it fails: No vertical wrap.
*----------------------------------------------------------
P_6    LI   R6,PD6
       B    @SPR

*----------------------------------------------------------
* NO HIT: AFTER >D0
* Sprites after the >D0 terminator are not processed.
* If it fails: Terminator ignored.
*----------------------------------------------------------
P_7    LI   R6,PD7
       B    @SPR

*----------------------------------------------------------
* NO HIT: HIDDEN 5TH
* A fifth sprite on a line is not drawn and cannot collide.
* If it fails: No four-per-line limit.
*----------------------------------------------------------
P_8    LI   R6,PD8
       B    @SPR

*----------------------------------------------------------
* HIT: MAGNIFIED REACHES
* Magnified sprites reach twice as far.
* If it fails: Magnify ignored in collisions.
*----------------------------------------------------------
P_9    LI   R6,PD9
       B    @SPR

*----------------------------------------------------------
* HIT: 16X16 REACHES
* 16x16 sprites reach 16 pixels.
* If it fails: Size bit ignored in collisions.
*----------------------------------------------------------
P_10   LI   R6,PD10
       B    @SPR

*----------------------------------------------------------
* NO HIT: SCREEN BLANKED
* A blanked screen reports no collision.
* If it fails: Sprites processed while blanked.
*----------------------------------------------------------
P_11   LI   R6,PD11
       B    @SPR

*----------------------------------------------------------
* SPRITE TABLE REG MASKS
* Unused bits of the sprite table registers are ignored.
* If it fails: Registers 5 and 6 not masked.
*----------------------------------------------------------
P_13   LI   R6,PD13
       B    @SPR

* R6 -> R1, R5, R6 register words, expected, SAT length, SAT

*----------------------------------------------------------
* Generic sprite collision test. R6 -> R1,R5,R6 register words,
* expected, length, attributes.
*----------------------------------------------------------
* NOTES:
* DATA BLOCK LAYOUT (PD0...): word 0 = register 1 value, word 1 =
* register 5, word 2 = register 6, word 3 = expected coincidence
* (0/1), word 4 = number of attribute bytes, then the attribute bytes
* (Y, X, pattern, colour) ending in >D0.
* Sprite Y is one line above where it appears. Colour bit >80 is the
* early clock. Patterns 0-3 are solid, 4-7 blank.
* R3 = coincidence flag after one clean frame.
*----------------------------------------------------------
SPR    MOV  R11,R9
       CLR  R0                ; patterns at >1800
       MOVB R0,@VDPWA
       LI   R0,>5800
       MOVB R0,@VDPWA
       LI   R1,32             ; patterns 0-3 solid
       LI   R0,>FF00
!      MOVB R0,@VDPWD
       DEC  R1
       JNE  -!
       LI   R1,32             ; patterns 4-7 blank
       CLR  R0
!      MOVB R0,@VDPWD
       DEC  R1
       JNE  -!
       CLR  R0                ; attributes at >1000
       MOVB R0,@VDPWA
       LI   R0,>5000
       MOVB R0,@VDPWA
       MOV  R6,R5
       AI   R5,10
       MOV  @8(R6),R1
!      MOVB *R5+,@VDPWD
       DEC  R1
       JNE  -!
       MOV  @2(R6),R0
       BL   @VREG             ; write VDP register
       MOV  @4(R6),R0
       BL   @VREG             ; write VDP register
       MOV  *R6,R0
       BL   @VREG             ; write VDP register
       BL   @VWAIT            ; wait for the VDP interrupt line
       BL   @VWAIT            ; one clean frame
       CLR  R3
       MOVB @VDPSTA,R0        ; read VDP status (clears flags)
       SLA  R0,2              ; coincidence bit
       JGT  !
       JEQ  !
       INC  R3
!      MOV  @6(R6),R4
       LI   R0,>81F0
       BL   @VREG             ; write VDP register
       CI   R6,PD8            ; the hidden fifth sprite test
       JNE  !
       MOV  @F18FLG,R0
       JEQ  !
       B    @F18TG9
!      B    *R9

F18TG9 MOV  @CATP,R1         ; scored as usual, tagged [F18A]
       LI   R9,MSG_P9
       C    R3,R4
       JEQ  !
       LI   R9,MSG_X9
       MOV  @WEIGHT,R2
       LI   R1,VLOSS
       BL   @ADDV
       MOV  @CATP,R1
       INCT R1               ; count as a fail
!      BL   @BUMP
       MOV  R8,R0
       AI   R0,26
       BL   @PRMSG           ; print the string at R9
       B    @ADV             ; no room for got/expected
PD0   DATA >81E0,>8520,>8603,1,9
       BYTE >32,>3C,>00,>0F,>34,>3E,>00,>0F,>D0
       EVEN
PD1   DATA >81E0,>8520,>8603,0,9
       BYTE >32,>3C,>00,>0F,>32,>44,>00,>0F,>D0
       EVEN
PD2   DATA >81E0,>8520,>8603,0,9
       BYTE >32,>3C,>00,>0F,>32,>3C,>04,>0F,>D0
       EVEN
PD3   DATA >81E0,>8520,>8603,1,9
       BYTE >32,>3C,>00,>00,>32,>3C,>00,>00,>D0
       EVEN
PD4   DATA >81E0,>8520,>8603,0,9
       BYTE >32,>0A,>00,>8F,>32,>0A,>00,>8F,>D0
       EVEN
PD5   DATA >81E0,>8520,>8603,1,9
       BYTE >32,>28,>00,>8F,>32,>08,>00,>0F,>D0
       EVEN
PD6   DATA >81E0,>8520,>8603,1,9
       BYTE >FF,>3C,>00,>0F,>03,>3C,>00,>0F,>D0
       EVEN
PD7   DATA >81E0,>8520,>8603,0,13
       BYTE >32,>3C,>00,>0F,>D0,>00,>00,>00,>32,>3C,>00,>0F,>D0
       EVEN
PD8   DATA >81E0,>8520,>8603,0,21
       BYTE >32,>3C,>00,>0F,>32,>5A,>00,>0F,>32,>78,>00,>0F,>32,>96,>00,>0F,>32,>3C,>00,>0F,>D0
       EVEN
PD9   DATA >81E1,>8520,>8603,1,9
       BYTE >32,>3C,>00,>0F,>32,>48,>00,>0F,>D0
       EVEN
PD10  DATA >81E2,>8520,>8603,1,9
       BYTE >32,>3C,>00,>0F,>32,>48,>00,>0F,>D0
       EVEN
PD11  DATA >81A0,>8520,>8603,0,9
       BYTE >32,>3C,>00,>0F,>32,>3C,>00,>0F,>D0
       EVEN
       BYTE >32,>3C,>00,>0F,>32,>3C,>00,>0F,>D0
       EVEN
PD13  DATA >81E0,>85A0,>86FB,1,9
       BYTE >32,>3C,>00,>0F,>32,>3C,>00,>0F,>D0
       EVEN

MSG_T9 STRI 'TMS9918 SPRITES                GOT  EXP'
       EVEN
TAB9
       DATA SSN0,P_0,250
       DATA SSN1,P_1,250
       DATA SSN2,P_2,250
       DATA SSN3,P_3,50
       DATA SSN4,P_4,10
       DATA SSN5,P_5,50
       DATA SSN6,P_6,50
       DATA SSN7,P_7,50
       DATA SSN8,P_8,50
       DATA SSN9,P_9,50
       DATA SSN10,P_10,50
       DATA SSN11,P_11,50
       DATA SSN13,P_13,50
       DATA 0
SSN0   TEXT 'HIT: SPRITES OVERLAP      '
SSN1   TEXT 'NO HIT: ONLY TOUCHING     '
SSN2   TEXT 'NO HIT: BLANK PATTERN     '
SSN3   TEXT 'HIT: TRANSPARENT SPRITES  '
SSN4   TEXT 'NO HIT: BOTH OFF LEFT     '
SSN5   TEXT 'HIT: EARLY CLOCK IS -32   '
SSN6   TEXT 'HIT: Y >FF IS TOP LINE    '
SSN7   TEXT 'NO HIT: AFTER >D0         '
SSN8   TEXT 'NO HIT: HIDDEN 5TH        '
SSN9   TEXT 'HIT: MAGNIFIED REACHES    '
SSN10  TEXT 'HIT: 16X16 REACHES        '
SSN11  TEXT 'NO HIT: SCREEN BLANKED    '
SSN13  TEXT 'SPRITE TABLE REG MASKS    '
       EVEN

***********************************************************

*----------------------------------------------------------
* Set F18FLG if an F18A or PICO9918 answers. It only changes how
* sprite-limit results are labelled. Unlock with >1C to VR57
* twice; status register 1 then has 111 in its top bits. A stock
* 9918A sees these as registers 1, 7 and 2, so all are restored.
*----------------------------------------------------------
F18C9  MOV  R11,R10
       CLR  @F18FLG
       LI   R0,>B91C
       BL   @VREG              ; write VDP register
       BL   @VREG              ; write VDP register
       LI   R0,>8F01           ; read status register 1
       BL   @VREG              ; write VDP register
       MOVB @VDPSTA,R0         ; first read clears stock flags
       MOVB @VDPSTA,R0         ; read VDP status (clears flags)
       ANDI R0,>E000
       CI   R0,>E000
       JNE  F18RS9
       SETO @F18FLG
F18RS9 LI   R0,>8F00
       BL   @VREG              ; write VDP register
       LI   R0,>B280           ; F18A reset, which also locks it
       BL   @VREG              ; write VDP register
       LI   R0,>8000
       BL   @VREG              ; write VDP register
       LI   R0,>81F0
       BL   @VREG              ; write VDP register
       LI   R0,>8200
       BL   @VREG              ; write VDP register
       LI   R0,>8401
       BL   @VREG              ; write VDP register
       LI   R0,>87F4
       BL   @VREG              ; write VDP register
       B    *R10

MSG_P9 STRI 'PASS [F18A]'
       EVEN
MSG_X9 STRI 'FAIL [F18A]'
       EVEN

       BANK 10


*----------------------------------------------------------
* Page 10: speech synthesizer.
*----------------------------------------------------------
SUITE10 MOV R11,@RUNRET
       LI   R0,VTAL+42
       MOV  R0,@CATP
       CLR  @>83C4             ; no user interrupt hook
       CLR  @>83C2             ; all console ISR features on
       BL   @CLS               ; clear the screen
       CLR  R0
       LI   R9,MSG_T10
       BL   @PRMSG             ; print the string at R9
       LI   R1,SPCOD           ; reader must run from scratchpad
       LI   R2,>8360
!      MOV  *R1+,*R2+
       CI   R1,SPEND
       JNE  -!
       LI   R7,TAB10
       LI   R8,80
       B    @NEXT              ; run this page's test table

SPWR   EQU  >9400
SPB    EQU  >8372

*----------------------------------------------------------
* Speech port reader. Copied to scratchpad, because it must not run
* from 8-bit memory.
*----------------------------------------------------------
* NOTES:
* Speech is read at >9000 and written at >9400. The read routine runs
* from scratchpad because the real synthesizer cannot share the 8 bit
* bus with instruction fetches during a read.
*----------------------------------------------------------
SPCOD  MOVB @>9000,@SPB
       SRC  R6,12             ; let the synthesizer settle
       RT
SPEND

* R0 high byte = command

*----------------------------------------------------------
* Send the byte in R0 to the synthesizer and pause.
*----------------------------------------------------------
SPCMD  MOVB R0,@SPWR
       LI   R1,100
!      DEC  R1
       JNE  -!
       RT
* Read a byte (status, or data after Read Byte) into R3 high

*----------------------------------------------------------
* Read status or data into the high byte of R3.
*----------------------------------------------------------
SPRD   MOV  R11,R10
       BL   @>8360
       CLR  R3
       MOVB @SPB,R3
       B    *R10
SPRST  MOV  R11,R5
       LI   R0,>7000
       BL   @SPCMD
       LI   R1,>0400
!      DEC  R1
       JNE  -!
       B    *R5
* load ROM address R2 (0-15 only)

*----------------------------------------------------------
* Load speech ROM address R2 (0-15).
*----------------------------------------------------------
* NOTES:
* Load Address commands are >4x, one address nibble each, low nibble
* first. Five are sent; only the first nibble carries R2, the rest are
* zero.
*----------------------------------------------------------
SPADR  MOV  R11,R5
       MOV  R2,R0
       SLA  R0,8
       ORI  R0,>4000
       BL   @SPCMD
       LI   R4,4
!      LI   R0,>4000
       BL   @SPCMD
       DEC  R4
       JNE  -!
       B    *R5
SPBYTE MOV  R11,R5
       LI   R0,>1000          ; Read Byte
       BL   @SPCMD
       BL   @SPRD
       B    *R5
* Every test first looks for the >AA at address 0

*----------------------------------------------------------
* Guard for speech tests: SKIP unless the ROM answers.
*----------------------------------------------------------
* NOTES:
* Resets the synthesizer, loads address 0 and reads a byte. If it is
* not >AA the test is skipped.
*----------------------------------------------------------
NEEDSP MOV  R11,R13
       BL   @SPRST
       CLR  R2
       BL   @SPADR
       BL   @SPBYTE
       CI   R3,>AA00
       JEQ  !
       B    @SKIP              ; report SKIP
!      B    *R13


*----------------------------------------------------------
* SPEECH ROM BYTE 0 IS >AA
* Reads >AA from speech ROM address 0. All speech tests SKIP if it is
* not found.
* If it fails: Speech ROM not readable.
*----------------------------------------------------------
K_1    MOV  R11,R9
       BL   @NEEDSP            ; SKIP if no speech
       LI   R4,>AA00
       B    *R9

*----------------------------------------------------------
* ROM ADDRESS STEPS ON
* The ROM address steps after each byte.
* If it fails: No autoincrement.
*----------------------------------------------------------
K_2    MOV  R11,R9
       BL   @NEEDSP           ; SKIP if no speech
       BL   @SPBYTE           ; next byte = address 1
       MOV  R3,R14
       LI   R2,1
       BL   @SPADR
       BL   @SPBYTE
       MOV  R14,R4
       B    *R9

*----------------------------------------------------------
* ROM ADDRESS RELOADS
* Loading the address again returns to the new place.
* If it fails: Address load ignored.
*----------------------------------------------------------
K_3    MOV  R11,R9
       BL   @NEEDSP            ; SKIP if no speech
       LI   R2,8
       BL   @SPADR
       BL   @SPBYTE
       CLR  R2
       BL   @SPADR
       BL   @SPBYTE
       LI   R4,>AA00
       B    *R9

*----------------------------------------------------------
* IDLE STATUS AFTER RESET
* After reset the status shows buffer low and empty, not talking.
* If it fails: Status bits wrong.
*----------------------------------------------------------
* NOTES:
* Status bits: >80 talking, >40 buffer low, >20 buffer empty.
*----------------------------------------------------------
K_4    MOV  R11,R9
       BL   @NEEDSP           ; SKIP if no speech
       BL   @SPRST
       BL   @SPRD
       ANDI R3,>E000
       LI   R4,>6000          ; buffer low and empty
       B    *R9
* 16 bytes of silent frames
*
* NOTES:
* >60 is Speak External; the following bytes go into the FIFO. Zero
* bytes are silent frames.
*
SPFEED MOV  R11,R14
       BL   @SPRST
       LI   R0,>6000
       BL   @SPCMD
       LI   R4,16
!      CLR  R0
       BL   @SPCMD
       DEC  R4
       JNE  -!
       B    *R14

*----------------------------------------------------------
* SPEAK EXTERNAL TALKS
* Speak External with 16 silent bytes starts talking with the buffer
* not low.
* If it fails: FIFO or talk status not modelled.
*----------------------------------------------------------
K_5    MOV  R11,R9
       BL   @NEEDSP           ; SKIP if no speech
       BL   @SPFEED
       BL   @SPRD
       MOV  R3,R14
       BL   @SPWAIT           ; a reset is ignored while it talks
       MOV  R14,R3
       ANDI R3,>C000
       LI   R4,>8000          ; talking, buffer not low
       B    *R9

*----------------------------------------------------------
* TALK ENDS, FIFO EMPTY
* When the data runs out, talking stops with the buffer low and empty.
* If it fails: Speech never ends, or flags wrong.
*----------------------------------------------------------
K_6    MOV  R11,R9
       BL   @NEEDSP            ; SKIP if no speech
       BL   @SPFEED
       BL   @SPWAIT
!      ANDI R3,>E000
       LI   R4,>6000
       MOV  R3,R14
       BL   @SPRST
       MOV  R14,R3
       B    *R9
HTS    DATA >8000
* Wait (a few seconds at most) until talk status clears

*----------------------------------------------------------
* Wait for talking to stop. A reset sent while it talks is taken as
* speech data.
*----------------------------------------------------------
SPWAIT MOV  R11,R13
       LI   R4,>FFFF
K6W    LI   R2,8
!      DEC  R2
       JNE  -!
       BL   @SPRD
       COC  @HTS,R3
       JNE  !
       DEC  R4
       JNE  K6W
!      B    *R13

MSG_T10 STRI 'SPEECH SYNTHESIZER             GOT  EXP'
       EVEN
TAB10
       DATA KN0,K_1,50
       DATA KN1,K_2,50
       DATA KN2,K_3,50
       DATA KN3,K_4,50
       DATA KN4,K_5,50
       DATA KN5,K_6,50
       DATA 0
KN0   TEXT 'SPEECH ROM BYTE 0 IS >AA  '
KN1   TEXT 'ROM ADDRESS STEPS ON      '
KN2   TEXT 'ROM ADDRESS RELOADS       '
KN3   TEXT 'IDLE STATUS AFTER RESET   '
KN4   TEXT 'SPEAK EXTERNAL TALKS      '
KN5   TEXT 'TALK ENDS, FIFO EMPTY     '
       EVEN

***********************************************************
* BANK 11 - odd workspace pointers, simplest step first.
* A CPU that does not mask WP bit 15 may crash here, so this
* runs last, and a failed step skips the rest.
***********************************************************
       BANK 11


*----------------------------------------------------------
* Page 11: odd workspace pointers. Last, because it can crash a CPU
* core.
*----------------------------------------------------------
SUITEB MOV  R11,@RUNRET
       LI   R0,VTAL+12
       MOV  R0,@CATP
       CLR  @ODDF
       BL   @CLS               ; clear the screen
       CLR  R0
       LI   R9,MSG_TB
       BL   @PRMSG             ; print the string at R9
       LI   R7,TABB
       LI   R8,80
       B    @NEXT              ; run this page's test table


*----------------------------------------------------------
* ODD WP: WRITE A REGISTER
* With WP=>83A1 a register write lands at >83A0. Simplest odd-WP step.
* If it fails: WP bit 15 not masked. Later steps are skipped.
*----------------------------------------------------------
* NOTES:
* WP bit 15 does not exist on the chip. Emulators that keep WP as a
* byte offset must mask it with >FFFE on LWPI, BLWP, RTWP and XOP.
*
* SAFETY: every step goes back to WP >8300 with an immediate LWPI
* before it uses a register, branches back or returns. A core that
* does not mask WP therefore gets a FAIL instead of running away.
* STWP must return an even value: that exposes a core which keeps
* the odd bit even though its register accesses happen to work.
*----------------------------------------------------------
O_1    CLR  @>83A0
       CLR  @>83A2
       LWPI >83A1
       LI   R0,>1234          ; must land at >83A0
       STWP R1                ; must read back as >83A0
       LWPI >8300             ; safe: does not depend on WP
       MOV  @>83A0,R3
       LI   R4,>1234
       C    R3,R4
       JNE  OCHK
       MOV  @>83A2,R3         ; the STWP result
       LI   R4,>83A0
       JMP  OCHK

*----------------------------------------------------------
* ODD WP: READ A REGISTER
* With an odd WP a register read comes from the even address.
* If it fails: Reads not masked.
*----------------------------------------------------------
O_2    MOV  @ODDF,R0
       JNE  OSKIP
       LI   R0,>5678
       MOV  R0,@>83A2
       CLR  @TMP
       LWPI >83A1
       MOV  R1,@TMP
       LWPI >8300
       MOV  @TMP,R3
       LI   R4,>5678
       JMP  OCHK

*----------------------------------------------------------
* ODD WP: BLWP
* BLWP to an odd workspace.
* If it fails: Context switch does not mask WP.
*----------------------------------------------------------
O_3    MOV  @ODDF,R0
       JNE  OSKIP
       CLR  @>83A0
       CLR  @>83BA
       BLWP @ODDVEC           ; new WP >83A1
BWBACK MOV  @>83A0,R3         ; WP seen by STWP
       LI   R4,>83A0
       C    R3,R4
       JNE  OCHK
       MOV  @>83BA,R3         ; its R13 = our WP
       LI   R4,>8300
       JMP  OCHK

*----------------------------------------------------------
* ODD WP: RTWP
* RTWP loading an odd WP.
* If it fails: RTWP does not mask WP.
*----------------------------------------------------------
O_4    MOV  @ODDF,R0
       JNE  OSKIP
       CLR  @>83A0
       LI   R13,>83A1         ; RTWP to an odd workspace
       LI   R14,RTBACK
       CLR  R15               ; status 0, interrupts off
       RTWP
RTBACK STWP R0                ; must be >83A0
       LWPI >8300             ; even again, whatever happened
       MOV  @>83A0,R3
       LI   R4,>83A0
OCHK   C    R3,R4
       JEQ  !
       SETO @ODDF
!      RT
OSKIP  B    @SKIP
ODDVEC DATA >83A1,ODDSUB
* No RTWP here: a core that did not mask WP could not get home.
ODDSUB STWP R0
       LWPI >8300
       B    @BWBACK

MSG_TB STRI 'DANGER: ODD WORKSPACE          GOT  EXP'
       EVEN
TABB
       DATA ON0,O_1,10
       DATA ON1,O_2,10
       DATA ON2,O_3,10
       DATA ON3,O_4,10
       DATA 0
ON0    TEXT 'ODD WP: WRITE A REGISTER  '
ON1    TEXT 'ODD WP: READ A REGISTER   '
ON2    TEXT 'ODD WP: BLWP              '
ON3    TEXT 'ODD WP: RTWP              '
       EVEN

***********************************************************
* BANK 12 - 9901 timing compliance test.
* Each loop measurement is 2000 passes. Both runs are shown,
* together with the expected value and the compliance result.
* A reading outside tolerance adds (excess ticks squared) to VLOSS.
* The video-frame row picks NTSC or PAL from the first reading.
***********************************************************
       BANK 12

TCODE  EQU  >8360             ; loop under test (up to 6 words)
TMCOL  EQU  >836E             ; run-column toggle
TMREAD1 EQU >8358             ; first reading (NUM uses >8352->8357)
TMREAD2 EQU >835C             ; second reading
PASSES EQU  2000

*
* NOTES:
* HOW TIMING IS MEASURED. The 9901 timer counts down once every 64 CPU
* clocks. Each row runs a small loop 2000 times and prints the elapsed
* ticks:
*     body instruction(s)
*     DEC R1
*     JNE body
* The empty loop costs 20 clocks per pass (about 627 ticks), so for
* any row:
*     extra clocks per pass = (ticks - 627) * 64 / 2000
* Use that to see how many clocks your emulator is off for one
* instruction. Wait states matter: the loop and workspace are in
* scratchpad (no waits) unless the row touches 8 bit memory.
*
TIMING MOV  R11,@RUNRET
       CLR  @TMCOUNT           ; fresh count for the timing compliance run
       BL   @CLS               ; clear the screen
       CLR  R0
       LI   R9,MSG_TM
       BL   @PRMSG             ; print the string at R9
       LI   R0,40
       LI   R9,MSG_TM2
       BL   @PRMSG             ; print the string at R9
       LI   R0,2*40+17
       LI   R9,MSG_TM3
       BL   @PRMSG             ; print the string at R9
       CLR  @TMCOL
       CLR  R12
       SBZ  3                  ; no timer interrupt
       LI   R7,TMTAB
       LI   R8,3*40

TMROW  MOV  *R7+,R9           ; name
       JEQ  TMROM
       MOV  R8,R0
       BL   @PRMSG            ; print the string at R9
       LI   R1,TCODE          ; build: body, DEC R1, JNE, RT
       MOV  *R7+,R4           ; body words
       MOV  R4,R5
       JEQ  TMBDY
TMCP   MOV  *R7+,*R1+
       DEC  R5
       JNE  TMCP
TMBDY  MOV  *R7+,R9           ; expected ticks
       MOV  *R7+,R10          ; tolerance
       LI   R0,>0601          ; DEC R1
       MOV  R0,*R1+
       MOV  R4,R0             ; JNE back to TCODE
       NEG  R0
       AI   R0,-2
       ANDI R0,>00FF
       ORI  R0,>1600
       MOV  R0,*R1+
       LI   R0,>045B          ; RT
       MOV  R0,*R1
       LI   R6,TCODE
       BL   @TMTWO
       AI   R8,40
       JMP  TMROW

TMROM  MOV  R8,R0             ; empty loop from cartridge ROM
       LI   R9,TMN_R
       BL   @PRMSG            ; print the string at R9
       LI   R9,877
       LI   R10,2
       LI   R6,ROMLP
       BL   @TMTWO
       AI   R8,40

       MOV  R8,R0             ; one video frame, interrupt to interrupt
       LI   R9,TMN_F
       BL   @PRMSG            ; print the string at R9
       LI   R9,781            ; fixed NTSC reference for now
       LI   R10,2
       CLR  @TMCOL
       MOV  R8,R0             ; preserve the original baseline setup
       AI   R0,22
       BL   @SETPOS
       BL   @FRAME
       BL   @FRAME

* Select video standard from RUN1 only.
       MOV  @TMREAD1,R0
       CI   R0,850
       JH   TMPAL
       LI   R9,781            ; NTSC expected frame ticks
       JMP  TMFRAME_SCORE
TMPAL  LI   R9,933            ; PAL expected frame ticks
TMFRAME_SCORE
       BL   @TMSCORE
       MOV  @RUNRET,R11
       RT

ROMLP  DEC  R1
       JNE  ROMLP
       RT

* Run the instruction loop at R6 twice and score the two readings.
* R9=expected, R10=tolerance.
TMTWO  MOV  R11,R13
       CLR  @TMCOL
       BL   @TMONE
       BL   @TMONE
       BL   @TMSCORE
       B    *R13

* Instruction timing only. The video-frame measurement deliberately
* uses the original FRAME routine below, exactly as in the baseline.
*
* NOTES:
* Sets the fixed operands used by every row: R2 = >FFFF, R3 = >0003,
* R4 = >1234.
*
TMONE  MOV  R11,R14
       MOVB @VDPSTA,R0        ; read VDP status (clears flags)
       CLR  R12
       LI   R0,>2000          ; VDP writes go to free VRAM
       SWPB R0
       MOVB R0,@VDPWA
       SWPB R0
       ORI  R0,VDPWM
       MOVB R0,@VDPWA
       LI   R2,>FFFF          ; keeps DIV from overflowing each pass
       LI   R3,>0003
       LI   R4,>1234
       LI   R1,PASSES
       BL   @TSTART           ; start the 9901 timer
       BL   *R6               ; run 2000 passes
       BL   @TSTOP            ; R5 = ticks used
       MOV  @TMCOL,R15
       JNE  TMSTORE2
       MOV  R5,@TMREAD1
       JMP  TMPRINT
TMSTORE2 MOV R5,@TMREAD2
TMPRINT MOV  R8,R0
       AI   R0,16
       MOV  @TMCOL,R15
       JEQ  !
       AI   R0,6
!      BL   @SETPOS
       BL   @NUM
       INV  @TMCOL            ; alternate RUN 1 / RUN 2
       B    *R14

* Original baseline video-frame measurement. Keep this sequence intact:
* wait for frame interrupt, start 9901 clock, wait for next interrupt,
* stop clock. Only the result capture/display is added around it.
FRAME  MOV  R11,R14
       BL   @VWAIT             ; line up with a frame interrupt
       BL   @TSTART            ; start timing
       BL   @VWAIT             ; wait for the VDP interrupt line
       BL   @TSTOP
       MOV  @TMCOL,R15
       JNE  TMFR2
       MOV  R5,@TMREAD1
       JMP  TMFRPRINT
TMFR2  MOV  R5,@TMREAD2
TMFRPRINT
       MOV  R8,R0
       AI   R0,16
       MOV  @TMCOL,R15
       JEQ  !
       AI   R0,6
!      BL   @SETPOS
       BL   @NUM
       INV  @TMCOL
       B    *R14

* Compare both runs, add squared excess beyond tolerance to VLOSS,
* capped at 250 points per timing row; then print EXP and OK/HI/LO.
* R9=expected, R10=tolerance.
*
* NOTES:
* Penalty: take the larger excess beyond tolerance of the two runs,
* square it, and cap it at 250. One penalty per row.
*
TMSCORE
       MOV  R11,R12            ; preserve caller return across nested BL calls
       MOV  @TMREAD1,R0
       BL   @TMEXCESS
       MOV  R2,R6              ; largest excess so far
       MOV  R3,@TMCOL          ; direction: 1=HI, -1=LO
       MOV  @TMREAD2,R0
       BL   @TMEXCESS
       C    R2,R6
       JH   TMNEW
       JMP  TMSCOR
TMNEW  MOV  R2,R6
       MOV  R3,@TMCOL

TMSCOR MOV  @TMCOL,R10         ; direction, tolerance no longer needed
       CI   R6,15              ; keep one timing result from dominating score
       JH   TMCAP
       MOV  R6,R0
       MPY  R6,R0              ; penalty = excess squared (small deviations)
       MOV  R1,R2
       JMP  TMADD
TMCAP  LI   R2,250             ; maximum penalty for any one timing row
TMADD  LI   R1,VLOSS
       BL   @ADDV

       MOV  R8,R0
       AI   R0,29
       BL   @SETPOS
       MOV  R9,R5
       BL   @NUM
       MOV  R8,R0
       AI   R0,38
       BL   @SETPOS
       MOV  R10,R0
       JEQ  TMOK
       JLT  TMLO
       LI   R9,MSG_HI
       JMP  TMSTAT
TMLO   LI   R9,MSG_LO
       JMP  TMSTAT
TMOK   INC  @TMCOUNT          ; an OK result is one timing-test pass
       LI   R9,MSG_OK2
TMSTAT MOV  R8,R0
       AI   R0,38
       BL   @PRMSG            ; print the string at R9
       B    *R12              ; return to TMTWO or TIMING, not nested BL site

* Return R2=excess beyond tolerance, R3=direction (1 high, -1 low).
* R0=reading, R9=expected, R10=tolerance.
TMEXCESS MOV R0,R2
       S    R9,R2
       CLR  R3
       JLT  TMEXLO
       LI   R3,1
       JMP  TMEXABS
TMEXLO NEG  R2
       SETO R3
TMEXABS C   R2,R10
       JH   TMEXOUT
       CLR  R2
       CLR  R3
       RT
TMEXOUT S   R10,R2
       RT

*
* NOTES:
* Loads the 9901 decrementer with the maximum >3FFF and starts it.
* Writing 15 bits from CRU bit 0: bit 0 = 1 selects clock mode.
*
TSTART CLR  R12               ; clock mode, load >3FFF, run
       LI   R0,>7FFF
       LDCR R0,15
       SBZ  0
       RT
TSTOP  CLR  R12               ; R5 = ticks elapsed
       SBO  0                 ; latch the timer for reading
       STCR R5,15             ; bit 0 = mode, bits 1-14 = count
       SBZ  0
       SRL  R5,1              ; drop the mode bit
       ANDI R5,>3FFF
       NEG  R5
       AI   R5,>3FFF
       RT

* Print R5 as 5 digits at the current VDP address.
NUM    LI   R4,10
       LI   R3,TMP+5
!      CLR  R0
       MOV  R5,R1
       DIV  R4,R0             ; R0 = quotient, R1 = digit
       SLA  R1,8
       AI   R1,>3000
       DEC  R3
       MOVB R1,*R3
       MOV  R0,R5
       JNE  -!
       LI   R1,>2000
!      CI   R3,TMP
       JEQ  !
       DEC  R3
       MOVB R1,*R3
       JMP  -!
!      LI   R1,5
!      MOVB *R3+,@VDPWD
       DEC  R1
       JNE  -!
       RT

*
* NOTES:
* ROW FORMAT: name, number of body words, the body words, expected
* ticks, tolerance.
*
* About DIV (the row uses DIV R2,R3 with a quotient of 3): on real
* hardware, DIV without overflow takes 92 + 2 x (number of zero bits
* in the quotient) CPU clocks with register operands. Confirmed by
* real console measurements at quotients 0, 3 and >FFFF (124, 120 and
* 92 clocks). An overflowing DIV takes 16 clocks per the TI data
* manual.
*
TMTAB
       DATA TMN0,0,627,2
       DATA TMN1,1,>C0C2,1064,2
       DATA TMN2,1,>A0C2,1064,2
       DATA TMN3,1,>0AF3,1939,2
       DATA TMN4,1,>38C2,2252,2
       DATA TMN5,1,>3CC2,4377,4
       DATA TMN6,2,>C0E0,>8370,1314,2
       DATA TMN7,2,>C0E0,>6000,1439,2
       DATA TMN8,2,>C802,>A000,1564,2
       DATA TMN9,2,>D802,>8C00,1564,2
       DATA TMN10,2,>D0E0,>8800,1439,2
       DATA TMN11,2,>D0E0,>9800,2097,2
       DATA TMN12,2,>D020,>8400,1439,2  ; SN76489 write only
       DATA 0
TMN0   STRI 'LOOP ONLY, PAD'
       EVEN
TMN1   STRI 'MOV R,R'
       EVEN
TMN2   STRI 'A R,R'
       EVEN
TMN3   STRI 'SLA R,15'
       EVEN
TMN4   STRI 'MPY'
       EVEN
TMN5   STRI 'DIV'
       EVEN
TMN6   STRI 'MOV @PAD,R'
       EVEN
TMN7   STRI 'MOV @ROM,R'
       EVEN
TMN8   STRI 'MOV R,@32K'
       EVEN
TMN9   STRI 'VDP DATA WRITE'
       EVEN
TMN10  STRI 'VDP DATA READ'
       EVEN
TMN11  STRI 'GROM DATA READ'
       EVEN
TMN12  STRI 'SN76489 WRITE'
       EVEN
TMN_R  STRI 'LOOP ONLY, CART'
       EVEN
TMN_F  STRI 'ONE VIDEO FRAME'
       EVEN
MSG_TM STRI '9901 TIMING COMPLIANCE TEST'
       EVEN
MSG_TM2 STRI 'TICKS, 2000 LOOPS'
       EVEN
MSG_TM3 STRI 'RUN1  RUN2    EXP    ST'
       EVEN
MSG_OK2 STRI 'OK'
       EVEN
MSG_HI STRI 'HI'
       EVEN
MSG_LO STRI 'LO'
       EVEN
