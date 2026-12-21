; repr-comdr open KERNAL
; ======================
;
; Our own free stand-in for the KERNAL half of the BASIC+KERNAL ROM (U4 on
; 250469), MIT license, written from scratch: no Commodore code or text. It
; does what a technician sees a healthy C64 do at power-up, using the same
; hardware in the same order, so board faults show the way they do on the
; real machine:
;
;  1. Reset, stack, I/O init (CIAs, 6510 port, SID): a broken stack page
;     crashes here, before the VIC-II is ever set up -> black screen.
;  2. RAM: clear pages 0, 2, 3; probe RAM from $0800 up to $9FFF and stop at
;     the first byte that does not hold $55/$AA -> fewer "BYTES FREE".
;  3. VIC-II init (screen $0400, characters from the character ROM),
;     clear screen, banner, BYTES FREE, READY. and a blinking cursor.
;  4. Keyboard: the matrix is scanned every frame by polling CIA 1 (port A
;     selects a column, port B reads it); new keys are echoed at the cursor,
;     RETURN starts a new line, DEL deletes. A dead CIA 1 port line kills a
;     column of keys, like on the real machine.
;
; Not there yet: BASIC, interrupts, shift, cartridge autostart.

VIC      = $D000
BORDER   = $D020
RASTER   = $D012
SCROLY   = $D011
SIDVOL   = $D418
CIA1     = $DC00
CIA2     = $DD00
SCREEN   = $0400
COLRAM   = $D800

LBLUE    = 14
BLUE     = 6

; zero page
ptr      = $02          ; 2 bytes
memtop   = $04          ; 2 bytes, first byte that is not RAM
num      = $06          ; 2 bytes
tmp      = $08
color    = $09
started  = $0A
sptr     = $10          ; 2 bytes
dst      = $12          ; 2 bytes
cdst     = $14          ; 2 bytes
cur      = $16          ; 2 bytes, cursor address in screen RAM
lastkey  = $18          ; matrix index of the key held at the last scan, $FF none
blink    = $19          ; frames to the next cursor blink

CURSOR   = SCREEN + 6*40

        * = $E000

reset:  sei
        cld
        ldx #$FF
        txs
        jsr ioinit
        jsr ramtas
        jsr cint
        jsr banner

        lda #<CURSOR
        sta cur
        lda #>CURSOR
        sta cur+1
        lda #$FF
        sta lastkey
        lda #25
        sta blink

idle:   jsr waitframe
        jsr scankey
        cmp lastkey
        beq @same
        sta lastkey
        cmp #$FF
        beq @same
        tax
        lda keymap,x
        jsr typed
@same:  dec blink               ; blink the cursor twice a second
        bne idle
        lda #25
        sta blink
        ldy #0
        lda (cur),y
        eor #$80
        sta (cur),y
        jmp idle

; Scan the keyboard matrix. Out: A = column*8 + row of the first key down,
; $FF when none.
scankey:
        ldx #0                  ; column (port A bit)
@col:   lda colsel,x
        sta CIA1
        lda CIA1+1
        cmp #$FF
        bne @hit
        inx
        cpx #8
        bne @col
        lda #$FF
        rts
@hit:   ldy #0                  ; first row bit that is low
@row:   lsr a
        bcc @found
        iny
        bne @row
@found: sty tmp
        txa
        asl a
        asl a
        asl a
        ora tmp
        rts

colsel: .byte $FE, $FD, $FB, $F7, $EF, $DF, $BF, $7F

; Echo a screen code (A) at the cursor; $FD = RETURN, $FE = DEL, $FF = a key
; we do not handle.
typed:  cmp #$FF
        beq @out
        pha
        ldy #0                  ; cursor off at the old place
        lda (cur),y
        and #$7F
        sta (cur),y
        pla
        cmp #$FD
        beq @ret
        cmp #$FE
        beq @del
        sta (cur),y
        inc cur
        bne @wrap
        inc cur+1
        jmp @wrap
@ret:   lda cur                 ; start of the next line: add 40 until past
        sec
        sbc #<SCREEN
        sta tmp
        lda cur+1
        sbc #>SCREEN
