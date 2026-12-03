#!/bin/sh
#
# Test head.com under DOSBox-X, emulating an 8086.
#
# head.com has no reference implementation, so this is its
# specification.  One batch file (steps.bat) runs every DOS-side step,
# and the results are checked on the host afterwards.  Each test below
# adds a step and says what it must give:
#
#   t RC 'COMMAND' ['FORMAT']
#       COMMAND's standard output, redirected to a file, must be exactly
#       the bytes printf(1) writes for FORMAT (none: no output), and its
#       exit status RC.  Redirected output is checked byte for byte: it
#       is where head must leave line endings as they are.
#   tf RC 'COMMAND' FILE...
#       The same, with the bytes of the host FILEs as the output.
#   st RC 'COMMAND'
#       COMMAND, which says itself where its output goes, must give the
#       exit status RC.
#   says RC 'ARGUMENTS' 'LINE'
#       head ARGUMENTS, with standard error sent to standard output
#       (err2out), must write the line LINE.
#   scr 'COMMAND' 'FORMAT'
#       COMMAND writes to the console; afterwards the text screen
#       (scrdump) must show the lines of FORMAT from its top, and
#       nothing else.  This is where head must write CR LF for every
#       line ending: a bare LF would leave the next line indented, and a
#       bare CR would overwrite the line.
#   raw 'LINE'
#       A batch line of its own (to type keys before a step).
#
# Helpers, built from tests/*.asm by make (their directory is the
# second argument):
#   err2out.com  runs head with standard error sent to standard output,
#                since DOS shells cannot redirect standard error
#   keys.com     puts keystrokes in the BIOS keyboard buffer ("~" is
#                Enter, "^" is Ctrl+Z, "_" is Ctrl+J), so that head
#                reads them from the console (CON), not from a
#                redirected file; alone, it empties the buffer
#   scrdump.com  writes the text screen to its standard output
#
# B: is a 160 KB floppy image (mtools), too small for BIG.TXT, for the
# full-disk error.
#
# Usage: tests/run.sh [path/to/head.com [helper-dir]]
# Environment: DOSBOX (default dosbox-x), KEEP=1 to keep the work
#              directory.

set -u

top=$(cd "$(dirname "$0")/.." && pwd)
exe=${1:-$top/head.com}
helpers=${2:-$top/build}
DOSBOX=${DOSBOX:-dosbox-x}

command -v "$DOSBOX" >/dev/null || { echo "$DOSBOX not found" >&2; exit 2; }
command -v mformat >/dev/null || { echo "mformat (mtools) not found" >&2; exit 2; }
for f in "$exe" "$helpers/err2out.com" "$helpers/keys.com" \
         "$helpers/scrdump.com"; do
    [ -f "$f" ] || { echo "$f not found" >&2; exit 2; }
done
exe=$(cd "$(dirname "$exe")" && pwd)/$(basename "$exe")
helpers=$(cd "$helpers" && pwd)

work=$(mktemp -d "${TMPDIR:-/tmp}/doshead.XXXXXX")
pass=0
fail=0
LC_ALL=C
export LC_ALL

cd "$work" || exit 2
mkdir c want
cp "$exe" c/head.com &&
cp "$helpers/err2out.com" "$helpers/keys.com" "$helpers/scrdump.com" c/ ||
    exit 2

# ------------------------------------------------------------------
# fixtures

# lines COUNT ENDING: l1, l2, ... each followed by ENDING
lines() {
    i=1
    while [ $i -le "$1" ]; do
        printf "l%d$2" $i
        i=$((i + 1))
    done
}

# twelve lines in each of the three formats, and the first ten of each
lines 12 '\n'   > c/LF.TXT
lines 12 '\r\n' > c/CRLF.TXT
lines 12 '\r'   > c/CR.TXT
lines 10 '\n'   > lf10
lines 10 '\r\n' > crlf10
lines 10 '\r'   > cr10

# every ending, mixed: eight lines, the fifth and seventh empty and the
# last not ended.  MIX.k is its first k lines.
: > MIX.0
k=0
for piece in 'a\r\n' 'b\n' 'c\r' 'd\n' '\r' 'e\r\n' '\r\n' 'f'; do
    j=$k
    k=$((k + 1))
    { cat MIX.$j; printf "$piece"; } > MIX.$k
