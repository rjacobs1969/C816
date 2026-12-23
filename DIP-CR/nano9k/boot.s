; C8161 boot program, runs at power-up from the 9K ($00F800-$00FFFF).
; Build: ./make_boot.sh
;
; 1. Looks for a ROM image in the 9K's flash chip (made by make_rom.py).
; 2. Copies its parts to block RAM and SRAM and checks the checksum.
; 3. Switches the boot ROM off and starts the ROM through its reset vector at
;    $FFFC, in emulation mode, just like after a real reset.
;
; The text display shows what happens. The LEDs tell the same without a monitor:
;       only LED 1 on  = loading
;       counting       = no ROM image (a PSRAM error is only on the screen); CPU, block RAM, SRAM 0 and bus work
;       1-2-3 / 4-5-6  = no ROM image, and SRAM 0 gives errors
;       1-3-5 / 2-4-6  = image damaged: write it to the flash again
;
; Hold the reset button until all LEDs light, and it tests the speed instead:
; 1. It raises the CPU speed step by step. At each one it tests block RAM 1-2,
;    all SRAM except bank 0 (with the safe SRAMTIME of 8 steps).
;    LED 6 is on and LEDs 1-5 show the speed in MHz (binary).
; 2. At the highest good speed it lowers SRAMTIME. LEDs 5 and 6 are on and
;    LEDs 1-4 show the steps.
; Then it repeats the results: the speed (LED 6 off) and the lowest good SRAMTIME
; (LEDs 5 and 6 on).
; All LEDs blinking = not even the lowest speed works.
; If the CPU crashes, the watchdog resets it and the results are shown after that.
;
; Uses $0000-$01FF and the screen, $6000-$72BF. Data for $E000-$FFFF goes to block RAM 4, the ROM, which is
; write protected at the end. This program runs from the 9K at $F800, or from a
; copy of itself in block RAM 4.
;
; Image: "C816", then parts, then a part with length 0, then the 16-bit sum of
; all bytes between "C816" and the sum. Part: length (2), address (3), bytes.

.p816
.smart

CTRL    = $DF00
LED     = $DF01
STATUS  = $DF04
FCTRL   = $DF05                 ; bit 0 = select, bit 1 = read on, bit 7 = busy
FDATA   = $DF06

SPEED   = $DF07
WDOG    = $DF08
BLOCKS  = $DF09
SRAMTIME = $DF0A
VCTRL   = $DF20
VTOP    = $DF23
MADDR   = $DF28                 ; DMA engine
PADDR   = $DF2A
DMALEN  = $DF2D
DMACTL  = $DF2F
SCREEN  = $6000                 ; two bytes per character: code, colours
WDTIME  = 64                    ; 0.7 s, longer than one bank takes

ptr     = $00                   ; 3 bytes
len     = $03                   ; 2 bytes
sum     = $05                   ; 2 bytes
want    = $07                   ; 2 bytes
go      = $10                   ; last step, runs from block RAM 0
; Speed test. These must survive a reset by the watchdog.
sig     = $20                   ; 4 bytes, "816S" = speed test busy
idx     = $24                   ; 2 bytes, place in the list of speeds
now     = $26                   ; speed under test
safe    = $27                   ; speed after a reset
last    = $28                   ; last SRAM bank
result  = $2B
state   = $2C                   ; 2 bytes
tmp     = $2E                   ; 2 bytes
count   = $30
phase   = $31                   ; 1 = finding the speed, 2 = finding the SRAM time
stime   = $32                   ; lowest good SRAMTIME
colour  = $33
chip    = $34                   ; PSRAM test: 0 or $40, the upper address byte
seed    = $36                   ; 2 bytes

.macro  say text, col, row
        ldx     #text
        ldy     #SCREEN + 160 * (row) + 2 * (col)
        jsr     print
.endmacro

.segment "CODE"
reset:  sei
        cld
        clc
        xce                     ; native mode
        rep     #$10            ; X and Y 16 bits, A stays 8 bits
        ldx     #$01FF
        txs

        lda     WDOG            ; stopped by the watchdog during a speed test?
        beq     nowd
        ldx     sig
        cpx     #$3138
        bne     nowd
        ldx     sig+2
        cpx     #$5336
        bne     nowd
        jmp     crashed
nowd:   lda     STATUS
        lsr     a
        bcc     load
        jmp     test