@mod:   tax                     ; (A:tmp) = offset; reduce to the column
        lda tmp
        sec
        sbc #40
        sta tmp
        txa
        sbc #0
        bcs @mod
        lda tmp                 ; tmp = column - 40 (negative)
        eor #$FF
        clc
        adc #1                  ; 40 - column
        clc
        adc cur
        sta cur
        bcc @wrap
        inc cur+1
        jmp @wrap
@del:   lda cur
        cmp #<CURSOR
        bne @back
        lda cur+1
        cmp #>CURSOR
        beq @out
@back:  lda cur
        bne @nb
        dec cur+1
@nb:    dec cur
        lda #' '
        sta (cur),y
@wrap:  lda cur+1               ; past the last line: back to the first input line
        cmp #>[SCREEN + 1000]
        bcc @out
        lda cur
        cmp #<[SCREEN + 1000]
        bcc @out
        lda #<CURSOR
        sta cur
        lda #>CURSOR
        sta cur+1
@out:   rts

; Matrix index (column*8 + row) -> screen code. Column = port A bit,
; row = port B bit (C64 keyboard matrix).
keymap:
        .byte $FE, $FD, $FF, $FF, $FF, $FF, $FF, $FF    ; DEL RETURN CRSR F7 F1 F3 F5 CRSR
        .byte '3', $17, $01, '4', $1A, $13, $05, $FF    ; 3 W A 4 Z S E LSHIFT
        .byte '5', $12, $04, '6', $03, $06, $14, $18    ; 5 R D 6 C F T X
        .byte '7', $19, $07, '8', $02, $08, $15, $16    ; 7 Y G 8 B H U V
        .byte '9', $09, $0A, '0', $0D, $0B, $0F, $0E    ; 9 I J 0 M K O N
        .byte '+', $10, $0C, '-', '.', ':', $00, ','    ; + P L - . : @ ,
        .byte $1C, '*', ';', $FF, $FF, '=', $1E, '/'    ; pound * ; HOME RSHIFT = up /
        .byte '1', $1F, $FF, '2', ' ', $FF, $11, $FF    ; 1 left CTRL 2 SPACE C= Q STOP

; ---------------------------------------------------------------------------
ioinit: lda #$7F                ; CIA interrupts off, timers stopped
        sta CIA1+$0D
        sta CIA2+$0D
        lda #$00
        sta CIA1+$0E
        sta CIA1+$0F
        sta CIA2+$0E
        sta CIA2+$0F
        sta CIA1+$03            ; keyboard rows: inputs
        lda #$FF                ; keyboard columns: outputs
        sta CIA1+$02
        lda #$03                ; VIC bank 0
        sta CIA2+$02
        sta CIA2+$00
        lda #$37                ; 6510 port: data first (BASIC, KERNAL, I/O
        sta $01                 ; visible), then the direction register; the
        lda #$2F                ; other order would bank the ROM out from
        sta $00                 ; under the running code

        lda #$00
        sta SIDVOL
        rts

; ---------------------------------------------------------------------------
ramtas: lda #$00
        tay
@clr:   sta $0002,y
        sta $0200,y
        sta $0300,y
        iny
        bne @clr
        lda #$08
        sta ptr+1
        lda #$00
        sta ptr
@test:  lda #$55
        sta (ptr),y
        cmp (ptr),y
        bne @end
        lda #$AA
        sta (ptr),y
        cmp (ptr),y
        bne @end
        lda #$00
        sta (ptr),y
        iny
        bne @test
        inc ptr+1
        lda ptr+1
        cmp #$A0
        bne @test
@end:   sty memtop
        lda ptr+1
        sta memtop+1
        rts

; ---------------------------------------------------------------------------
cint:   ldx #vic_init_end - vic_init - 1
@vic:   lda vic_init,x
        sta VIC,x
        dex
        bpl @vic
        lda #<SCREEN
        sta dst
        lda #>SCREEN
        sta dst+1
        lda #<COLRAM
        sta cdst
        lda #>COLRAM
        sta cdst+1
        ldx #4
@page:  ldy #0
@fill:  lda #' '
        sta (dst),y
        lda #LBLUE
        sta (cdst),y
        iny
        bne @fill
        inc dst+1
        inc cdst+1
        dex
        bne @page
        lda #LBLUE
        sta color
        rts