done
cp MIX.8 c/MIX.TXT

printf 'one\ntwo' > c/NOEOL.TXT             # last line not ended
printf 'only' > c/ONE.TXT                   # one line, not ended
lines 3 '\r\n' > c/SHORT.TXT                # fewer than ten lines
: > c/EMPTY.TXT
printf '\n\n\r\n\r\rx\n' > c/BLANK.TXT      # five empty lines, then x
printf 'dash\r\n' > c/-DASH.TXT
mkdir c/DIR

# Ctrl-Z is a byte like any other in a file
printf 'a\032b\nc\032\nd\n' > c/CTRLZ.TXT

# a line longer than the read buffer (4096 bytes), then two short ones
x10000=$(printf '%10000s' '' | tr ' ' x)
printf '%s\nsecond\nthird\n' "$x10000" > c/LONG.TXT
printf '%s\n' "$x10000" > long1
printf '%s\nsecond\n' "$x10000" > long2

# larger than 64 KiB (200,000 bytes), and than the B: floppy
awk 'BEGIN { for (i = 1; i <= 5000; i++)
                 printf "line %05d of a file larger than 64 KiB\r\n", i }' \
    > c/BIG.TXT
head -n 10 c/BIG.TXT > big10
head -n 4500 c/BIG.TXT > big4500

# line endings at the edge of the 4096-byte read buffer
x4095=$(printf '%4095s' '' | tr ' ' x)
printf '%s\r\nnext\r\n' "$x4095" > c/EDGE1.TXT   # CR | LF
printf '%s\r\n' "$x4095" > edge1.1
printf '%s\rnext\r' "$x4095" > c/EDGE2.TXT       # CR | n: a CR line
printf '%s\r' "$x4095" > edge2.1
printf '%s\r' "$x4095" > c/EDGE3.TXT             # CR | end of file
printf '%sx\ny\n' "$x4095" > c/EDGE4.TXT         # x | LF
printf '%sx\n' "$x4095" > edge4.1
printf '%s\n\nz\n' "$x4095" > c/EDGE5.TXT        # LF | LF: an empty line
printf '%s\n' "$x4095" > edge5.1
printf '%s\n\n' "$x4095" > edge5.2
printf '%s\r\r\nz' "$x4095" > c/EDGE6.TXT        # CR | CR LF: an empty line
printf '%s\r\r\n' "$x4095" > edge6.2

mformat -C -f 160 -i b.img :: >/dev/null || exit 2

cat > c/rc.bat <<'EOS'
@echo off
if errorlevel 2 goto rc2
if errorlevel 1 goto rc1
echo rc0 >c:\r%1.out
goto end
:rc1
echo rc1 >c:\r%1.out
goto end
:rc2
echo rc2 >c:\r%1.out
:end
EOS

# ------------------------------------------------------------------
# the tests

n=0
printf '@echo off\r\n' > c/steps.bat

raw() { printf '%s\r\n' "$1" >> c/steps.bat; }

# step KIND RC COMMAND: the next step; its expected output goes to
# want/N afterwards
step() {
    n=$((n + 1))
    echo "$1" > want/$n.kind
    echo "$2" > want/$n.rc
    echo "$3" > want/$n.cmd
}

t() {
    step bytes "$1" "$2"
    raw "$2 >o$n.out"
    raw "call rc $n"
    printf "${3:-}" > want/$n
}

tf() {
    step bytes "$1" "$2"
    raw "$2 >o$n.out"
    raw "call rc $n"
    shift 2
    cat -- "$@" > want/$n
}

st() {
    step status "$1" "$2"
    raw "$2"
    raw "call rc $n"
}

says() {
    step says "$1" "head $2"
    raw "err2out head.com $2 >o$n.out"
    raw "call rc $n"
    printf '%s\n' "$3" > want/$n
}

scr() {
    step screen 0 "$1"
    raw "cls"
    raw "$1"
    raw "call rc $n"
    raw "scrdump >o$n.out"
    printf "$2" > want/$n
}

