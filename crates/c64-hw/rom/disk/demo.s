; DEMO: music for all three voices and the filter, colours, a scroller.
; Music: J. S. Bach, Prelude in C major BWV 846 (public domain), our own
; arrangement: one line per bar with the five notes of its broken chord.
        .include "lib.s"

BARS     = 35
SPEED    = 7                    ; frames per sixteenth
LOGO     = 1                    ; first screen row of the logo

tick     = $10                  ; frames until the next note
six      = $11                  ; sixteenth in the bar, 0-15
chord    = $12                  ; pointer to the five notes
bar      = $14
phase    = $15
lfo      = $16
line     = $17
glyph    = $18                  ; pointer
letter   = $1A
bits     = $1B
scroll   = $1C
text     = $1D                  ; pointer
voice    = $1F
work     = $20

texts:  .byte $FF

tool:   lda #$33                ; the character ROM shows at $D000
        sta $01
        ldx #0                  ; copy the letters we blow up
@copy:  lda $D000,x
        sta $C000,x
        inx
        bne @copy
        lda #$37
        sta $01
        lda #0
        sta letter
@logo:  jsr draw
        inc letter
        lda letter
        cmp #9
        bne @logo

        lda #$00
        sta tick
        sta lfo
        sta phase
        sta scroll
        jsr tune
        jsr rewind
        lda #$09                ; voice 1: plucked
        sta SID+$05
        lda #$48
        sta SID+$06
        lda #$2A                ; voice 2: the bass
        sta SID+$05+7
        lda #$88
        sta SID+$06+7
        lda #$2A                ; voice 3: the tenor
        sta SID+$05+14
        lda #$68
        sta SID+$06+14
        lda #$53                ; resonance 5, voices 1 and 2 filtered
        sta SID+$17
        lda #$1C                ; low pass, volume 12
        sta SID+$18

loop:   jsr frame
        jsr stop
        jsr play
        jsr sweep
        jsr waves
        jsr ticker
        jmp loop

; ---- music ----------------------------------------------------------------
tune:   lda #<notes
        sta chord
        lda #>notes
        sta chord+1
        lda #0
        sta bar
        sta six
        rts

play:   dec tick
        bmi @note
        lda tick                ; let go of voice 1 just before its next note
        bne @rts
        lda #$40
        sta SID+4
@rts:   rts
@note:  lda #SPEED - 1
        sta tick
        lda six
        and #7
        tax
        ldy order,x             ; which of the five notes
        cpx #0
        bne @tenor
        ldx #7                  ; bass on the half bar
        lda #$10
        jsr key
        jmp @step
@tenor: cpx #1
        bne @arp
        ldx #14
        lda #$20
        jsr key
        jmp @step
@arp:   ldx #0
        lda #$40
        jsr key
@step:  inc six
        lda six
        cmp #16
        bne @rts
        lda #0
        sta six
        lda chord
        clc
        adc #5
        sta chord
        bcc @nc
        inc chord+1
@nc:    inc bar
        lda bar
        cmp #BARS
        bne @rts
        jmp tune

; Play note Y of the chord on the voice at register offset X, waveform A.
key:    sta work
        lda (chord),y
        tay
        lda work
        sta SID+4,x             ; gate off, then on again
        lda freq_lo,y
        sta SID,x
        lda freq_hi,y
        sta SID+1,x
        lda work
        ora #1
        sta SID+4,x
        ; show it: a dot per voice, low notes left, high notes right
        lda dotrow,x
        tax
        tya
        pha
        ldy #0
        jsr at
        ldy #39
        lda #' '
@clr:   sta (dst),y
        dey
        bpl @clr
        pla
        cmp #40
        bcc @fits
        lda #39
@fits:  tay
        lda #$A0
        sta (dst),y
        rts

; Pulse width and filter breathe slowly.
sweep:  inc lfo
        lda lfo
        bpl @up
        eor #$FF
@up:    sta work                ; 0-127-0
        asl a
        sta SID+2
        lda work
        lsr a
        lsr a
        lsr a
        lsr a
        clc
        adc #2
        sta SID+3
        lda work
        lsr a
        clc
        adc #$18
        sta SID+$16
        rts