load:   stz     sig
        lda     #$01
        sta     LED
        jsr     cls
        say     tload, 1, 2

        stz     sum
        stz     sum+1
        stz     FCTRL
        lda     #$01            ; select the flash, read from address 0
        sta     FCTRL
        lda     #$03
        jsr     send
        lda     #$00
        jsr     send
        jsr     send
        jsr     send
        lda     #$03            ; from here each read of FDATA fetches the next byte
        sta     FCTRL
        jsr     send            ; fetch the first one

        ldx     #$0000
magic:  jsr     get
        cmp     name,x
        beq     :+
        jmp     none
:       inx
        cpx     #$0004
        bne     magic
        ldx     #$0000
        stx     sum

part:   jsr     get
        sta     len
        jsr     get
        sta     len+1
        ora     len
        beq     check
        jsr     get
        sta     ptr
        jsr     get
        sta     ptr+1
        jsr     get
        sta     ptr+2
        ldy     #$0000
byte:   lda     FDATA           ; always ready: the loop is longer than a transfer
        sta     [ptr],y
        clc
        adc     sum
        sta     sum
        bcc     :+
        inc     sum+1
:       iny
        cpy     len
        bne     byte
        bra     part

check:  ldx     sum
        stx     want
        jsr     get
        cmp     want
        bne     bad
        jsr     get
        cmp     want+1
        bne     bad

        stz     FCTRL
        stz     LED
        ldx     #goend-gocode-1
:       lda     gocode,x
        sta     go,x
        dex
        bpl     :-
        jmp     go

gocode: lda     #$1F            ; all blocks on, block 4 write protected
        sta     BLOCKS
        stz     CTRL            ; boot ROM off
        sec
        xce                     ; emulation mode, as after a reset
        jmp     ($FFFC)
goend:

; Image damaged
bad:    stz     FCTRL
        jsr     cls             ; the image may have changed the screen
        say     tbad, 1, 2
        lda     #$15
blink:  sta     LED
        jsr     wait
        eor     #$3F
        bra     blink

; No image: copy this program to block RAM 4, run it from there, test PSRAM and SRAM
none:   stz     FCTRL
        jsr     toblock
        say     tnone, 1, 2
        say     tpsram, 1, 5
        say     tsram, 1, 4

        ldy     #SCREEN + 160 * 8 + 2 * 0       ; all characters
        lda     #$00
:       sta     a:$0000,y
        iny
        iny
        inc     a
        bne     :-
        ldy     #SCREEN + 160 * 13 + 2 * 0      ; all colours, as background
:       sta     a:$0001,y
        sta     a:$0003,y
        iny
        iny
        iny
        iny
        clc
        adc     #$10
        bne     :-

        jsr     pstest
        bcs     :+
        say     tgood, 13, 5
        bra     :++
:       say     terror, 13, 5
:
        lda     #$07
        sta     last
        stz     now
        jsr     memtest
        bcs     noram
        stz     WDOG
        say     tgood, 13, 4
        lda     #$00
counting:
        sta     LED
        jsr     wait
        inc     a
        bra     counting

noram:  stz     WDOG
        say     terror, 13, 4
        lda     #$07
        jmp     blink

toblock:
        ldx     #$07FF
:       lda     $F800,x
        sta     $F800,x
        dex
        bpl     :-
        stz     CTRL
        rts

; ---- Screen ----
; Clears the screen and writes the title
cls:    lda     #$01            ; picture on, no cursor
        sta     VCTRL
        stz     VTOP
        ldx     cstart
        rep     #$20
        .a16
        lda     #$0720          ; space, light grey on black
:       sta     a:$0000,x
        inx
        inx
        cpx     #SCREEN + 160 * 30 + 2 * 0
        bne     :-
        ldx     #SCREEN + 160 * 0 + 2 * 0
        lda     #$1F20          ; space, white on blue
:       sta     a:$0000,x
        inx
        inx
        cpx     #SCREEN + 160 * 1 + 2 * 0
        bne     :-
        sep     #$20
        .a8
        lda     #$1F
        sta     colour
        say     ttitle, 1, 0
        lda     #$07
        sta     colour
        rts

; Text at X, up to a zero, to screen address Y
print:  lda     a:$0000,x
        beq     :+
        sta     a:$0000,y
        lda     colour
        sta     a:$0001,y
        inx
        iny
        iny
        bra     print
:       rts

; A = 0-19 to screen address Y, in two characters
number: cmp     #10
        bcc     :+
        sbc     #10
        pha
        lda     #'1'
        bra     :++
:       pha
        lda     #' '
:       sta     a:$0000,y
        pla
        clc
        adc     #'0'
        sta     a:$0002,y
        rts