# --- the default count: ten lines, in each format
tf 0 'head LF.TXT' lf10
tf 0 'head CRLF.TXT' crlf10
tf 0 'head CR.TXT' cr10

# --- -n NUMBER, in each format; -nNUMBER and -NUMBER
t 0 'head -n 3 LF.TXT' 'l1\nl2\nl3\n'
t 0 'head -n 3 CRLF.TXT' 'l1\r\nl2\r\nl3\r\n'
t 0 'head -n 3 CR.TXT' 'l1\rl2\rl3\r'
t 0 'head -n3 CRLF.TXT' 'l1\r\nl2\r\nl3\r\n'
t 0 'head -3 CR.TXT' 'l1\rl2\rl3\r'
t 0 'head -n 1 LF.TXT' 'l1\n'
t 0 'head -n 1 CRLF.TXT' 'l1\r\n'
t 0 'head -n 1 CR.TXT' 'l1\r'
t 0 'head -n 0 LF.TXT'
tf 0 'head -n 12 CRLF.TXT' c/CRLF.TXT
tf 0 'head -n 13 CR.TXT' c/CR.TXT
tf 0 'head -n 010 LF.TXT' lf10
t 0 'head -n 2 -n 4 LF.TXT' 'l1\nl2\nl3\nl4\n'
t 0 'head -n 4 -2 LF.TXT' 'l1\nl2\n'
t 0 'head	-n	2	LF.TXT' 'l1\nl2\n'
# larger than any file, and than 32 bits: everything
tf 0 'head -n 65536 LF.TXT' c/LF.TXT
tf 0 'head -n 4294967295 LF.TXT' c/LF.TXT
tf 0 'head -n 4294967296 LF.TXT' c/LF.TXT
tf 0 'head -n 99999999999999999999 LF.TXT' c/LF.TXT

# --- mixed endings: every prefix, each ending kept as it is
k=0
while [ $k -le 8 ]; do
    tf 0 "head -n $k MIX.TXT" MIX.$k
    k=$((k + 1))
done
tf 0 'head MIX.TXT' MIX.8

# --- the last line not ended: no newline is added
t 0 'head NOEOL.TXT' 'one\ntwo'
t 0 'head -n 2 NOEOL.TXT' 'one\ntwo'
t 0 'head -n 1 NOEOL.TXT' 'one\n'
t 0 'head ONE.TXT' 'only'
t 0 'head -n 1 ONE.TXT' 'only'

# --- short and empty files, empty lines
tf 0 'head SHORT.TXT' c/SHORT.TXT
t 0 'head EMPTY.TXT'
t 0 'head -n 4 BLANK.TXT' '\n\n\r\n\r'
t 0 'head -n 5 BLANK.TXT' '\n\n\r\n\r\r'
tf 0 'head -n 6 BLANK.TXT' c/BLANK.TXT

# --- Ctrl-Z does not end a file
t 0 'head -n 2 CTRLZ.TXT' 'a\032b\nc\032\n'
tf 0 'head CTRLZ.TXT' c/CTRLZ.TXT
tf 0 'head <CTRLZ.TXT' c/CTRLZ.TXT

# --- long lines and large files
tf 0 'head -n 1 LONG.TXT' long1
tf 0 'head -n 2 LONG.TXT' long2
tf 0 'head LONG.TXT' c/LONG.TXT
tf 0 'head BIG.TXT' big10
tf 0 'head -n 4500 BIG.TXT' big4500
tf 0 'head -n 5000 BIG.TXT' c/BIG.TXT
tf 0 'head -n 4500 <BIG.TXT' big4500

