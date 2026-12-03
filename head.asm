; head - copy the first lines of files
;
;   head [-n NUMBER] [--] [FILE]...
;
; 8086 assembly for MS-DOS 2.0 and later, built as a .COM with JWasm.
; See README.md for what it does; tests/run.sh is the specification.
;
; A line ends at a CR LF, a LF or a CR.  The input is read a buffer at
; a time through a DOS handle and never held as lines, so neither the
; length of a line nor the size of a file is limited.  When standard
; output is the console, each line ending is written as CR LF; to a
; file, a pipe or another device the input's own bytes are written
; unchanged.
;
; Build: jwasm -bin -DVERSION=0.01 -Fohead.com head.asm

        .8086
        .model  tiny
        .code
        org     100h

BUFSIZE equ     4096                    ; each read buffer, bytes
STACK   equ     256                     ; least stack above the buffers

CR      equ     13
LF      equ     10
CTRLZ   equ     1Ah

start:
        cld

        ; DOS puts the stack at the top of the memory it gave us: it
        ; must clear the two buffers that follow the program
        cmp     sp, offset buf + 2 * BUFSIZE + STACK
        jae     mem_ok
        mov     dx, offset msg_nomem
        call    eputs
        jmp     exit1
mem_ok:

        ; is standard output the console?  (a character device, bit 7,
        ; that is the console output, bit 1: not NUL, PRN or AUX, nor
        ; a device that is only the console input)
        mov     ax, 4400h               ; IOCTL: get device information
        mov     bx, 1
        int     21h
        jc      not_con
        and     dl, 82h
        cmp     dl, 82h
        jne     not_con
        inc     byte ptr [console]
not_con:

        ; the command tail: PSP:80h is its length, PSP:81h the text
        mov     si, 81h
        mov     bl, ds:[80h]
        cmp     bl, 7Eh
        jbe     tail_ok
        mov     bl, 7Eh
tail_ok:
        xor     bh, bh
        add     bx, si
        mov     [tailend], bx

; ---------------------------------------------------------------------
; options

optloop:
        mov     [operands], si
        call    nexttok
        jc      opt_done
        mov     di, dx
        cmp     byte ptr [di], '-'
        jne     opt_done                ; an operand
        cmp     byte ptr [di + 1], 0
        je      opt_done                ; "-", standard input: an operand

        mov     di, offset options
opt_word:
        mov     bx, [di]
        or      bx, bx
        jz      opt_n
        call    streq
        je      opt_found
        add     di, 4
        jmp     opt_word
opt_found:
        jmp     word ptr [di + 2]

        ; -n NUMBER, -nNUMBER, and the historical -NUMBER
opt_n:
        mov     di, dx
        inc     di
        mov     al, [di]
        cmp     al, 'n'
        jne     opt_digits
        inc     di
        cmp     byte ptr [di], 0
        jne     opt_number
        call    nexttok
        jc      no_arg
        mov     di, dx
        jmp     opt_number
opt_digits:
        cmp     al, '0'
        jb      bad_opt
        cmp     al, '9'
        ja      bad_opt
opt_number:
        call    parsenum
        jc      bad_num
        jmp     optloop

opt_end:                                ; "--": the rest are operands
        mov     [operands], si
opt_done:

; ---------------------------------------------------------------------
; operands

        mov     si, [operands]
        xor     cx, cx
count_l:
        call    nexttok
        jc      counted
        inc     cx
        jmp     count_l
counted:
        mov     [nfiles], cx
        jcxz    no_files

        mov     si, [operands]
file_l: call    nexttok
        jc      done
        push    si
        call    dofile
        pop     si
        jmp     file_l

no_files:
        mov     dx, offset s_dash
        call    dofile

done:   mov     al, [status]
exit:   mov     ah, 4Ch
        int     21h

; ---------------------------------------------------------------------
; --help, --version and bad command lines

do_help:
        mov     dx, offset msg_help
        jmp     say