; ---- picture --------------------------------------------------------------
; Letter "letter" of the logo: every pixel of its shape is one character.
draw:   ldx letter
        lda logo_x,x
        sta work
        lda logo_row,x
        sta line
        lda logo_c,x            ; 8 bytes per character
        asl a
        asl a
        asl a
        sta glyph
        lda #$C0
        sta glyph+1
        lda #0
        sta voice               ; line of the shape
@row:   ldy voice
        lda (glyph),y
        sta bits
        ldx line
        ldy work
        jsr at
        ldx #8
@px:    lda #' '
        asl bits
        bcc @put
        lda #$A0
@put:   jsr putc
        dex
        bne @px
        inc line
        inc voice
        lda voice
        cmp #8
        bne @row
        rts

; Colours run diagonally over the logo, every other frame half of it.
waves:  inc phase
        lda phase
        and #1
        beq @top
        lda #LOGO+8
        .byte $2C
@top:   lda #LOGO
        sta line
        lda #8
        sta voice
@row:   ldx line
        ldy #0
        jsr at
        lda phase
        lsr a
        clc
        adc line
        and #$1F
        tax
        ldy #39
@c:     lda rainbow,x
        sta (cdst),y
        inx
        dey
        bpl @c
        inc line
        dec voice
        bne @row
        rts

rewind: lda #<message
        sta text
        lda #>message
        sta text+1
        rts

; The text moves one character every fifth frame.
ticker: dec scroll
        bpl @rts
        lda #4
        sta scroll
        ldx #0
@l:     lda SCREEN+23*40+1,x
        sta SCREEN+23*40,x
        lda #7
        sta COLRAM+23*40,x
        inx
        cpx #39
        bne @l
        ldy #0
        lda (text),y
        cmp #$FF
        bne @put
        jsr rewind
        lda #' '
@put:   sta SCREEN+23*40+39
        lda #7
        sta COLRAM+23*40+39
        inc text
        bne @rts
        inc text+1
@rts:   rts

order:  .byte 0, 1, 2, 3, 4, 2, 3, 4
dotrow: .byte 19                ; by register offset 0, 7, 14
        .fill 6, 0
        .byte 21
        .fill 6, 0
        .byte 20
logo_c: .byte 18, 5, 16, 18, 3, 15, 13, 4, 18   ; REPR COMDR
logo_x: .byte 4, 12, 20, 28, 0, 8, 16, 24, 32
logo_row:
        .byte LOGO, LOGO, LOGO, LOGO
        .byte LOGO+8, LOGO+8, LOGO+8, LOGO+8, LOGO+8
; 32 colours, repeated for the longest run (31 + 40)
rainbow:
        .byte 6, 6, 14, 14, 3, 3, 13, 13, 1, 1, 13, 13, 3, 3, 14, 14
        .byte 6, 6, 4, 4, 10, 10, 7, 7, 1, 1, 7, 7, 10, 10, 4, 4
        .byte 6, 6, 14, 14, 3, 3, 13, 13, 1, 1, 13, 13, 3, 3, 14, 14
        .byte 6, 6, 4, 4, 10, 10, 7, 7, 1, 1, 7, 7, 10, 10, 4, 4
        .byte 6, 6, 14, 14, 3, 3, 13, 13
message:
        .scr "      HELLO FROM THE 1541-II!   ALL THREE VOICES AND THE FILTER ARE PLAYING"
        .scr " BACH, PRELUDE IN C MAJOR.   BASS: TRIANGLE.   TENOR: SAWTOOTH.   TOP: PULSE."
        .scr "   IF A LINE IS MISSING, LOOK AT THE SID.   IF IT SOUNDS THIN OR DULL, LOOK AT"
        .scr " C70 AND C71.   RUN/STOP = RESET          "
        .byte $FF
