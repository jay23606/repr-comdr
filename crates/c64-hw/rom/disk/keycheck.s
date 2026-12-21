; KEY CHECK: the keyboard matrix as CIA 1 sees it. A pressed key is white,
; one that has worked stays green. A dead line shows as a whole row or
; column that never lights up.
        .include "lib.s"

col      = $10
row      = $11
rows     = $12
lptr     = $14

texts:  .byte 1, 14, 1
        .scr "KEY CHECK"
        .byte $FF, 3, 2, 12
        .scr "PB  0   1   2   3   4   5   6   7"
        .byte $FF, 21, 2, 15
        .scr "PRESS EVERY KEY: EACH TURNS GREEN"
        .byte $FF, 23, 2, 11
        .scr "RUN/STOP AND SPACE TOGETHER = RESET"
        .byte $FF, $FF

tool:   lda #0
        sta col
        lda #<labels
        sta lptr
        lda #>labels
        sta lptr+1
@col:   jsr rowpos
        lda #12
        sta color
        lda #$10                ; "P"
        jsr putc
        lda #$01                ; "A"
        jsr putc
        lda col
        ora #$30
        jsr putc
        lda #' '
        jsr putc
        ldx #32
@l:     ldy #0
        lda #11
        sta color
        lda (lptr),y
        jsr putc
        inc lptr
        bne @nc
        inc lptr+1
@nc:    dex
        bne @l
        inc col
        lda col
        cmp #8
        bne @col

scan:   jsr frame
        lda #0
        sta col
@col:   ldx col
        lda masks,x
        eor #$FF
        sta CIA1
        lda CIA1+1
        cmp CIA1+1
        bne @col
        sta rows
        jsr rowpos
        lda cdst
        clc
        adc #4
        sta cdst
        bcc @c1
        inc cdst+1
@c1:    ldx #8
        ldy #0
@key:   lsr rows
        lda #1                  ; white: down
        bcc @paint
        lda (cdst),y
        and #$0F
        cmp #11
        beq @paint              ; never pressed
        lda #5                  ; green: it has worked
@paint: sta (cdst),y
        iny
        sta (cdst),y
        iny
        sta (cdst),y
        iny
        iny
        dex
        bne @key
        inc col
        lda col
        cmp #8
        bne @col
        lda #$7F                ; RUN/STOP (row 7) and SPACE (row 4)
        sta CIA1
        lda CIA1+1
        and #$90
        bne scan
        jmp leave

; Output position of matrix column "col".
rowpos: lda col
        asl a
        clc
        adc #5
        tax
        ldy #2
        jmp at

masks:  .byte 1, 2, 4, 8, 16, 32, 64, 128
labels: .scr "DEL RET C-R F7  F1  F3  F5  C-D "
        .scr "3   W   A   4   Z   S   E   LSH "
        .scr "5   R   D   6   C   F   T   X   "
        .scr "7   Y   G   8   B   H   U   V   "
        .scr "9   I   J   0   M   K   O   N   "
        .scr "+   P   L   -   .   :   AT  ,   "
        .scr "LB  *   ;   HOM RSH =   UP  /   "
        .scr "1   LFT CTL 2   SPC C=  Q   STP "