# --- line endings at the edge of the read buffer
tf 0 'head -n 1 EDGE1.TXT' edge1.1
tf 0 'head -n 2 EDGE1.TXT' c/EDGE1.TXT
tf 0 'head -n 3 EDGE1.TXT' c/EDGE1.TXT
tf 0 'head -n 1 EDGE2.TXT' edge2.1
tf 0 'head -n 2 EDGE2.TXT' c/EDGE2.TXT
tf 0 'head -n 1 EDGE3.TXT' c/EDGE3.TXT
tf 0 'head -n 2 EDGE3.TXT' c/EDGE3.TXT
tf 0 'head -n 1 EDGE4.TXT' edge4.1
tf 0 'head -n 2 EDGE4.TXT' c/EDGE4.TXT
tf 0 'head -n 1 EDGE5.TXT' edge5.1
tf 0 'head -n 2 EDGE5.TXT' edge5.2
tf 0 'head -n 1 EDGE6.TXT' edge2.1
tf 0 'head -n 2 EDGE6.TXT' edge6.2
tf 0 'head -n 3 EDGE6.TXT' c/EDGE6.TXT
tf 0 'head -n 1 <EDGE1.TXT' edge1.1
tf 0 'head -n 1 <EDGE2.TXT' edge2.1

# --- standard input: redirected, a pipe, and -
tf 0 'head <LF.TXT' lf10
tf 0 'head <CRLF.TXT' crlf10
tf 0 'head <CR.TXT' cr10
t 0 'head -n 3 - <CR.TXT' 'l1\rl2\rl3\r'
tf 0 'head -n 4 <MIX.TXT' MIX.4
tf 0 'type MIX.TXT | head -n 6' MIX.6
tf 0 'type CRLF.TXT | head' crlf10
t 0 'head -n 2 <NOEOL.TXT' 'one\ntwo'
t 0 'head <EMPTY.TXT'
t 0 'head -n 0 <LF.TXT'

# --- standard input named again: it goes on from the next line, though
# the first time read a whole buffer.  H is the header, N the empty
# line and the header.
H='==> standard input <==\r\n'
N='\r\n==> standard input <==\r\n'
t 0 'head -n 1 - - <LF.TXT' "${H}l1\n${N}l2\n"
t 0 'head -n 1 - - <CRLF.TXT' "${H}l1\r\n${N}l2\r\n"
t 0 'head -n 1 - - <CR.TXT' "${H}l1\r${N}l2\r"
t 0 'head -n 2 - - - <CR.TXT' "${H}l1\rl2\r${N}l3\rl4\r${N}l5\rl6\r"
# to the end of the input, and after it
t 0 'head -n 5 - - - - <CRLF.TXT' \
    "${H}l1\r\nl2\r\nl3\r\nl4\r\nl5\r\n${N}l6\r\nl7\r\nl8\r\nl9\r\nl10\r\n${N}l11\r\nl12\r\n${N}"
t 0 'head -n 2 - - - <NOEOL.TXT' "${H}one\ntwo${N}${N}"
t 0 'type CR.TXT | head -n 1 - -' "${H}l1\r${N}l2\r"
# -n 0 reads nothing
t 0 'head -n 0 - - <LF.TXT' "${H}${N}"
# a file in between has its own buffer
t 0 'head -n 1 - LF.TXT - <CR.TXT' \
    "${H}l1\r\r\n==> LF.TXT <==\r\nl1\n${N}l2\r"
t 0 'head -n 1 - BIG.TXT - <MIX.TXT' \
    "${H}a\r\n\r\n==> BIG.TXT <==\r\nline 00001 of a file larger than 64 KiB\r\n${N}b\n"
# mixed endings, a line at a time
t 0 'head -n 1 - - - - - - - - - <MIX.TXT' \
    "${H}a\r\n${N}b\n${N}c\r${N}d\n${N}\r${N}e\r\n${N}\r\n${N}f${N}"
