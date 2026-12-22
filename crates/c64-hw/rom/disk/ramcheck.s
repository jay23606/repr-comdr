; RAM CHECK: every cell from $1000 up, also under the ROMs and the I/O.
        .include "lib.s"

page     = $10
bad      = $11                  ; data bits that failed
seed     = $12
ptr      = $14
passes   = $16

texts:  .byte 1, 14, 1
        .scr "RAM CHECK"
        .byte $FF, 4, 2, 15
        .scr "TESTING $1000-$FFFF, PAGE $"
        .byte $FF, 7, 2, 15
        .scr "DATA BITS 0-3 (U10):"
        .byte $FF, 9, 2, 15
        .scr "DATA BITS 4-7 (U11):"
        .byte $FF, 12, 2, 15
        .scr "BAD BITS: $"
        .byte $FF, 14, 2, 15
        .scr "PASSES:   $"
        .byte $FF, 23, 2, 11
        .scr "RUN/STOP = RESET"
        .byte $FF, $FF
t_ok:   .byte 0, 0, 5
        .scr "OK "
        .byte $FF, $FF
t_bad:  .byte 0, 0, 10
        .scr "BAD"
        .byte $FF, $FF

tool:   lda #0
        sta bad
        sta passes
        sta seed
again:  lda #0                  ; first the whole range is written ...
        jsr sweep
        lda #1                  ; ... then compared: finds address faults too
        jsr sweep
        lda seed                ; next pass with the bits inverted
        eor #$FF
        sta seed
        bne again
        inc passes
        jsr show
        jmp again

sweep:  sta @mode+1
        lda #$10
        sta page
@page:  ldx #4                  ; page number on screen
        ldy #29
        jsr at
        lda #1
        sta color
        lda page
        jsr hex
        jsr stop
        lda #0
        sta ptr
        tay
        lda page
        sta ptr+1
        lda #$34                ; RAM everywhere
        sta $01
@mode:  lda #0
        bne @check
@write: tya
        eor page
        eor seed
        sta (ptr),y
        iny
        bne @write
        beq @next
@check: tya
        eor page
        eor seed
        eor (ptr),y
        ora bad
        sta bad
        iny
        bne @check
@next:  lda #$37
        sta $01
        inc page
        bne @page
        rts

show:   ldx #7
        lda bad
        and #$0F
        jsr verdict
        ldx #9
        lda bad
        and #$F0
        jsr verdict
        lda #1
        sta color
        ldx #12
        ldy #13
        jsr at
        lda bad
        jsr hex
        ldx #14
        ldy #13
        jsr at
        lda passes
        jmp hex

; Row X: OK or BAD by A.
verdict: bne @bad
        lda #23
        sta t_ok+1
        stx t_ok
        lda #<t_ok
        ldy #>t_ok
        jmp printall
@bad:   lda #23
        sta t_bad+1
        stx t_bad
        lda #<t_bad
        ldy #>t_bad
        jmp printall