; ---- Speed test ----
test:   jsr     toblock
        jsr     cls
        say     ttest, 1, 2
        say     tspeed, 1, 4
        lda     #$01
        sta     phase
        ldx     #$3138          ; "816S"
        stx     sig
        ldx     #$5336
        stx     sig+2
        lda     SPEED
        sta     safe
        lda     #$07
        sta     last
        lda     #$5A            ; is there a second SRAM?
        sta     f:$0F1234
        lda     #$A5
        sta     f:$0F1235
        lda     f:$0F1234
        cmp     #$5A
        bne     :+
        lda     f:$0F1235
        cmp     #$A5
        bne     :+
        lda     #$0F
        sta     last
:       ldx     #$0000

nextsp: stx     idx
        lda     speeds,x
        beq     finish          ; all speeds passed
        sta     now
        ora     #$20
        sta     LED
        lda     now
        ldy     #SCREEN + 160 * 4 + 2 * 15
        jsr     number
        lda     #WDTIME
        sta     WDOG
        lda     now
        sta     SPEED
        jsr     blktest
        bcs     finish
        jsr     memtest
        bcs     finish
        ldx     idx
        inx
        bra     nextsp

finish: lda     safe
        sta     SPEED
        ldx     idx

; X = place of the speed that failed. The one before it is the result
found:  lda     #$3F
        sta     result
        cpx     #$0000
        beq     show
        dex
        stx     idx
        lda     speeds,x
        sta     result

; Lower SRAMTIME at that speed, down to where it makes no difference any more
        lda     #$02
        sta     phase
        lda     #$08
        sta     stime
        say     ttime, 1, 5
next:   ldx     idx
        lda     stime
        cmp     lowest,x
        beq     done
        dec     a
        sta     SRAMTIME
        ldy     #SCREEN + 160 * 5 + 2 * 15
        pha
        jsr     number
        pla
        ora     #$30
        sta     LED
        lda     #WDTIME
        sta     WDOG
        lda     result
        sta     now
        sta     SPEED
        jsr     memtest
        bcs     done
        dec     stime
        bra     next

done:   lda     safe
        sta     SPEED
        lda     #$08
        sta     SRAMTIME
show:   stz     WDOG
        jsr     cls             ; a crash can have changed the screen
        say     ttest, 1, 2
        lda     result
        cmp     #$3F
        beq     fails
        pha
        say     rspeed, 1, 4
        pla
        ldy     #SCREEN + 160 * 4 + 2 * 24
        jsr     number
        say     rtime, 1, 5
        lda     stime
        ldy     #SCREEN + 160 * 5 + 2 * 24
        jsr     number
        say     radvice, 1, 7
        bra     blinks
fails:  say     rfails, 1, 4
blinks: lda     result
        jsr     flash
        cmp     #$3F
        beq     blinks
        lda     stime
        ora     #$30
        jsr     flash
        bra     blinks

; The CPU crashed. In phase 1, WDOG tells at which speed
crashed:
        jsr     toblock
        lda     phase
        cmp     #$02
        beq     done
        ldx     #$0000
which:  lda     speeds,x
        beq     nores
        cmp     WDOG
        beq     :+
        inx
        bra     which
nores:  ldx     #$0000          ; not a speed from the list: no result
:       jmp     found

flash:  sta     LED             ; A on the LEDs, then dark. Keeps A
        pha
        lda     #24
        jsr     waits
        stz     LED
        lda     #8
        jsr     waits
        pla
        rts

waits:  sta     count
:       jsr     wait
        dec     count
        bne     :-
        rts

; Fills block RAM 1-2 ($2000-$5FFF) and then checks it. Carry set = error
blktest:
        ldy     bstart
        rep     #$20
        .a16
        lda     now
bword:  sta     a:$0000,y
        clc
        adc     #$3619
        iny
        iny
        cpy     #$6000
        bne     bword
        ldy     bstart
        lda     now
bcheck: cmp     a:$0000,y
        bne     vbad
        clc
        adc     #$3619
        iny
        iny
        cpy     #$6000
        bne     bcheck
        sep     #$20
        .a8
        clc
        rts

; Fills all SRAM banks from 1 on and then checks them. Carry set = error
memtest:
        lda     #$01
fbank:  jsr     setbank
        .a16
fword:  sta     [ptr],y
        sta     tmp             ; next number: 5 * n + $3619
        asl     a
        asl     a
        clc
        adc     tmp
        clc
        adc     #$3619
        iny
        iny
        bne     fword
        sep     #$20
        .a8
        lda     ptr+2
        cmp     last
        beq     verify
        inc     a
        bra     fbank

verify: lda     #$01
vbank:  jsr     setbank
        .a16