# at the edge of the read buffer: CR | LF, where the LF is the first
# line's; CR | n, where the byte read to look for a LF is the second's;
# and CR | CR LF
{ printf "$H"; cat edge1.1; printf "$N"; printf 'next\r\n'; } > again1
tf 0 'head -n 1 - - <EDGE1.TXT' again1
{ printf "$H"; cat edge2.1; printf "$N"; printf 'next\r'; } > again2
tf 0 'head -n 1 - - <EDGE2.TXT' again2
{ printf "$H"; cat edge2.1; printf "$N"; printf '\r\n'; printf "$N"; printf 'z'; } > again6
tf 0 'head -n 1 - - - <EDGE6.TXT' again6
{ printf "$H"; cat edge4.1; printf "$N"; printf 'y\n'; } > again4
tf 0 'head -n 1 - - <EDGE4.TXT' again4
{ printf "$H"; cat edge5.1; printf "$N"; printf '\n'; printf "$N"; printf 'z\n'; } > again5
tf 0 'head -n 1 - - - <EDGE5.TXT' again5
# a long line, then the next
{ printf "$H"; cat long1; printf "$N"; printf 'second\n'; } > again7
tf 0 'head -n 1 - - <LONG.TXT' again7
# a large file: the second time starts in the middle of it
{ printf "$H"; sed -n '1,3000p' c/BIG.TXT; printf "$N"; sed -n '3001,5000p' c/BIG.TXT; } > again8
tf 0 'head -n 3000 - - <BIG.TXT' again8

# --- several files: a header before each, an empty line between
t 0 'head -n 2 LF.TXT CRLF.TXT CR.TXT' \
    '==> LF.TXT <==\r\nl1\nl2\n\r\n==> CRLF.TXT <==\r\nl1\r\nl2\r\n\r\n==> CR.TXT <==\r\nl1\rl2\r'
{ printf '==> CRLF.TXT <==\r\n'; cat crlf10
  printf '\r\n==> lf.txt <==\r\n'; cat lf10; } > two
tf 0 'head CRLF.TXT lf.txt' two
t 0 'head -n 1 NOEOL.TXT ONE.TXT EMPTY.TXT SHORT.TXT' \
    '==> NOEOL.TXT <==\r\none\n\r\n==> ONE.TXT <==\r\nonly\r\n==> EMPTY.TXT <==\r\n\r\n==> SHORT.TXT <==\r\nl1\r\n'
t 0 'head -n 1 LF.TXT - <CR.TXT' \
    '==> LF.TXT <==\r\nl1\n\r\n==> standard input <==\r\nl1\r'
t 0 'head -n 1 - LF.TXT <CR.TXT' \
    '==> standard input <==\r\nl1\r\r\n==> LF.TXT <==\r\nl1\n'
t 0 'head -n 0 LF.TXT CR.TXT' '==> LF.TXT <==\r\n\r\n==> CR.TXT <==\r\n'
t 0 'head -n 1 LF.TXT LF.TXT' \
    '==> LF.TXT <==\r\nl1\n\r\n==> LF.TXT <==\r\nl1\n'
t 0 'head -n 1 C:\SHORT.TXT' 'l1\r\n'
# a file that cannot be opened: no header, and the others still copied
t 1 'head -n 1 LF.TXT MISSING.TXT CR.TXT' \
    '==> LF.TXT <==\r\nl1\n\r\n==> CR.TXT <==\r\nl1\r'
t 1 'head -n 1 MISSING.TXT CR.TXT' '==> CR.TXT <==\r\nl1\r'

# --- options
st 0 'head --help >help.out'
st 0 'head -h >help2.out'
st 0 'head -? >help3.out'
t 0 'head --version' "head (dos-head16) $(cat "$top/VERSION")\r\n"
t 0 'head -n 1 -- -DASH.TXT' 'dash\r\n'
t 0 'head -- -DASH.TXT' 'dash\r\n'
t 1 'head -DASH.TXT'
t 1 'head -n'
t 1 'head -n x LF.TXT'
t 1 'head -n 5x LF.TXT'
t 1 'head -n -5 LF.TXT'
t 1 'head -n +5 LF.TXT'
t 1 'head -5x LF.TXT'
t 1 'head -x LF.TXT'
t 1 'head -c 5 LF.TXT'
t 1 'head --bogus LF.TXT'
t 1 'head --helpx'
t 1 'head --hel'
# after an operand, -n is a file name (POSIX)
t 1 'head LF.TXT -n 2' '==> LF.TXT <==\r\nl1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\n'

# --- errors
t 1 'head MISSING.TXT'
t 1 'head NODIR\LF.TXT'
t 1 'head DIR'
st 1 'head -n 5000 BIG.TXT >B:\OUT.TXT'