do_version:
        mov     dx, offset msg_version
say:    call    strlen
        call    wr
        xor     al, al
        jmp     exit

no_arg: mov     dx, offset msg_noarg
        call    eputs
        jmp     try

bad_num:
        mov     bx, offset msg_badnum
        jmp     bad
bad_opt:
        mov     bx, offset msg_badopt
        ; "head: " BX DX "'", and the --help hint
bad:    push    dx
        mov     dx, offset s_prog
        call    eputs
        mov     dx, bx
        call    eputs
        pop     dx
        call    eputs
try:    mov     dx, offset msg_try
        call    eputs
exit1:  mov     al, 1
        jmp     exit

; ---------------------------------------------------------------------
; nexttok: the next word of the command tail
;   in:  SI = where to look
;   out: CF set if there is none; otherwise DX = the word, ended with a
;        NUL in place, and SI = where to look for the one after
;   Words are separated by blanks (space, tab).  A NUL counts as a
;   blank, so the tail can be walked again after words have been ended.
;   Changes AL.

nexttok:
        cmp     si, [tailend]
        jae     nt_none
        lodsb
        call    isblank
        je      nexttok
        lea     dx, [si - 1]
nt_scan:
        cmp     si, [tailend]
        jae     nt_end
        lodsb
        call    isblank
        jne     nt_scan
        dec     si
nt_end: mov     byte ptr [si], 0        ; at most PSP:0FFh
        clc
        ret
nt_none:
        stc
        ret

isblank:
        cmp     al, ' '
        je      ib_x
        cmp     al, 9
        je      ib_x
        or      al, al
ib_x:   ret

; streq: ZF set if the NUL-ended strings at DX and BX are equal.
;   Changes AL.

streq:  push    si
        push    di
        mov     si, dx
        mov     di, bx
se_l:   lodsb
        scasb
        jne     se_x
        or      al, al
        jnz     se_l
se_x:   pop     di
        pop     si
        ret

; parsenum: the line count, a decimal number
;   in:  DI = the text, NUL-ended
;   out: DX = the text; CF set if it is not a number, otherwise [count]
;        is its value, or 0FFFFFFFFh if it is larger than that
;   Changes AX, BX, CX, DI, BP.

parsenum:
        push    si
        push    di
        mov     si, di
        xor     bx, bx                  ; CX:BX = the value
        xor     cx, cx
        mov     bp, 10
        cmp     byte ptr [si], 0
        je      pn_bad
pn_l:   lodsb
        or      al, al
        jz      pn_ok
        sub     al, '0'
        cmp     al, 9
        ja      pn_bad
        xor     ah, ah
        mov     di, ax
        mov     ax, cx
        mul     bp
        or      dx, dx
        jnz     pn_sat
        mov     cx, ax
        mov     ax, bx
        mul     bp
        mov     bx, ax
        add     cx, dx
        jc      pn_sat
        add     bx, di
        adc     cx, 0
        jnc     pn_l
pn_sat: mov     bx, 0FFFFh
        mov     cx, bx
        jmp     pn_l
pn_ok:  mov     word ptr [count], bx
        mov     word ptr [count + 2], cx
        clc
        jmp     pn_x
pn_bad: stc
pn_x:   pop     dx
        pop     si
        ret

; ---------------------------------------------------------------------
; dofile: copy the first [count] lines of one input
;   in:  DX = its name, NUL-ended; "-" is standard input
;   Changes every register but SP.
;
; While a buffer is scanned, SI is the next byte, CX the bytes left and
; DI the first byte not yet written.  [pendcr] is set while the last
; byte seen was a CR, whose line is already counted: a LF right after
; it, even in the next buffer, belongs to the same line ending.  So
; after the last line the input is read on only when that line ended
; in a CR at the very end of a buffer.
;
; Standard input can be named more than once, and each time goes on
; from the line after the last one copied.  So it has a buffer of its
; own (sbuf), and what is left unscanned in it when the lines are out
; is kept ([sipos], [sileft]) for the next time: also the byte read to
; see whether a LF followed a CR, when it was not one.  A file's buffer
; (buf) starts empty.  Whether a Ctrl-Z ended what is left is kept with
; it ([sateof]): [ateof] is the input's at hand, a file's or a named
; device's as well, and starts clear for each of those.
;
; DOS reads a disk file to its last byte, whatever the bytes.  A
; character device has no size: its input ends at a Ctrl-Z, which DOS
; hands over as data unless it begins a line typed at the console.