; ---------------------------------------------------------------------------
banner: lda #<texts
        sta sptr
        lda #>texts
        sta sptr+1
@text:  jsr print
        bcc @text
        ; bytes free = memtop - $0801 (0 when even $0800 is bad)
        sec
        lda memtop
        sbc #$01
        sta num
        lda memtop+1
        sbc #$08
        sta num+1
        bcs @pos
        lda #0
        sta num
        sta num+1
@pos:   ldx #3
        ldy #1
        jsr at
        jsr print16
        lda #<bytes_free
        sta sptr
        lda #>bytes_free
        sta sptr+1
        jsr puts
        lda #' ' + $80          ; cursor: reverse space
        sta CURSOR
        rts

; Wait for the start of the next frame (raster line 0).
waitframe:
@a:     lda RASTER
        bne @a
        bit SCROLY              ; bit 7 = raster bit 8: line 256 is not 0
        bmi @a
@b:     lda RASTER
        beq @b
        rts

; Unsigned 16-bit `num` in decimal, no leading zeros.
print16:
        lda #0
        sta started
        ldx #0
@digit: ldy #'0'
@sub:   lda num
        sec
        sbc pow_lo,x
        sta tmp
        lda num+1
        sbc pow_hi,x
        bcc @done
        sta num+1
        lda tmp
        sta num
        iny
        bne @sub
@done:  cpy #'0'
        bne @nz
        lda started
        bne @emit
        cpx #4
        beq @emit
        bne @next
@nz:    lda #1
        sta started
@emit:  tya
        jsr putc
@next:  inx
        cpx #5
        bne @digit
        rts

pow_lo: .byte <10000, <1000, <100, <10, <1
pow_hi: .byte >10000, >1000, >100, >10, >1

; Record at (sptr): row, column, colour, screen codes..., $FF. A row of $FF
; ends the table (carry set).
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
        bcc @go
        inc sptr+1
@go:    jsr puts
        clc
        rts
@end:   sec
        rts

; Screen codes at (sptr) up to $FF; sptr ends past the terminator.
puts:   ldy #0
        lda (sptr),y
        inc sptr
        bne @nc
        inc sptr+1
@nc:    cmp #$FF
        beq @done
        jsr putc
        jmp puts
@done:  rts

; Output position: row X, column Y.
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

; --- data -------------------------------------------------------------------
rows_lo:
        .byte <[SCREEN+0*40], <[SCREEN+1*40], <[SCREEN+2*40], <[SCREEN+3*40]
        .byte <[SCREEN+4*40], <[SCREEN+5*40], <[SCREEN+6*40], <[SCREEN+7*40]
rows_hi:
        .byte >[SCREEN+0*40], >[SCREEN+1*40], >[SCREEN+2*40], >[SCREEN+3*40]
        .byte >[SCREEN+4*40], >[SCREEN+5*40], >[SCREEN+6*40], >[SCREEN+7*40]

texts:  .byte 1, 2, LBLUE
        .scr "*** REPR-COMDR OPEN KERNAL V0.1 ***"
        .byte $FF
        .byte 5, 0, LBLUE
        .scr "READY."
        .byte $FF
        .byte $FF

bytes_free:
        .scr " BYTES FREE"
        .byte $FF

vic_init:
        .byte 0, 0, 0, 0, 0, 0, 0, 0    ; sprite positions
        .byte 0, 0, 0, 0, 0, 0, 0, 0
        .byte 0                         ; $D010
        .byte $1B                       ; $D011 text mode, display on
        .byte 0                         ; $D012
        .byte 0, 0                      ; $D013/$D014
        .byte 0                         ; $D015 sprites off
        .byte $08                       ; $D016 40 columns
        .byte 0                         ; $D017
        .byte $14                       ; $D018 screen $0400, character ROM at $1000
        .byte $FF                       ; $D019
        .byte 0                         ; $D01A
        .byte 0, 0, 0, 0, 0             ; $D01B-$D01F
        .byte LBLUE                     ; $D020 border
        .byte BLUE                      ; $D021 background
        .byte 0, 0, 0, 0, 0             ; $D022-$D026
        .byte 0, 0, 0, 0, 0, 0, 0, 0    ; $D027-$D02E
vic_init_end:

        .org $FFFA
        .word nmi, reset, irq
