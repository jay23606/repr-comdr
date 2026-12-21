; repr-comdr SID test cartridge
; ==============================
;
; A test program for the sound chip (MIT license, written from scratch for
; repr-comdr). Like the diagnostic cartridge it is an Ultimax cartridge with
; 8 KB ROMH at $E000 and the font at $F000, so it runs without KERNAL and
; character ROM. Unlike it, it trusts RAM (zero page, screen, colour RAM):
; run the diagnostic cartridge first.
;
; It plays a C major scale on every voice with every waveform, one after the
; other, and marks the step on screen; then a volume sweep and a filter
; sweep. Then again.
; A step that stays silent points at that voice or waveform; a silent volume
; sweep with working steps points at the output stage; a filter sweep
; without its "wah" points at the filter capacitors (C70/C71) or the SID.
;
; Build: cargo run -p c64-hw --bin diagcart -- --sid sidtest.crt

VIC      = $D000
SID      = $D400
SIDVOL   = $D418
CIA1     = $DC00
CIA2     = $DD00
SCREEN   = $0400
COLRAM   = $D800

BLACK    = 0
WHITE    = 1
LBLUE    = 14
GREY     = 12
DGREY    = 11

STEP_ROW = 3            ; screen row of step 0
STEPS    = 12

; zero page
sptr     = $02          ; 2 bytes, string pointer
dst      = $04          ; 2 bytes, screen position
cdst     = $06          ; 2 bytes, colour RAM position
color    = $08
step     = $09
vo       = $0A          ; register offset of the voice (0, 7, 14)
wave     = $0B
note     = $0C
vol      = $0D

        * = $E000

reset:  sei
        cld
        ldx #$FF
        txs
        lda #$37
        sta $01
        lda #$2F
        sta $00
        ldx #vic_init_end - vic_init - 1
@vic:   lda vic_init,x
        sta VIC,x
        dex
        bpl @vic
        lda #$7F
        sta CIA1+$0D
        sta CIA2+$0D
        lda #$03                ; VIC bank 0
        sta CIA2+$02
        sta CIA2+$00

        ldx #0                  ; clear the screen
@clr:   lda #' '
        sta SCREEN,x
        sta SCREEN+$100,x
        sta SCREEN+$200,x
        sta SCREEN+$2E8,x
        lda #DGREY
        sta COLRAM,x
        sta COLRAM+$100,x
        sta COLRAM+$200,x
        sta COLRAM+$2E8,x
        inx
        bne @clr

        lda #<texts
        sta sptr
        lda #>texts
        sta sptr+1
@text:  jsr print
        bcc @text

        ldx #$18                ; SID silent, all registers zero
        lda #0
@sid:   sta SID,x
        dex
        bpl @sid

; --------------------------------------------------------------------------
main:   lda #$0F
        sta SIDVOL
        lda #0
        sta step
@step:  lda #WHITE
        jsr mark
        lda step                ; voice = step / 4, waveform = step & 3
        lsr a
        lsr a
        tax
        lda voice_off,x
        sta vo
        lda step
        and #3
        tax
        lda waves,x
        sta wave
        ldx vo
        lda #$00
        sta SID+2,x
        lda #$08                ; pulse width 50 %
        sta SID+3,x
        lda #$00                ; attack 2 ms, decay 6 ms
        sta SID+5,x
        lda #$F0                ; sustain full, release 6 ms
        sta SID+6,x
        lda #0
        sta note
@note:  ldy note
        ldx vo
        lda scale_lo,y
        sta SID,x
        lda scale_hi,y
        sta SID+1,x
        lda wave
        ora #1
        sta SID+4,x
        lda #70                 ; ~0.09 s
        jsr wait
        ldx vo
        lda wave
        sta SID+4,x
        lda #8
        jsr wait
        inc note
        lda note
        cmp #8
        bne @note
        lda #GREY
        jsr mark
        inc step
        lda step
        cmp #STEPS
        bne @step

        ; Volume sweep: one sawtooth tone on voice 1, volume 15 down to 0.
        lda #WHITE
        jsr mark
        lda #$CE
        sta SID
        lda #$22
        sta SID+1
        lda #$21
        sta SID+4
        lda #15
        sta vol
@vol:   lda vol
        sta SIDVOL
        lda #50
        jsr wait
        dec vol
        bpl @vol
        lda #$20
        sta SID+4
        lda #GREY
        jsr mark

        ; Filter sweep: voice 1 sawtooth C3 through the low pass with full
        ; resonance, cutoff up and down. With good filter capacitors (C70,
        ; C71) it is the classic "wah"; with a bad one the sweep is missing
        ; (plain buzz) or the tone is gone.
        inc step
        lda #WHITE
        jsr mark
        lda #$B4
        sta SID
        lda #$08
        sta SID+1
        lda #0
        sta SID+$15
        sta SID+$16
        sta vol                 ; vol = cutoff (FC high byte) here
        lda #$F1                ; resonance 15, voice 1 filtered
        sta SID+$17
        lda #$1F                ; low pass, volume 15
        sta SIDVOL
        lda #$21
        sta SID+4