dofile:
        mov     [fname], dx
        xor     bx, bx                  ; standard input is handle 0
        mov     di, dx
        cmp     word ptr [di], '-'      ; "-" and its NUL
        jne     df_open
        mov     word ptr [fname], offset s_stdin
        mov     al, [sateof]            ; its Ctrl-Z may be pending
        mov     [ateof], al
        jmp     df_opened
df_open:
        mov     ax, 3D00h               ; open, read only
        int     21h
        jc      df_openerr
        mov     bx, ax
        mov     byte ptr [ateof], 0
df_opened:
        mov     [handle], bx

        ; a character device (the console, AUX) marks the end of its
        ; input with a Ctrl-Z; in a disk file it is a byte like any other
        mov     byte ptr [indev], 0
        mov     ax, 4400h               ; IOCTL: get device information
        int     21h
        jc      df_isfile
        test    dl, 80h
        jz      df_isfile
        inc     byte ptr [indev]
df_isfile:

        ; with more than one operand, "==> NAME <==" before each, and
        ; an empty line before all but the first
        cmp     word ptr [nfiles], 2
        jb      df_start
        cmp     byte ptr [headers], 0
        je      df_header
        mov     dx, offset s_crlf
        mov     cx, 2
        call    wr
df_header:
        mov     byte ptr [headers], 1
        mov     dx, offset s_open
        mov     cx, 4
        call    wr
        mov     dx, [fname]
        call    strlen
        call    wr
        mov     dx, offset s_close
        mov     cx, 6
        call    wr

df_start:
        mov     ax, word ptr [count]
        mov     word ptr [remain], ax
        mov     ax, word ptr [count + 2]
        mov     word ptr [remain + 2], ax
        mov     byte ptr [pendcr], 0

        ; a file's buffer is empty; standard input's has what was left
        mov     word ptr [bufp], offset buf
        mov     si, offset buf
        xor     cx, cx
        cmp     word ptr [handle], 0
        jne     df_first
        mov     word ptr [bufp], offset sbuf
        mov     si, [sipos]
        mov     cx, [sileft]
df_first:
        mov     di, si
        or      ax, word ptr [remain]   ; AX is its high word
        jz      df_close                ; no lines wanted: nothing is read
        jmp     df_scan

df_read:
        mov     ax, word ptr [remain]
        or      ax, word ptr [remain + 2]
        jnz     df_fill
        cmp     byte ptr [pendcr], 0
        je      df_close                ; every line is out
df_fill:
        cmp     byte ptr [ateof], 0
        jne     df_close                ; a device's Ctrl-Z was read
        mov     bx, [handle]
        mov     dx, [bufp]
        mov     cx, BUFSIZE
        mov     ah, 3Fh
        int     21h
        jc      df_readerr
        mov     cx, ax
        or      ax, ax
        jz      df_close                ; end of the input
        cmp     byte ptr [indev], 0
        je      df_have
        mov     di, [bufp]              ; from a device: up to a Ctrl-Z
        mov     al, CTRLZ
        repne   scasb
        jne     df_whole
        inc     byte ptr [ateof]
        dec     di
df_whole:
        mov     cx, di
        sub     cx, [bufp]
df_have:
        mov     si, [bufp]
        mov     di, si