vword:  cmp     [ptr],y
        bne     vbad
        sta     tmp
        asl     a
        asl     a
        clc
        adc     tmp
        clc
        adc     #$3619
        iny
        iny
        bne     vword
        sep     #$20
        .a8
        lda     ptr+2
        cmp     last
        beq     vgood
        inc     a
        bra     vbank
vgood:  clc
        rts
vbad:   sep     #$20
        .a8
        sec
        rts

; Bank in A. Returns its first number in A (16 bits)
setbank:
        sta     ptr+2
        stz     ptr
        stz     ptr+1
        sta     state
        lda     now
        sta     state+1
        lda     #WDTIME
        sta     WDOG
        ldy     ystart
        rep     #$20
        .a16
        lda     state
        rts
        .a8

; PSRAM test: copies block RAM 1 to both chips, and back to block RAM 2.
; Carry set = error
pstest: stz     chip
:       jsr     pfill
        lda     #$03            ; to the PSRAM
        ldx     pstart
        jsr     dma
        bcs     pdone
        lda     chip
        eor     #$40
        sta     chip
        bne     :-

pback:  jsr     pfill
        rep     #$20
        .a16
        lda     pstart
        clc
        adc     #$2000
        tax
        sep     #$20
        .a8
        lda     #$01            ; from the PSRAM
        jsr     dma
        bcs     pdone
        ldx     pstart
:       lda     a:$0000,x
        cmp     a:$2000,x
        bne     pbad
        inx
        cpx     #$4000
        bne     :-
        lda     chip
        eor     #$40
        sta     chip
        bne     pback
        clc
pdone:  rts
pbad:   sec
        rts

; Fills block RAM 1 from pstart on. Different numbers for each chip
pfill:  lda     chip
        sta     seed
        sta     seed+1
        ldx     pstart
        rep     #$20
        .a16
        lda     seed
:       sta     a:$0000,x
        clc
        adc     #$3619
        inx
        inx
        cpx     #$4000
        bne     :-
        sep     #$20
        .a8
        rts

; Copies between X and the start of the chip, A = what to write to DMACTL
dma:    stx     MADDR
        stz     PADDR
        stz     PADDR+1
        ldy     plen
        sty     DMALEN
        pha
        lda     chip
        sta     PADDR+2
        pla
        sta     DMACTL
:       bit     DMACTL
        bmi     :-
        bvs     pbad            ; no answer
        clc
        rts

speeds: .byte   6, 7, 8, 9, 10, 11, 12, 14, 16, 0   ; 13 = 12 and 15 = 14
lowest: .byte   8, 7, 6, 5, 4, 4, 3, 3, 2       ; steps with PHI2 high at that speed

wait:   ldx     wstart          ; about 55 ms at 6 MHz
:       inx
        bne     :-
        rts

send:   sta     FDATA
:       bit     FCTRL
        bmi     :-
        rts

get:    bit     FCTRL           ; next byte in A, added to the sum
        bmi     get
        lda     FDATA
        pha
        clc
        adc     sum
        sta     sum
        bcc     :+
        inc     sum+1
:       pla
        rts

name:   .byte   "C816"
ttitle: .asciiz "C8161"
tload:  .asciiz "Loading the ROMs..."
tbad:   .asciiz "The ROM image is damaged. Write it to the flash chip again."
tnone:  .asciiz "No ROM image in the flash chip."
tpsram: .asciiz "PSRAM:      testing..."
tsram:  .asciiz "SRAM 0:     testing..."
tgood:  .asciiz "good      "
terror: .asciiz "ERRORS    "
ttest:  .asciiz "Speed test"
tspeed: .asciiz "CPU speed:       MHz"
ttime:  .asciiz "SRAMTIME:"
rspeed: .asciiz "Highest good speed:       MHz"
rtime:  .asciiz "Lowest good SRAMTIME:"
radvice: .asciiz "For daily use, take one step less speed and one more SRAMTIME."
rfails: .asciiz "The lowest speed already fails, or no clear result."
unused: rti

.segment "PARAMS"               ; $FFD0: the simulation changes these
wstart: .word   $0000           ; wait counts from here to $10000
ystart: .word   $0000           ; first address in each bank for the SRAM test
bstart: .word   $2000           ; first address for the block RAM test
cstart: .word   SCREEN          ; where clearing the screen starts
pstart: .word   $2000           ; first address in block RAM 1 for the PSRAM test
plen:   .word   $2000           ; $4000 - pstart

.segment "VECTORS"              ; $FFE0
        .word   0, 0
        .word   unused, unused, unused, unused, 0, unused   ; native
        .word   0, 0
        .word   unused, 0, unused, unused, reset, unused    ; emulation