@up:    lda vol
        sta SID+$16
        lda #20
        jsr wait
        lda vol
        clc
        adc #1
        sta vol
        cmp #$20                ; up to ~1.5 kHz, the "wah" range
        bne @up
@down:  dec vol
        lda vol
        sta SID+$16
        lda #20
        jsr wait
        lda vol
        bne @down
        lda #$20
        sta SID+4
        lda #0
        sta SID+$17
        lda #$0F
        sta SIDVOL
        lda #GREY
        jsr mark
        jmp main

; Colour the row of the current step (A = colour; step STEPS = volume row).
mark:   sta color
        lda step
        clc
        adc #STEP_ROW
        tax
        ldy #0
        jsr at
        ldy #39
@c:     lda color
        sta (cdst),y
        dey
        bpl @c
        rts

; Wait A x 1280 cycles.
wait:   tax
@outer: ldy #0
@inner: dey
        bne @inner
        dex
        bne @outer
        rts

; Print one text record (row, column, colour, screen codes, $FF).
; Carry set at the end of the list.
print:  ldy #0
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

nmi:
irq:    rti

voice_off:
        .byte 0, 7, 14
waves:
        .byte $10, $20, $40, $80        ; triangle, sawtooth, pulse, noise
; C major scale C4-C5 at the PAL clock (Hz x 17.03).
scale_lo:
        .byte $67, $89, $ED, $3B, $13, $45, $DA, $CE
scale_hi:
        .byte $11, $13, $15, $17, $1A, $1D, $20, $22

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

texts:
        .byte 0, 1, LBLUE
        .scr "REPR-COMDR SID TEST CARTRIDGE V0.2"
        .byte $FF
        .byte 1, 1, GREY
        .scr "FREE SOFTWARE, MIT LICENSE"
        .byte $FF
        .byte 3, 1, GREY
        .scr "VOICE 1  TRIANGLE   SCALE C4-C5"
        .byte $FF
        .byte 4, 1, GREY
        .scr "VOICE 1  SAWTOOTH   SCALE C4-C5"
        .byte $FF
        .byte 5, 1, GREY
        .scr "VOICE 1  PULSE      SCALE C4-C5"
        .byte $FF
        .byte 6, 1, GREY
        .scr "VOICE 1  NOISE      SCALE C4-C5"
        .byte $FF
        .byte 7, 1, GREY
        .scr "VOICE 2  TRIANGLE   SCALE C4-C5"
        .byte $FF
        .byte 8, 1, GREY
        .scr "VOICE 2  SAWTOOTH   SCALE C4-C5"
        .byte $FF
        .byte 9, 1, GREY
        .scr "VOICE 2  PULSE      SCALE C4-C5"
        .byte $FF
        .byte 10, 1, GREY
        .scr "VOICE 2  NOISE      SCALE C4-C5"
        .byte $FF
        .byte 11, 1, GREY
        .scr "VOICE 3  TRIANGLE   SCALE C4-C5"
        .byte $FF
        .byte 12, 1, GREY
        .scr "VOICE 3  SAWTOOTH   SCALE C4-C5"
        .byte $FF
        .byte 13, 1, GREY
        .scr "VOICE 3  PULSE      SCALE C4-C5"
        .byte $FF
        .byte 14, 1, GREY
        .scr "VOICE 3  NOISE      SCALE C4-C5"
        .byte $FF
        .byte 15, 1, GREY
        .scr "VOLUME   15 TO 0    VOICE 1 C5"
        .byte $FF
        .byte 16, 1, GREY
        .scr "FILTER   LOW PASS   SWEEP, VOICE 1"
        .byte $FF
        .byte 18, 1, DGREY
        .scr "THE WHITE LINE PLAYS NOW. SILENCE ON ONE"
        .byte $FF
        .byte 19, 1, DGREY
        .scr "LINE POINTS AT THAT VOICE OR WAVEFORM."
        .byte $FF
        .byte $FF

vic_init:
        .byte 0, 0, 0, 0, 0, 0, 0, 0
        .byte 0, 0, 0, 0, 0, 0, 0, 0
        .byte 0                         ; $D010
        .byte $1B                       ; $D011 text mode, display on
        .byte 0                         ; $D012
        .byte 0, 0                      ; $D013/$D014
        .byte 0                         ; $D015 sprites off
        .byte $08                       ; $D016 40 columns
        .byte 0                         ; $D017
        .byte $1C                       ; $D018 screen $0400, characters ROMH $F000
        .byte $FF                       ; $D019
        .byte 0                         ; $D01A
        .byte 0, 0, 0, 0, 0             ; $D01B-$D01F
        .byte DGREY                     ; $D020 border
        .byte BLACK                     ; $D021 background
        .byte 0, 0, 0
        .byte 0, 0
        .byte 0, 0, 0, 0, 0, 0, 0, 0
vic_init_end:

        .org $F000
font:
        .include "font.s"

        .org $FFFA
        .word nmi, reset, irq