df_scan:
        jcxz    df_bufend
        lodsb
        dec     cx
        cmp     byte ptr [pendcr], 0
        je      df_byte
        mov     byte ptr [pendcr], 0
        cmp     al, LF
        jne     df_notlf
        ; the LF of a CR LF
        cmp     byte ptr [console], 0
        je      df_check
        mov     di, si                  ; console: CR LF went out at the CR
        jmp     df_check
df_notlf:
        mov     dx, word ptr [remain]
        or      dx, word ptr [remain + 2]
        jnz     df_byte
        dec     si                      ; past the last line: not ours
        inc     cx
        jmp     df_last
df_byte:
        cmp     al, LF
        je      df_eol
        cmp     al, CR
        jne     df_scan
        inc     byte ptr [pendcr]
df_eol:
        cmp     byte ptr [console], 0
        je      df_count
        ; console: the line's text, then CR LF for whatever ended it
        push    cx
        mov     dx, di
        lea     cx, [si - 1]
        sub     cx, dx
        call    wr
        mov     dx, offset s_crlf
        mov     cx, 2
        call    wr
        pop     cx
        mov     di, si
df_count:
        sub     word ptr [remain], 1
        sbb     word ptr [remain + 2], 0
df_check:
        mov     ax, word ptr [remain]
        or      ax, word ptr [remain + 2]
        jnz     df_scan
        cmp     byte ptr [pendcr], 0
        jne     df_scan                 ; a LF may follow the CR
df_last:
        call    df_flush
        jmp     df_close
df_bufend:
        call    df_flush
        jmp     df_read

df_readerr:
        mov     bx, offset msg_read
        call    fileerr
        xor     cx, cx
        ; here CX is the bytes left unscanned, at SI
df_close:
        mov     bx, [handle]
        or      bx, bx
        jz      df_keep
        mov     ah, 3Eh
        int     21h
        ret
df_keep:                                ; standard input stays open
        mov     [sipos], si
        mov     [sileft], cx
        mov     al, [ateof]
        or      cx, cx
        jnz     df_kept
        xor     al, al                  ; a device can be read on after
df_kept:                                ;  its Ctrl-Z, once that is reached
        mov     [sateof], al
        ret

df_openerr:
        mov     bx, offset msg_nofile
        cmp     ax, 2                   ; file not found
        je      df_err
        cmp     ax, 3                   ; path not found
        je      df_err
        mov     bx, offset msg_denied
        cmp     ax, 5                   ; access denied (or a directory)
        je      df_err
        mov     bx, offset msg_open
df_err: jmp     fileerr

        ; write the scanned bytes that are not yet written; keeps CX
df_flush:
        push    cx
        mov     dx, di
        mov     cx, si
        sub     cx, dx
        mov     di, si
        call    wr
        pop     cx
        ret

; fileerr: write "head: NAME: TEXT" to standard error and make the exit
; status 1.
;   in:  BX = TEXT, NUL-ended; [fname] = NAME
;   Changes AX, BX, CX, DX.

fileerr:
        mov     dx, offset s_prog
        call    eputs
        mov     dx, [fname]
        call    eputs
        mov     dx, offset s_colon
        call    eputs
        mov     dx, bx
        call    eputs
        mov     dx, offset s_crlf
        call    eputs
        mov     byte ptr [status], 1
        ret

; ---------------------------------------------------------------------
; wr: write CX bytes at DX to standard output; does not return if they
; cannot be written.
;   Changes AX, BX, CX, DX.
;
; A short write to a disk file is a full disk.  The DOS console driver
; ends a write at a Ctrl-Z, which a file may hold anywhere: the Ctrl-Z
; is skipped and the rest written.

wr:     jcxz    wr_x
wr_l:   mov     bx, 1
        mov     ah, 40h
        int     21h
        jc      wr_err
        cmp     ax, cx
        je      wr_x
        cmp     byte ptr [console], 0
        je      wr_err
        mov     bx, dx
        add     bx, ax
        cmp     byte ptr [bx], CTRLZ
        jne     wr_err
        inc     ax
        add     dx, ax
        sub     cx, ax
        ja      wr_l
