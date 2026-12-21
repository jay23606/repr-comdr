; repr-comdr diagnostic cartridge
; ================================
;
; Our own free replacement for a "Dead Test" style cartridge (MIT license,
; written from scratch for repr-comdr; no Commodore code). It runs on the
; simulated board in the game and on a real C64.
;
; Ultimax cartridge (/GAME low, /EXROM high): 8 KB ROMH at $E000-$FFFF. In
; Ultimax mode the machine needs neither the KERNAL/BASIC ROM nor the
; character ROM, and only RAM $0000-$0FFF is mapped. The VIC-II fetches
; character shapes from ROMH ($3000-$3FFF in its bank maps to ROMH
; $F000-$FFFF), so the font lives at $F000.
;
; Flow:
;  1. Initialise VIC-II, CIAs, SID without touching RAM.
;  2. Test zero page and stack page with registers only. On a fault the
;     whole screen flashes: N flashes = lowest bad data bit + 1, then a pause.
;  3. With a working stack: test screen RAM and colour RAM once, then loop
;     testing RAM $0200-$03FF/$0800-$0FFF and both CIAs, redrawing results.
;  4. With our test harness (loopback plugs: keyboard connector CIA 1
;     PA0-7 <-> PB0-7, user port CIA 2 PB0-3 <-> PB4-7; our own design, not
;     Commodore's) the ports are tested both ways; without it the rows say
;     NO HARNESS.
;  5. SID readback, silent (volume 0): voice 3 at the top frequency must
;     move OSC3 ($D41B), the test bit must hold it at 0, and ENV3 ($D41C)
;     must climb to $FF on a fast attack and fall to 0 on release. A dead
;     or unseated SID fails it without anybody listening.
;  6. At the end of every pass a sound test: one tone on each SID voice
;     (triangle, sawtooth, pulse), about a quarter of a second each.
;
; Build: cargo run -p c64-hw --bin diagcart -- diag.crt   (or .bin)

; --- hardware -------------------------------------------------------------
VIC      = $D000
BORDER   = $D020
BGCOL    = $D021
RASTER   = $D012
SCROLY   = $D011
SPR7X    = $D00E        ; scratch counter while RAM is not trusted
SID      = $D400
SIDVOL   = $D418
CIA1     = $DC00
CIA2     = $DD00
SCREEN   = $0400
COLRAM   = $D800

; colours
BLACK    = 0
WHITE    = 1
RED      = 2
GREEN    = 5
LBLUE    = 14
GREY     = 12
DGREY    = 11
LGREY    = 15

; --- zero page (used only after it passed the test) ------------------------
ptr      = $02          ; 2 bytes, RAM test pointer / CIA base
pat      = $04
bad      = $05
scrbad   = $06
colbad   = $07
cia1bad  = $08
cia2bad  = $09
pass     = $0A          ; 2 bytes BCD, low byte first
endpg    = $0C
tmp      = $0D
color    = $0E
startpg  = $0F
sptr     = $10          ; 2 bytes, string pointer
dst      = $12          ; 2 bytes, screen position
cdst     = $14          ; 2 bytes, colour RAM position
ramtotal = $16          ; RAM bad bits, sticky over passes
kbbad    = $17          ; keyboard port loopback bad bits (harness)
upbad    = $18          ; user port loopback bad bits (harness)
harn     = $19          ; 1 = test harness detected, 0 = none, $FF = not tested yet
sidbad   = $1A          ; SID readback bad bits, sticky over passes

STATUS_COL = 27

        * = $E000

; ==========================================================================
; 1. Reset: no RAM, no stack
; ==========================================================================
reset:  sei
        cld
        ldx #$FF
        txs
        lda #$37                ; 6510 port: default banking, data first
        sta $01
        lda #$2F                ; then the data direction
        sta $00

        ldx #vic_init_end - vic_init - 1
@vic:   lda vic_init,x
        sta VIC,x
        dex
        bpl @vic

        lda #$7F                ; CIA interrupts off
        sta CIA1+$0D
        sta CIA2+$0D
        lda #$00                ; timers stopped
        sta CIA1+$0E
        sta CIA1+$0F
        sta CIA2+$0E
        sta CIA2+$0F
        lda #$03                ; VIC bank 0 ($0000-$3FFF)
        sta CIA2+$02
        sta CIA2+$00
        lda #$00
        sta SIDVOL

; ==========================================================================
; 2. Zero page and stack page, registers only
; ==========================================================================
        ldx #2                  ; $00/$01 are the 6510 port, not RAM
@zw1:   txa
        sta $00,x
        inx
        bne @zw1
        ldx #2
@zr1:   txa
        eor $00,x
        bne early_fail
        inx
        bne @zr1
        ldx #2
@zw2:   txa
        eor #$FF
        sta $00,x
        inx
        bne @zw2
        ldx #2
@zr2:   txa
        eor #$FF
        eor $00,x
        bne early_fail
        inx
        bne @zr2

        ldx #0
@sw1:   txa
        sta $0100,x
        inx
        bne @sw1
@sr1:   txa
        eor $0100,x
        bne early_fail
        inx
        bne @sr1
@sw2:   txa
        eor #$FF
        sta $0100,x
        inx
        bne @sw2
@sr2:   txa
        eor #$FF
        eor $0100,x
        bne early_fail
        inx
        bne @sr2
        jmp stage3

; A = bad bits (not zero). Flash the whole screen: Y = lowest bad bit + 1.
early_fail:
        ldy #0
@bit:   iny
        lsr a
        bcc @bit
        lda #$0B                ; display off: the whole screen is border
        sta SCROLY
@again: tya
        tax
@flash: lda #WHITE
        sta BORDER
        lda #20
        sta SPR7X
@w1:    lda RASTER
        bne @w1
@w1b:   lda RASTER
        beq @w1b
        dec SPR7X
        bne @w1
        lda #BLACK
        sta BORDER
        lda #20
        sta SPR7X
@w2:    lda RASTER
        bne @w2
@w2b:   lda RASTER
        beq @w2b
        dec SPR7X
        bne @w2
        dex
        bne @flash
        lda #100                ; pause before repeating
        sta SPR7X
@w3:    lda RASTER
        bne @w3
@w3b:   lda RASTER
        beq @w3b
        dec SPR7X
        bne @w3
        jmp @again

; ==========================================================================
; 3. Stack works: the rest may use subroutines
; ==========================================================================
stage3:
        lda #$04                ; screen RAM, tested before anything is shown
        sta ptr+1
        lda #$08
        sta endpg
        jsr ram_test
        lda bad
        sta scrbad
        jsr color_test
        lda #0
        sta pass
        sta pass+1
        sta ramtotal
        lda #$FF                ; harness not tested yet: rows stay empty
        sta harn
        lda #0
        sta cia1bad
        sta cia2bad
        sta sidbad
        jsr draw

main_loop:
        lda #$02
        sta ptr+1
        lda #$04
        sta endpg
        jsr ram_test
        lda bad
        ora ramtotal
        sta ramtotal
        lda #$08
        sta ptr+1
        lda #$10
        sta endpg
        jsr ram_test
        lda bad
        ora ramtotal
        sta ramtotal

        lda #<CIA1
        sta ptr
        lda #>CIA1
        sta ptr+1
        jsr cia_test
        ora cia1bad
        sta cia1bad
        lda #<CIA2
        sta ptr
        lda #>CIA2
        sta ptr+1
        jsr cia_test
        ora cia2bad
        sta cia2bad

        jsr sid_test
        ora sidbad
        sta sidbad
        jsr harness_test
        jsr sound_test

        sed
        clc
        lda pass
        adc #1
        sta pass
        lda pass+1
        adc #0
        sta pass+1
        cld

        jsr draw
        jmp main_loop

; --------------------------------------------------------------------------
; Harness test. Keyboard connector: walking zero (and $00/$FF) from PA to
; PB, then from PB to PA. User port: PB0-3 out to PB4-7 in, then back.
; Out: harn, kbbad, upbad.
harness_test:
        lda #0
        sta kbbad
        sta upbad
        sta harn
        lda #$FF                ; PA out = $00, PB in: $FF without harness
        sta CIA1+2
        lda #0
        sta CIA1+3
        sta CIA1
        lda CIA1+1
        cmp #$FF
        bne @have
        jmp @done
@have:  inc harn
        ldx #9
@ab:    lda kpats,x
        sta CIA1
        eor CIA1+1
        ora kbbad
        sta kbbad
        dex
        bpl @ab
        lda #0                  ; now PB out, PA in
        sta CIA1+2
        lda #$FF
        sta CIA1+3
        ldx #9
@ba:    lda kpats,x
        sta CIA1+1
        eor CIA1
        ora kbbad
        sta kbbad
        dex
        bpl @ba

        lda #$0F                ; user port: PB0-3 out, PB4-7 in
        sta CIA2+3
        ldx #9
@u1:    lda kpats,x
        and #$0F
        sta tmp
        sta CIA2+1
        lda CIA2+1
        lsr a
        lsr a
        lsr a
        lsr a
        eor tmp
        asl a                   ; mismatches on PB4-7
        asl a
        asl a
        asl a
        ora upbad
        sta upbad
        dex
        bpl @u1
        lda #$F0                ; PB4-7 out, PB0-3 in
        sta CIA2+3
        ldx #9
@u2:    lda kpats,x
        and #$F0
        sta tmp
        sta CIA2+1
        lda CIA2+1
        asl a
        asl a
        asl a
        asl a
        eor tmp
        lsr a                   ; mismatches on PB0-3
        lsr a
        lsr a
        lsr a
        ora upbad
        sta upbad
        dex
        bpl @u2
@done:  lda #0                  ; ports back to inputs (CIA 2 PA = VIC bank: untouched)
        sta CIA1+2
        sta CIA1+3
        sta CIA2+3
        rts

kpats:  .byte $FE, $FD, $FB, $F7, $EF, $DF, $BF, $7F, $00, $FF

; Row X: harness result A, or NO HARNESS.
hstatus:
        ldy harn
        bmi @end
        bne @res
        ldy #STATUS_COL
        jsr at
        lda #GREY
        sta color
        ldx #0
@t:     lda nh_text,x
        cmp #$FF
        beq @end
        stx pat
        jsr putc
        ldx pat
        inx
        bne @t
@end:   rts
@res:   jmp status

nh_text:
        .scr "NO HARNESS"
        .byte $FF

; --------------------------------------------------------------------------
; SID readback of voice 3 at volume 0. Out: A = bad bits: bit 0 OSC3 does
; not move, bit 1 OSC3 not 0 with the test bit, bit 2 ENV3 does not reach
; $FF after the attack, bit 3 ENV3 does not fall to 0 after the release.
sid_test:
        lda #0
        sta SIDVOL
        sta tmp
        lda #$FF                ; top frequency: OSC3 moves every cycle
        sta SID+14
        sta SID+15
        lda #$00                ; attack 2 ms, decay 6 ms
        sta SID+19
        lda #$F0                ; sustain 15, release 6 ms
        sta SID+20
        lda #$21                ; sawtooth, gate on
        sta SID+18
        lda $D41B
        cmp $D41B
        bne @moves
        lda #1
        sta tmp
@moves: ldx #3                  ; ~4 ms: attack done
        jsr shortwait
        lda $D41C
        cmp #$FF
        beq @att
        lda tmp
        ora #4
        sta tmp
@att:   lda #$28                ; sawtooth + test bit, gate off
        sta SID+18
        lda $D41B
        beq @held
        lda tmp
        ora #2
        sta tmp
@held:  ldx #40                 ; ~50 ms: release done
        jsr shortwait
        lda $D41C
        beq @rel
        lda tmp
        ora #8
        sta tmp
@rel:   lda #$00                ; voice 3 quiet again
        sta SID+18
        lda tmp
        rts

; X x 1280 cycles. Clobbers X, Y.
shortwait:
        ldy #0
@w:     dey
        bne @w
        dex
        bne shortwait
        rts

; --------------------------------------------------------------------------
; Sound test: C, E, G on voices 1, 2, 3 with triangle, sawtooth, pulse.
; Nothing to check in software: the technician listens.
sound_test:
        lda #$0F
        sta SIDVOL
        ldx #0
@voice: ldy voice_off,x
        lda notes_lo,x
        sta SID,y
        lda notes_hi,x
        sta SID+1,y
        lda #$00
        sta SID+2,y
        lda #$08                ; pulse width 50 %
        sta SID+3,y
        lda #$09                ; attack 2 ms, decay 750 ms
        sta SID+5,y
        lda #$A0                ; sustain 10, release 6 ms
        sta SID+6,y
        lda waves,x
        ora #1                  ; gate on
        sta SID+4,y
        jsr wait
        ldy voice_off,x
        lda waves,x             ; gate off
        sta SID+4,y
        inx
        cpx #3
        bne @voice
        jsr wait                ; let the last tone die away
        rts

; About 0.26 s: 200 x 256 x 5 cycles. Keeps X.
wait:   stx tmp
        ldx #200
@outer: ldy #0
@inner: dey
        bne @inner
        dex
        bne @outer
        ldx tmp
        rts

voice_off:
        .byte 0, 7, 14
notes_lo:
        .byte $CA, $D6, $26     ; C5, E5, G5 at the PAL clock
notes_hi:
        .byte $22, $2B, $34
waves:
        .byte $10, $20, $40

; --------------------------------------------------------------------------
; RAM test of pages [ptr+1, endpg). Patterns $00 $FF $55 $AA, then each byte
; = its low address byte EOR page (finds address line faults).
; Out: bad = OR of all wrong bits.
; --------------------------------------------------------------------------
ram_test:
        lda ptr+1
        sta startpg
        lda #0
        sta bad
        sta ptr
        ldx #0
@pat:   lda patterns,x
        sta pat
        lda startpg
        sta ptr+1
@wp:    ldy #0
@w:     lda pat
        cpx #4
        bne @wf
        tya
        eor ptr+1
@wf:    sta (ptr),y
        iny
        bne @w
        inc ptr+1
        lda ptr+1
        cmp endpg
        bne @wp

        lda startpg
        sta ptr+1
@rp:    ldy #0
@r:     lda pat
        cpx #4
        bne @rf
        tya
        eor ptr+1
@rf:    eor (ptr),y
        ora bad
        sta bad
        iny
        bne @r
        inc ptr+1
        lda ptr+1
        cmp endpg
        bne @rp

        inx
        cpx #5
        bne @pat
        rts

patterns:
        .byte $00, $FF, $55, $AA, $00

; --------------------------------------------------------------------------
; Colour RAM $D800-$DBFF: 4 bits wide, the upper nibble reads open bus.
; Out: colbad = wrong bits (low nibble).
; --------------------------------------------------------------------------
color_test:
        lda #0
        sta colbad
        sta ptr
        ldx #3
@pat:   lda #>COLRAM
        sta ptr+1
@wp:    ldy #0
        lda cpatterns,x
@w:     sta (ptr),y
        iny
        bne @w
        inc ptr+1
        lda ptr+1
        cmp #>COLRAM + 4
        bne @wp
        lda #>COLRAM
        sta ptr+1
@rp:    ldy #0
@r:     lda (ptr),y
        eor cpatterns,x
        and #$0F
        ora colbad
        sta colbad
        iny
        bne @r
        inc ptr+1
        lda ptr+1
        cmp #>COLRAM + 4
        bne @rp
        dex
        bpl @pat
        rts

cpatterns:
        .byte $00, $0F, $05, $0A

; --------------------------------------------------------------------------
; CIA at (ptr): port B data direction register reads back, timer A counts.
; Out: A = 0 when good.
; --------------------------------------------------------------------------
cia_test:
        ldy #$03                ; DDRB
        lda #$55
        sta (ptr),y
        lda (ptr),y
        cmp #$55
        bne @bad
        lda #$AA
        sta (ptr),y
        lda (ptr),y
        cmp #$AA
        bne @bad
        lda #$00                ; back to inputs
        sta (ptr),y

        ldy #$04                ; timer A latch = $FFFF
        lda #$FF
        sta (ptr),y
        iny
        sta (ptr),y
        ldy #$0E                ; force load, start, continuous
        lda #$11
        sta (ptr),y
        ldy #$04
        lda (ptr),y
        sta tmp
        nop
        nop
        nop
        nop
        lda (ptr),y             ; low byte must have moved...
        cmp tmp
        beq @bad
        iny                     ; ...and the high byte not yet
        lda (ptr),y
        cmp #$FF
        bne @bad
        ldy #$0E
        lda #$00
        sta (ptr),y
        rts                     ; A = 0
@bad:   ldy #$0E
        lda #$00
        sta (ptr),y
        lda #1
        rts

; ==========================================================================
; Screen output
; ==========================================================================
draw:
        lda #<SCREEN            ; clear screen and colour RAM
        sta dst
        lda #>SCREEN
        sta dst+1
        lda #<COLRAM
        sta cdst
        lda #>COLRAM
        sta cdst+1
        ldx #4
@page:  ldy #0
@clr:   lda #' '
        sta (dst),y
        lda #LGREY
        sta (cdst),y
        iny
        bne @clr
        inc dst+1
        inc cdst+1
        dex
        bne @page

        lda #<texts
        sta sptr
        lda #>texts
        sta sptr+1
@text:  jsr print
        bcc @text

        ldx #3                  ; zero page / stack: we would not be here otherwise
        lda #0
        jsr status
        ldx #4
        lda #0
        jsr status
        ldx #5
        lda scrbad
        jsr status
        ldx #6
        lda ramtotal
        jsr status
        ldx #7
        lda colbad
        jsr status
        ldx #8
        lda cia1bad
        jsr status_nobits
        ldx #9
        lda cia2bad
        jsr status_nobits
        ldx #10
        lda sidbad
        jsr status_nobits

        ldx #11                 ; pass counter
        ldy #6
        jsr at
        lda #WHITE
        sta color
        lda pass+1
        jsr hex2
        lda pass
        jsr hex2

        ldx #19
        lda kbbad
        jsr hstatus
        ldx #20
        lda upbad
        jsr hstatus

        lda scrbad              ; border: grey = all good, red = a fault
        ora ramtotal
        ora colbad
        ora cia1bad
        ora cia2bad
        ora sidbad
        beq @good
        lda #RED
        .byte $2C               ; BIT abs: skips the next lda
@good:  lda #DGREY
        sta BORDER
        rts

; Record at (sptr): row, column, colour, screen codes..., $FF.
; A row of $FF ends the table (carry set). sptr advances past the record.
print:
        ldy #0
        lda (sptr),y
        cmp #$FF
        beq @end
        tax
        iny
        lda (sptr),y
        pha
        iny
        lda (sptr),y
        sta color
        pla
        tay
        jsr at
        lda sptr
        clc
        adc #3
        sta sptr
        bcc @loop
        inc sptr+1
@loop:  ldy #0
        lda (sptr),y
        inc sptr
        bne @nc
        inc sptr+1
@nc:    cmp #$FF
        beq @done
        jsr putc
        jmp @loop
@done:  clc
        rts
@end:   sec
        rts

; Position output at row X, column Y.
at:     lda rows_lo,x
        sta dst
        sta cdst
        lda rows_hi,x
        sta dst+1
        clc
        adc #>[COLRAM - SCREEN]
        sta cdst+1
        tya
        clc
        adc dst
        sta dst
        sta cdst
        bcc @ok
        inc dst+1
        inc cdst+1
@ok:    rts

; Write screen code A at the output position in the current colour.
putc:   ldy #0
        sta (dst),y
        lda color
        sta (cdst),y
        inc dst
        inc cdst
        bne @ok
        inc dst+1
        inc cdst+1
@ok:    rts

; Two hex digits of A.
hex2:   pha
        lsr a
        lsr a
        lsr a
        lsr a
        jsr hexdig
        pla
        and #$0F
hexdig: tax
        lda hexchars,x
        jmp putc

; Row X: "OK" or "BAD" and the bad bits (A = mask), from STATUS_COL.
status: sta tmp
        ldy #STATUS_COL
        jsr at
        lda tmp
        beq ok_text
        jsr bad_text
        lda #' '
        jsr putc
        ldx #7                  ; bits 7..0: digit when bad, dot when good
@bit:   asl tmp
        bcc @dot
        txa
        clc
        adc #'0'
        bne @put
@dot:   lda #'.'
@put:   stx pat
        jsr putc
        ldx pat
        dex
        bpl @bit
        rts

status_nobits:
        sta tmp
        ldy #STATUS_COL
        jsr at
        lda tmp
        beq ok_text
bad_text:
        lda #RED
        sta color
        lda #'B' - 64
        jsr putc
        lda #'A' - 64
        jsr putc
        lda #'D' - 64
        jmp putc
ok_text:
        lda #GREEN
        sta color
        lda #'O' - 64
        jsr putc
        lda #'K' - 64
        jmp putc

nmi:
irq:    rti

; --- data -----------------------------------------------------------------
hexchars:
        .scr "0123456789ABCDEF"

rows_lo:
        .byte <[SCREEN+0*40], <[SCREEN+1*40], <[SCREEN+2*40], <[SCREEN+3*40], <[SCREEN+4*40]
        .byte <[SCREEN+5*40], <[SCREEN+6*40], <[SCREEN+7*40], <[SCREEN+8*40], <[SCREEN+9*40]
        .byte <[SCREEN+10*40], <[SCREEN+11*40], <[SCREEN+12*40], <[SCREEN+13*40], <[SCREEN+14*40]
        .byte <[SCREEN+15*40], <[SCREEN+16*40], <[SCREEN+17*40], <[SCREEN+18*40], <[SCREEN+19*40]
        .byte <[SCREEN+20*40], <[SCREEN+21*40], <[SCREEN+22*40], <[SCREEN+23*40], <[SCREEN+24*40]
rows_hi:
        .byte >[SCREEN+0*40], >[SCREEN+1*40], >[SCREEN+2*40], >[SCREEN+3*40], >[SCREEN+4*40]
        .byte >[SCREEN+5*40], >[SCREEN+6*40], >[SCREEN+7*40], >[SCREEN+8*40], >[SCREEN+9*40]
        .byte >[SCREEN+10*40], >[SCREEN+11*40], >[SCREEN+12*40], >[SCREEN+13*40], >[SCREEN+14*40]
        .byte >[SCREEN+15*40], >[SCREEN+16*40], >[SCREEN+17*40], >[SCREEN+18*40], >[SCREEN+19*40]
        .byte >[SCREEN+20*40], >[SCREEN+21*40], >[SCREEN+22*40], >[SCREEN+23*40], >[SCREEN+24*40]

; row, column, colour, text, $FF
texts:
        .byte 0, 1, LBLUE
        .scr "REPR-COMDR DIAGNOSTIC CARTRIDGE V0.1"
        .byte $FF
        .byte 1, 1, GREY
        .scr "FREE SOFTWARE, MIT LICENSE"
        .byte $FF
        .byte 3, 1, LGREY
        .scr "ZERO PAGE  $0002-$00FF"
        .byte $FF
        .byte 4, 1, LGREY
        .scr "STACK PAGE $0100-$01FF"
        .byte $FF
        .byte 5, 1, LGREY
        .scr "SCREEN RAM $0400-$07FF"
        .byte $FF
        .byte 6, 1, LGREY
        .scr "RAM        $0200-$0FFF"
        .byte $FF
        .byte 7, 1, LGREY
        .scr "COLOR RAM  $D800-$DBFF"
        .byte $FF
        .byte 8, 1, LGREY
        .scr "CIA 1      $DC00"
        .byte $FF
        .byte 9, 1, LGREY
        .scr "CIA 2      $DD00"
        .byte $FF
        .byte 10, 1, LGREY
        .scr "SID        $D41B-$D41C"
        .byte $FF
        .byte 12, 1, LGREY
        .scr "SOUND      $D400  LISTEN: C E G"
        .byte $FF
        .byte 19, 1, LGREY
        .scr "KEYBOARD PORT (HARNESS)"
        .byte $FF
        .byte 20, 1, LGREY
        .scr "USER PORT     (HARNESS)"
        .byte $FF
        .byte 11, 1, LGREY
        .scr "PASS"
        .byte $FF
        .byte 13, 1, GREY
        .scr "BOARD 250469: D0-D3 = U10, D4-D7 = U11,"
        .byte $FF
        .byte 14, 1, GREY
        .scr "COLOR RAM IS INSIDE U8 (SUPER PLA)."
        .byte $FF
        .byte 16, 1, GREY
        .scr "ZERO PAGE OR STACK FAULT: THE SCREEN"
        .byte $FF
        .byte 17, 1, GREY
        .scr "FLASHES N TIMES, N = BAD DATA BIT + 1."
        .byte $FF
        .byte $FF

vic_init:
        .byte 0, 0, 0, 0, 0, 0, 0, 0    ; sprite positions
        .byte 0, 0, 0, 0, 0, 0, 0, 0
        .byte 0                         ; $D010 sprite X MSB
        .byte $1B                       ; $D011 text mode, display on, 25 rows
        .byte 0                         ; $D012 raster compare
        .byte 0, 0                      ; $D013/$D014 light pen
        .byte 0                         ; $D015 sprites off
        .byte $08                       ; $D016 40 columns
        .byte 0                         ; $D017
        .byte $1C                       ; $D018 screen $0400, characters $3000 (= ROMH $F000)
        .byte $FF                       ; $D019 acknowledge interrupts
        .byte 0                         ; $D01A no raster interrupts
        .byte 0, 0, 0, 0, 0             ; $D01B-$D01F
        .byte DGREY                     ; $D020 border
        .byte BLACK                     ; $D021 background
        .byte 0, 0, 0                   ; $D022-$D024
        .byte 0, 0                      ; $D025/$D026
        .byte 0, 0, 0, 0, 0, 0, 0, 0    ; $D027-$D02E sprite colours
vic_init_end:

        .org $F000
font:
        .include "font.s"

        .org $FFFA
        .word nmi, reset, irq
