; repr-comdr disk tools: shared code (MIT license, written from scratch)
; ======================================================================
; Every tool is a BASIC program "10 SYS 2061" with machine code behind it.
; They talk to the chips directly, need no ROM routine and end with a reset
; through the vector at $FFFC. Include right after the constants of a tool;
; the tool continues at its label "tool" with the screen set up.

VIC      = $D000
SID      = $D400
CIA1     = $DC00
SCREEN   = $0400
COLRAM   = $D800

; zero page $02-$0F belongs to this file
sptr     = $02
dst      = $04
cdst     = $06
color    = $08

        * = $0801
        .word @next, 10
        .byte $9E, $32, $30, $36, $31, 0        ; SYS 2061
@next:  .word 0

        sei
        cld
        ldx #$FF
        txs
        lda #$37
        sta $01
        lda #$7F
        sta CIA1+$0D
        sta $DD0D
        lda CIA1+$0D
        lda $DD0D
        lda #$FF                ; keyboard columns out, rows in
        sta CIA1+2
        lda #$00
        sta CIA1+3
        sta VIC+$15
        sta VIC+$1A
        sta VIC+$20
        sta VIC+$21
        lda #$1B
        sta VIC+$11
        lda #$C8
        sta VIC+$16
        lda #$15                ; screen $0400, upper case set
        sta VIC+$18
        lda $DD00
        ora #$03
        sta $DD00
        ldx #0
@clr:   lda #' '
        sta SCREEN,x
        sta SCREEN+$100,x
        sta SCREEN+$200,x
        sta SCREEN+$2E8,x
        lda #15
        sta COLRAM,x
        sta COLRAM+$100,x
        sta COLRAM+$200,x
        sta COLRAM+$2E8,x
        inx
        bne @clr
        jsr quiet
        lda #<texts
        ldy #>texts
        jsr printall
        jmp tool

; SID off, all registers zero.
quiet:  ldx #$18
        lda #0
@l:     sta SID,x
        dex
        bpl @l
        rts

; Wait for the next frame.
frame:  lda VIC+$12
        cmp #$FA
        beq frame
@w:     lda VIC+$12
        cmp #$FA
        bne @w
        rts

; RUN/STOP held: back to BASIC through a reset.
stop:   lda #$7F
        sta CIA1
        lda CIA1+1
        bmi stop_no
leave:  jsr quiet
        lda #$37
        sta $01
        jmp ($FFFC)
stop_no: rts

; Print the text records at A/Y until a row of $FF.
printall:
        sta sptr
        sty sptr+1
@l:     jsr print
        bcc @l
        rts

; One text record at sptr (row, column, colour, screen codes, $FF).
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

; Output position at row X, column Y.
at:     lda #0
        sta dst+1
        txa                     ; row * 40 = (row * 4 + row) * 8
        asl a
        asl a
        stx dst
        clc
        adc dst
        asl a
        rol dst+1
        asl a
        rol dst+1
        asl a
        rol dst+1
        sta dst
        tya
        clc
        adc dst
        sta dst
        sta cdst
        lda dst+1
        adc #>SCREEN
        sta dst+1
        clc
        adc #>[COLRAM - SCREEN]
        sta cdst+1
        rts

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

; Print A as two hex digits.
hex:    pha
        lsr a
        lsr a
        lsr a
        lsr a
        jsr @digit
        pla
        and #$0F
@digit: cmp #10
        bcc @n
        sbc #9                  ; screen codes A = 1
        jmp putc
@n:     ora #$30
        jmp putc
