# head16

A POSIX-style `head` for 16-bit real-mode DOS, written in 8086 assembly
and built with [JWasm](https://github.com/Baron-von-Riedesel/JWasm).

`head.com` is a 1.8 KB `.COM` program that runs on any DOS from 2.0 and
an original PC up. It copies the first lines of files, or of its
standard input, to standard output, and it reads text from DOS, Unix
and classic Mac OS alike: a line ends at a CR LF, a LF or a CR.

It follows the [gr-dos/hello16](https://github.com/gr-dos/hello16)
conventions as a layout 2 (assembly only) utility, with one difference:
it is assembled with JWasm, in MASM syntax, rather than NASM (see
[Building](#building)).

## Usage

    head [-n NUMBER] [--] [FILE]...

    head FILE                the first 10 lines of FILE
    head -n 3 FILE           the first 3 lines
    head A.TXT B.TXT         the first 10 lines of each, under its name
    dir | head -n 5          the first 5 lines of standard input
    head -n 5 A.TXT - <B.TXT - is standard input, in its place
    head --help              show help (also -h, -?)
    head --version           show version

The exit status is 0 when every input was read, and 1 if an input could
not be opened or read, the output failed, or an option was bad.

### Options

- **`-n NUMBER`** copies the first NUMBER lines of each input instead of
  10. NUMBER is an unsigned decimal number; `-n 0` copies nothing. A
  number too large for 32 bits means every line. `-nNUMBER` and the
  historical `-NUMBER` (`head -5`) mean the same, and the last one given
  wins.
- **`--`** ends the options, so that a later `-NAME` is a file.
- Options come before the operands (POSIX): in `head A.TXT -n 2`, `-n`
  and `2` are file names.
- `-c` (a count of bytes) is not provided.

### Operands

- **Files** are read in command-line order. A file that cannot be
  opened or read is reported on standard error, and `head` goes on with
  the next.
- **`-`** is standard input, wherever it appears. With no operands,
  `head` reads standard input: a redirected file, a pipe, or the
  keyboard (Ctrl+Z, then Enter, ends typed input). Standard input is
  never reopened or rewound: a second `-` goes on with the line after
  the last one the first copied, so `head -n 5 - - <A.TXT` shows lines
  1 to 5 and then 6 to 10. At the keyboard, a `-` after one that ended
  at a Ctrl+Z reads what is typed next.
- **Several operands**: each input's lines follow a header with its name
  as it was typed (`standard input` for `-`), and an empty line
  separates one input from the next, as POSIX has it:

      ==> A.TXT <==
      first line of A.TXT

      ==> B.TXT <==
      first line of B.TXT

  The header and the empty line are written with CR LF.
- `head` does not expand wildcards, and splits the command line at
  blanks only: quotes are not special.

### Line endings

A line ends at a **CR LF** (DOS), a **LF** (Unix) or a **CR** (classic
Mac OS). A CR LF is one line ending, also when the two bytes fall in
different reads of the file; a LF followed by a CR is two. The formats
can be mixed in one file. A last line with no ending still counts as a
line.

What is written depends on where standard output goes:

- **To the console**, every line ending is written as CR LF, so that a
  Unix or Mac file reads properly on the screen.
- **To a file, a pipe or another device**, the bytes are copied
  unchanged: each line keeps the ending it had, mixed endings stay
  mixed, and nothing is added after a last line that has no ending. So
  `head -n 5 UNIX.TXT >NEW.TXT` gives a file with LF endings.

"The console" is a character device that DOS marks as the console
output (bits 7 and 1 of its device information, INT 21h 4400h): `CON`.
`NUL`, `PRN` and `AUX` get the bytes unchanged, and so does a device
that is only the console input.

### Files, devices and Ctrl+Z

All I/O is DOS handle I/O (INT 21h 3Fh/40h), a 4 KB buffer at a time.
Lines are never held in memory, so their length is not limited, nor is
the size of a file. `head` stops reading an input once its lines are
out. (Just one case needs another read: when the last line wanted ends
in a CR that is the last byte of a buffer, to see whether a LF
follows.) Standard input has a buffer of its own, and what was read of
it past the last line copied is kept for the next `-`.

In a disk file a Ctrl+Z (1Ah) is a byte like any other, and does not
end the file. A character device has no size, so its input, the
keyboard's too, does end at a Ctrl+Z. The DOS console driver ends a
*write* at a Ctrl+Z; `head` skips the Ctrl+Z and writes the rest, so a
file that has one is still shown in full on the screen.

`head.com` needs about 10 KB of memory: the program, the two buffers
and a small stack.

## Building

Everything is built and tested on a Linux host, driven by GNU make:

    make         # builds head.com
    make test    # runs the test suite under DOSBox-X
    make dist    # builds build/head16-VERSION.zip
    make check   # tests the build itself
    make clean

`make` first runs `scripts/fetch-jwasm`, which fetches the JWasm source
at the commit pinned in that script and builds it into `build/tools`
(this needs `git`, `make` and a C compiler; JWasm is not packaged by
the common distributions). To use another JWasm, name it, on the
command line or in the environment:

    make JWASM=/usr/local/bin/jwasm

`JWASM` wins over the pinned one whenever it is given, for `head.com`
and for the test helpers. `build/jwasm.path` records the assembler last
used, so a build with another one, or without `JWASM` again, assembles
everything again.

`head.com` is a flat binary assembled straight from `head.asm`
(`jwasm -bin`), with no linker and no library, and `.8086` makes JWasm
reject any instruction newer than the 8086's. The same source and the
pinned JWasm give the same bytes on every host.

`make dist` (`scripts/mkdist`) is reproducible too: every entry of the
archive has the time `SOURCE_DATE_EPOCH`, as UTC, and the entries are in
a fixed order with no owner or extra fields. Without `SOURCE_DATE_EPOCH`
the time is that of the last git commit or, outside a git checkout,
1980-01-01 (315532800), so a release is the same archive wherever it is
packaged.

`make check` runs `tests/build.sh`, which tests both in a copy of the
tree: that a `JWASM` override is used, also after a build with the
pinned assembler, and that two clean packaging runs give identical
archives.

### Tests

`make test` runs `tests/run.sh`, which needs `dosbox-x` and `mtools` on
the host (override the emulator with `DOSBOX=`; set `KEEP=1` to keep the
work directory). There is no C version to compare against, so the
script is the specification. It builds fixtures in a temporary
directory, writes one batch file holding every DOS-side step, runs it
in a headless DOSBox-X emulating an 8086, and checks the results on the
host:

- redirected output byte for byte, for all three line-ending formats,
  mixed endings, a last line with no ending, empty lines, empty and
  short files, a 10,000-byte line, a 200 KB file, line endings on both
  sides of the read-buffer boundary, and Ctrl+Z bytes;
- standard input from a redirected file, a pipe and the keyboard, and
  named more than once;
- the headers for several files, with the default and explicit counts;
- options, bad options, and files that cannot be opened;
- diagnostics on standard error, a full disk, and exit statuses;
- output to the console, by reading the text screen back.

Three small 8086 helpers in `tests/` make the last ones possible:
`err2out.com` runs `head` with standard error sent to standard output
(DOS shells cannot redirect it), `keys.com` types keys into the BIOS
keyboard buffer, and `scrdump.com` writes the text screen to a file.

## Conventions

As in [gr-dos/hello16](https://github.com/gr-dos/hello16):

- `main` only changes by merging a pull request, and the `test` job of
  `.github/workflows/ci.yml` must pass first.
- `head --version` prints `head (dos-head16) VERSION`, with the one line
  of the `VERSION` file, which the `Makefile` passes to the assembler.
  Versions are MS-DOS style: `0.01`, `0.02`, ... `1.00`.
- `.github/workflows/release.yml` runs on every push to `main`. If
  `VERSION` names a version with no `v<VERSION>` tag yet, it builds and
  tests `head.com`, tags the merge commit, and publishes a GitHub
  release with `head.com` and `head16-VERSION.zip` (the program, its
  GR-DOS help topic `help/topics/HEAD.txt`, this README and the
  license). To release, bump `VERSION` in the pull request.

## Files

- `head.asm`: the program
- `Makefile`: the JWasm build (`make`, `make test`, `make dist`,
  `make check`, `make clean`)
- `scripts/fetch-jwasm`: fetch and build the pinned JWasm
- `scripts/mkdist`: write the reproducible release archive
- `VERSION`: the version, assembled in and printed by `--version`
- `help/topics/HEAD.txt`: the GR-DOS help topic
- `tests/run.sh`: the test suite, run under DOSBox-X by `make test`
- `tests/*.asm`: the test helpers
- `tests/build.sh`: the tests of the build, run by `make check`
- `.github/workflows/ci.yml`: build and test on PRs and pushes to `main`
- `.github/workflows/release.yml`: tag and release when `VERSION` changes

## License

MIT. See `LICENSE`.
