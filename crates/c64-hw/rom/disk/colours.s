; COLOURS: the 16 colours of the VIC-II and the character ROM's 256 shapes.
        .include "lib.s"

line     = $10
code     = $11

texts:  .byte 0, 11, 1
        .scr "COLOURS AND SHAPES"
        .byte $FF, 11, 4, 15
        .scr "0 1 2 3 4 5 6 7 8 9 A B C D E F"
        .byte $FF, 24, 2, 11
        .scr "RUN/STOP = RESET"
        .byte $FF, $FF

tool:   lda #2
        sta line
@row:   ldx line
        ldy #4
        jsr at
        ldx #0
@bar:   txa
        lsr a
        sta color
        lda #$A0                ; reversed space: a solid block
        jsr putc
        inx
        cpx #32
        bne @bar
        inc line
        lda line
        cmp #11
        bne @row

        lda #1
        sta color
        lda #0
        sta code
        lda #14
        sta line
@row2:  ldx line
        ldy #4
        jsr at
@ch:    lda code
        jsr putc
        inc code
        lda code
        and #$1F
        bne @ch
        inc line
        lda code
        bne @row2
@idle:  jsr frame
        jsr stop
        jmp @idle