; Notes in semitones above C2.
notes:
        .byte 24, 28, 31, 36, 40   ; C4 E4 G4 C5 E5
        .byte 24, 26, 33, 38, 41   ; C4 D4 A4 D5 F5
        .byte 23, 26, 31, 38, 41   ; B3 D4 G4 D5 F5
        .byte 24, 28, 31, 36, 40   ; C4 E4 G4 C5 E5
        .byte 24, 28, 33, 40, 45   ; C4 E4 A4 E5 A5
        .byte 24, 26, 30, 33, 38   ; C4 D4 F#4 A4 D5
        .byte 23, 26, 31, 38, 43   ; B3 D4 G4 D5 G5
        .byte 23, 24, 28, 31, 36   ; B3 C4 E4 G4 C5
        .byte 21, 24, 28, 31, 36   ; A3 C4 E4 G4 C5
        .byte 14, 21, 26, 30, 36   ; D3 A3 D4 F#4 C5
        .byte 19, 23, 26, 31, 35   ; G3 B3 D4 G4 B4
        .byte 19, 22, 28, 31, 37   ; G3 Bb3 E4 G4 C#5
        .byte 17, 21, 26, 33, 38   ; F3 A3 D4 A4 D5
        .byte 17, 20, 26, 29, 35   ; F3 Ab3 D4 F4 B4
        .byte 16, 19, 24, 31, 36   ; E3 G3 C4 G4 C5
        .byte 16, 17, 21, 24, 29   ; E3 F3 A3 C4 F4
        .byte 14, 17, 21, 24, 29   ; D3 F3 A3 C4 F4
        .byte 7, 14, 19, 23, 29    ; G2 D3 G3 B3 F4
        .byte 12, 16, 19, 24, 28   ; C3 E3 G3 C4 E4
        .byte 12, 19, 22, 24, 28   ; C3 G3 Bb3 C4 E4
        .byte 5, 17, 21, 24, 28    ; F2 F3 A3 C4 E4
        .byte 6, 12, 21, 24, 27    ; F#2 C3 A3 C4 Eb4
        .byte 8, 17, 23, 24, 26    ; Ab2 F3 B3 C4 D4
        .byte 7, 17, 19, 23, 26    ; G2 F3 G3 B3 D4
        .byte 7, 16, 19, 24, 28    ; G2 E3 G3 C4 E4
        .byte 7, 14, 19, 24, 29    ; G2 D3 G3 C4 F4
        .byte 7, 14, 19, 23, 29    ; G2 D3 G3 B3 F4
        .byte 7, 15, 21, 24, 30    ; G2 Eb3 A3 C4 F#4
        .byte 7, 16, 19, 24, 31    ; G2 E3 G3 C4 G4
        .byte 7, 14, 19, 24, 29    ; G2 D3 G3 C4 F4
        .byte 7, 14, 19, 23, 29    ; G2 D3 G3 B3 F4
        .byte 0, 12, 19, 22, 28    ; C2 C3 G3 Bb3 E4
        .byte 0, 12, 17, 21, 29    ; C2 C3 F3 A3 F4
        .byte 0, 11, 19, 23, 29    ; C2 B2 G3 B3 F4
        .byte 0, 12, 16, 19, 24    ; C2 C3 E3 G3 C4
; SID frequencies for the PAL clock, C2-B5.
freq_lo:
        .byte $5A, $9C, $E2, $2D, $7B, $CF, $27, $85, $E8, $51, $C1, $37
        .byte $B4, $38, $C4, $59, $F7, $9D, $4E, $0A, $D0, $A2, $81, $6D
        .byte $67, $70, $89, $B2, $ED, $3B, $9C, $13, $A0, $45, $02, $DA
        .byte $CE, $E0, $11, $64, $DA, $76, $39, $26, $40, $89, $04, $B4
freq_hi:
        .byte $04, $04, $04, $05, $05, $05, $06, $06, $06, $07, $07, $08
        .byte $08, $09, $09, $0A, $0A, $0B, $0C, $0D, $0D, $0E, $0F, $10
        .byte $11, $12, $13, $14, $15, $17, $18, $1A, $1B, $1D, $1F, $20
        .byte $22, $24, $27, $29, $2B, $2E, $31, $34, $37, $3A, $3E, $41