wr_x:   ret
wr_err: mov     dx, offset msg_write
        call    eputs
        jmp     exit1

; eputs: write the NUL-ended string at DX to standard error.
;   Changes AX, CX.

eputs:  push    bx
        call    strlen
        mov     bx, 2
        mov     ah, 40h
        int     21h
        pop     bx
        ret

; strlen: CX = the length of the NUL-ended string at DX.
;   Changes AL.

strlen: push    di
        mov     di, dx
        xor     al, al
        mov     cx, 0FFFFh
        repne   scasb
        not     cx
        dec     cx
        pop     di
        ret

; ---------------------------------------------------------------------
; data

        ; the options spelled out, each with where to go for it
options dw      opt_dd, opt_end
        dw      opt_help, do_help
        dw      opt_h, do_help
        dw      opt_q, do_help
        dw      opt_version, do_version
        dw      0

opt_dd          db      '--', 0
opt_help        db      '--help', 0
opt_h           db      '-h', 0
opt_q           db      '-?', 0
opt_version     db      '--version', 0

s_dash          db      '-', 0
s_stdin         db      'standard input', 0
s_open          db      '==> '
s_close         db      ' <=='
s_crlf          db      CR, LF, 0
s_prog          db      'head: ', 0
s_colon         db      ': ', 0

msg_version     db      'head (dos-head16) ', @CatStr(<!'>, %VERSION, <!'>), CR, LF, 0

msg_help        db      'Usage: head [-n NUMBER] [FILE]...', CR, LF
                db      'Copy the first 10 lines of each FILE to standard output.', CR, LF
                db      'With no FILE, or when FILE is -, read standard input.', CR, LF
                db      'With more than one FILE, each is preceded by a header', CR, LF
                db      'giving its name.', CR, LF
                db      CR, LF
                db      '  -n NUMBER      copy the first NUMBER lines instead of 10', CR, LF
                db      '  -h, --help     display this help and exit', CR, LF
                db      '      --version  output version information and exit', CR, LF
                db      CR, LF
                db      'A line ends at a CR LF, a LF or a CR.', CR, LF, 0

msg_badopt      db      "unrecognized option '", 0
msg_badnum      db      "invalid number of lines: '", 0
msg_noarg       db      "head: option requires an argument -- 'n", 0
msg_try         db      "'", CR, LF
                db      "Try 'head --help' for more information.", CR, LF, 0

msg_nofile      db      'No such file or directory', 0
msg_denied      db      'Permission denied', 0
msg_open        db      'cannot open', 0
msg_read        db      'read error', 0
msg_write       db      'head: write error', CR, LF, 0
msg_nomem       db      'head: not enough memory', CR, LF, 0

count           dd      10              ; lines wanted of each input
remain          dd      0               ; lines still to copy of this one
operands        dw      0               ; where in the tail they start
tailend         dw      0               ; the end of the command tail
nfiles          dw      0               ; how many operands
fname           dw      0               ; this input's name
handle          dw      0               ; and its handle
bufp            dw      0               ; and its buffer: buf or sbuf
sipos           dw      sbuf            ; standard input's unscanned bytes
sileft          dw      0               ;  and how many they are
sateof          db      0               ;  and 1 if a Ctrl-Z ended them
console         db      0               ; 1 if standard output is the console
headers         db      0               ; 1 once a header has been written
pendcr          db      0               ; 1 if the last byte seen was a CR
indev           db      0               ; 1 if this input is a character device
ateof           db      0               ; 1 once a device's Ctrl-Z has been read
status          db      0               ; the exit status

        ; the read buffers follow the program: they are not in the file
buf     label   byte                    ; a file's
sbuf    equ     buf + BUFSIZE           ; standard input's

        end     start