# --- diagnostics, on standard error
says 1 'MISSING.TXT' 'head: MISSING.TXT: No such file or directory'
says 1 'NODIR\LF.TXT' 'head: NODIR\LF.TXT: No such file or directory'
says 1 '-x' "head: unrecognized option '-x'"
says 1 '-x' "Try 'head --help' for more information."
says 1 '--bogus LF.TXT' "head: unrecognized option '--bogus'"
says 1 '-n 5x LF.TXT' "head: invalid number of lines: '5x'"
says 1 '-nx LF.TXT' "head: invalid number of lines: 'x'"
says 1 '-n' "head: option requires an argument -- 'n'"
says 1 '-n 1 MISSING.TXT LF.TXT' 'head: MISSING.TXT: No such file or directory'
says 1 '-n 1 MISSING.TXT LF.TXT' '==> LF.TXT <=='

# --- the console as input: keys typed, read a line at a time
raw 'keys ab~'
t 0 'head -n 1' 'ab\r\n'
raw 'keys x~y~^~'
t 0 'head' 'x\r\ny\r\n'
raw 'keys x~y~'
t 0 'head -n 2 -' 'x\r\ny\r\n'
raw 'keys ^~'
t 0 'head'
# named twice: a line each; and after a Ctrl+Z it is read again
raw 'keys a~b~'
t 0 'head -n 1 - -' "${H}a\r\n${N}b\r\n"
raw 'keys a~^~b~^~'
t 0 'head - -' "${H}a\r\n${N}b\r\n"
# The console's Ctrl-Z is standard input's own, whatever is read in
# between.  DOSBox-X's console hands a typed Ctrl+J over as a LF, so one
# read gives three lines and the Ctrl-Z: the first - copies two and
# keeps the third, with the Ctrl-Z pending.  After the file, the second
# - copies that line and ends at the Ctrl-Z, without reading the q; the
# third reads on from the keyboard.  (A head that read on too early
# would not wait for keys here, but copy the q in the wrong place.)
raw 'keys a_b_c_^~q~^~'
t 0 'head -n 2 - LF.TXT - -' \
    "${H}a\nb\n\r\n==> LF.TXT <==\r\nl1\nl2\n${N}c\n${N}q\r\n"
raw 'keys'
# and a named device's Ctrl-Z is not standard input's
raw 'keys x~^~'
t 0 'head -n 2 CON - <LF.TXT' "==> CON <==\r\nx\r\n${N}l1\nl2\n"
raw 'keys x~^~y~^~'
t 0 'head -n 2 CON - CON - <LF.TXT' \
    "==> CON <==\r\nx\r\n${N}l1\nl2\n\r\n==> CON <==\r\ny\r\n${N}l3\nl4\n"
raw 'keys'

# --- the console as output: CR LF for every line ending
scr 'head -n 3 LF.TXT' 'l1\nl2\nl3\n'
scr 'head -n 3 CRLF.TXT' 'l1\nl2\nl3\n'
scr 'head -n 3 CR.TXT' 'l1\nl2\nl3\n'
scr 'head LF.TXT' 'l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\n'
scr 'head CR.TXT' 'l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\nl9\nl10\n'
scr 'head MIX.TXT' 'a\nb\nc\nd\n\ne\n\nf\n'
scr 'head -n 4 MIX.TXT' 'a\nb\nc\nd\n'
scr 'head -n 6 BLANK.TXT' '\n\n\n\n\nx\n'
scr 'head NOEOL.TXT' 'one\ntwo\n'
scr 'head -n 3 <CR.TXT' 'l1\nl2\nl3\n'
scr 'type CR.TXT | head -n 3' 'l1\nl2\nl3\n'
scr 'head -n 2 LF.TXT CR.TXT NOEOL.TXT' \
    '==> LF.TXT <==\nl1\nl2\n\n==> CR.TXT <==\nl1\nl2\n\n==> NOEOL.TXT <==\none\ntwo\n'
scr 'head -n 1 - - <CR.TXT' '==> standard input <==\nl1\n\n==> standard input <==\nl2\n'
scr 'head -n 2 EDGE6.TXT' "$x4095"'\n\n'
scr 'head --version' "head (dos-head16) $(cat "$top/VERSION")\n"

SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy timeout 300 \
    "$DOSBOX" -defaultconf -silent -nogui -nomenu \
    -set "cpu cputype=8086" -set "cpu cycles=max" \
    -c "mount c \"$work/c\"" \
    -c "imgmount b \"$work/b.img\" -t floppy" \
    -c "c:" -c "steps.bat" -c "exit" >dosbox.log 2>&1

# ------------------------------------------------------------------
# checks

ok()     { pass=$((pass + 1)); }
not_ok() { echo "FAIL: $*"; fail=$((fail + 1)); }

# check NAME COMMAND...
check() {
    name=$1
    shift
    if "$@"; then ok; else not_ok "$name"; fi
}

# rows: standard input without its trailing empty lines
rows() {
    awk '{ row[NR] = $0; if ($0 != "") last = NR }
         END { for (r = 1; r <= last; r++) print row[r] }'
}

i=1
while [ $i -le $n ]; do
    cmd=$(cat want/$i.cmd)
    out=c/O$i.OUT

    got=$(tr -d ' \r' < "c/R$i.OUT" 2>/dev/null | sed 's/^rc//')
    if [ "$got" = "$(cat want/$i.rc)" ]; then
        ok
    else
        not_ok "step $i ($cmd): exit status ${got:-missing}," \
            "expected $(cat want/$i.rc)"
    fi

    case $(cat want/$i.kind) in
    bytes)
        if [ -f "$out" ] && cmp -s "$out" want/$i; then
            ok
        else
            not_ok "step $i ($cmd): output differs"
            cmp "$out" want/$i 2>&1 | sed 's/^/    /'
        fi ;;
    says)
        if tr -d '\r' < "$out" 2>/dev/null | grep -qxF -- "$(cat want/$i)"; then
            ok
        else
            not_ok "step $i ($cmd): no line '$(cat want/$i)'"
            sed 's/^/    /' "$out" 2>/dev/null
        fi ;;
    screen)
        # the rows of the screen, without the empty ones below the text
        tr -d '\r' < "$out" 2>/dev/null | rows > got.txt
        # a line wider than the screen wraps, and more than 24 lines
        # scroll: the cursor is on the row after the last
        fold -w 80 want/$i | tail -n 24 | rows > want.txt
        if cmp -s got.txt want.txt; then
            ok
        else
            not_ok "step $i ($cmd): the screen differs"
            diff want.txt got.txt | sed 's/^/    /'
        fi ;;
    esac
    i=$((i + 1))
done

# --help, in HELP.OUT: -h and -? write the same
help=c/HELP.OUT
check "help: usage" grep -q '^Usage: head \[-n NUMBER\] \[FILE\]' $help
check "help: every line ends in CR LF" sh -c \
    "test \$(grep -c . $help) = \$(tr -cd '\r' < $help | wc -c)"
check "help: fits the screen" sh -c \
    "! tr -d '\r' < $help | awk 'length(\$0) > 79' | grep -q ."
check "help: -h same as --help" cmp -s $help c/HELP2.OUT
check "help: -? same as --help" cmp -s $help c/HELP3.OUT

# the full disk: B: took what fits of the output, and no more
check "full disk: the floppy is full" sh -c \
    "mdir -i b.img ::OUT.TXT 2>/dev/null | grep -q ' 0 bytes free'"

# the GR-DOS help topic: its header, plain ASCII, and lines that fit an
# 80-column screen
topic=$top/help/topics/HEAD.txt
check "help topic: header" test "$(sed -n 1p "$topic")" = "Topic: HEAD"
check "help topic: Files" grep -qx 'Files: HEAD.COM' "$topic"
check "help topic: ASCII" sh -c "! LC_ALL=C grep -q '[^ -~]' '$topic'"
check "help topic: width" sh -c "! awk 'length(\$0) > 79' '$topic' | grep -q ."

# ------------------------------------------------------------------

echo "$pass passed, $fail failed"
if [ "$fail" -ne 0 ] || [ "${KEEP:-0}" = 1 ]; then
    echo "work directory: $work"
else
    rm -rf "$work"
fi
[ "$fail" -eq 0 ]
