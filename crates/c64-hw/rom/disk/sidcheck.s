; SID CHECK: every voice with every waveform, a filter sweep, and whether
; the chip answers when it is read.
        .include "lib.s"

step     = $10
vo       = $11
note     = $12
count    = $13
wave     = $14

texts:  .byte 1, 14, 1
        .scr "SID CHECK"
        .byte $FF, 3, 2, 15
        .scr "VOICE 1  TRIANGLE SAWTOOTH PULSE NOISE"
        .byte $FF, 5, 2, 15
        .scr "VOICE 2  TRIANGLE SAWTOOTH PULSE NOISE"
        .byte $FF, 7, 2, 15
        .scr "VOICE 3  TRIANGLE SAWTOOTH PULSE NOISE"
        .byte $FF, 10, 2, 15
        .scr "FILTER   LOW PASS SWEEP (C70, C71)"
        .byte $FF, 13, 2, 15
        .scr "READ BACK OSC3 $"
        .byte $FF, 14, 2, 15
        .scr "          ENV3 $"
        .byte $FF, 23, 2, 11
        .scr "RUN/STOP = RESET"
        .byte $FF, $FF
t_ok:   .byte 13, 24, 5
        .scr "ANSWERS  "
        .byte $FF, $FF
t_bad:  .byte 13, 24, 10
        .scr "NO ANSWER"
        .byte $FF, $FF

tool:   lda #$0F
        sta SID+$18
        lda #0
        sta step
@step:  lda #1
        jsr mark
        lda step
        lsr a
        lsr a
        tax
        lda voices,x
        sta vo
        tax
        lda #$08
        sta SID+3,x
        lda #$F0
        sta SID+6,x
        lda step
        and #3
        tay
        lda waves,y
        sta wave
        lda #0
        sta note
@note:  ldy note
        ldx vo
        lda chord_lo,y
        sta SID,x
        lda chord_hi,y
        sta SID+1,x
        lda wave
        ora #1
        sta SID+4,x
        lda #7
        jsr wait
        inc note
        lda note
        cmp #4
        bne @note
        lda step                ; voice 3 still sounds: read it
        cmp #9
        bne @quiet
        jsr readback
@quiet: ldx vo
        lda wave
        sta SID+4,x
        lda #5                  ; green: played
        jsr mark
        inc step
        lda step
        cmp #12
        bne @step

        lda #1
        jsr filtercol
        lda #$B4
        sta SID
        lda #$08
        sta SID+1
        lda #$F1
        sta SID+$17
        lda #$1F
        sta SID+$18
        lda #$21
        sta SID+4
        lda #0
        sta note
@sweep: lda note                ; up, then down
        cmp #$40
        bcc @up
        eor #$7F
@up:    sta SID+$16
        lda #1
        jsr wait
        inc note
        lda note
        bpl @sweep
        jsr quiet
        lda #5
        jsr filtercol
        lda #25
        jsr wait
        jmp tool

; Wait A frames, watching RUN/STOP.
wait:   sta count
@l:     jsr frame
        jsr stop
        dec count
        bne @l
        rts

; Is OSC3 moving and ENV3 up? A dead or missing chip reads as a constant.
readback:
        lda #1
        sta color
        ldx #13
        ldy #18
        jsr at
        lda SID+$1B
        jsr hex
        ldx #14
        ldy #18
        jsr at
        lda SID+$1C
        jsr hex
        lda SID+$1C
        cmp #$C0
        bcc @bad
        ldx #0
        ldy SID+$1B
        sty note
@l:     lda SID+$1B
        cmp note
        bne @ok
        dex
        bne @l
@bad:   lda #<t_bad
        ldy #>t_bad
        jmp printall
@ok:    lda #<t_ok
        ldy #>t_ok
        jmp printall

; Colour the word of the current step with A.
mark:   sta color
        lda step
        lsr a
        lsr a
        asl a
        clc
        adc #3
        tax
        ldy #0
        jsr at
        lda step
        and #3
        tax
        ldy from,x
        lda len,x
        tax
        lda color
@l:     sta (cdst),y
        iny
        dex
        bne @l
        rts

filtercol:
        sta color
        ldx #10
        ldy #0
        jsr at
        ldy #35
        lda color
@l:     sta (cdst),y
        dey
        cpy #10
        bne @l
        rts

voices: .byte 0, 7, 14
waves:  .byte $10, $20, $40, $80
from:   .byte 11, 20, 29, 35
len:    .byte 8, 8, 5, 5
chord_lo: .byte $67, $ED, $13, $CE      ; C E G C
chord_hi: .byte $11, $15, $1A, $22
