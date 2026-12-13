<p align="center"><img src="mmix-logo.svg" alt="MMIX" width="500"></p><!-- markdownlint-disable-line MD033 MD041 -->

Donald Knuth's **MMIXware**, translated into GWEB literate programs and Go.
MMIX is the 64-bit RISC computer Knuth designed for *The Art of Computer Programming*;
MMIXware is its specification, assembler, and simulators, written in CWEB.

Every section of the original is here, with Knuth's own prose quoted as faithfully as possible;
the translator's additions begin with the Go logo (`\Supplement:` in the sources). The programs
follow the version that [Martin Ruckert maintains](https://gitlab.lrz.de/mmix/mmixware)
(November 2026), and their output was compared byte for byte with that of the C originals.
Bugs found in the originals along the way are listed in [BUGS.md](BUGS.md).

## Layout

| Directory | Original | Contents |
| --- | --- | --- |
| `mmixal/` | `mmixal.w` | Assembler |
| `mmixsim/` | `mmix-sim.w` | Simple simulator (the original's `mmix`) |
| `mmmix/` | `mmmix.w`, `mmix-pipe.w`, `mmix-config.w`, `mmix-mem.w` | Pipelined meta-simulator |
| `mmotype/` | `mmotype.w` | Object file viewer |
| `mmixarith/` | `mmix-arith.w` | Integer and floating-point arithmetic library |
| `mmixio/` | `mmix-io.w` | Input/output library |
| `abstime/` | `abstime.w` | Generates the simulator's unique number (`rN`) |
| `nnix/`, `nnixfs/` | none | A new [NNIX kernel](#nnix-kernel) and its disk tool |
| `examples/` | | Knuth's examples and test programs |

The MMIX architecture specification (`mmix-doc.w`) is `mmixdoc.gw` in the root directory.

## Installation

Go is all you need.

```sh
go install ./mmixal ./mmixsim ./mmotype ./mmmix ./nnixfs
```

The sources are the `.gw` files; the `.go` files are extracted from them. Editing the sources
requires GWEB, and typesetting the documents also requires `luatex` and `luamplib`.

```sh
make        # extract .go from .gw and run the tests
make doc    # build the .pdf files
make twill  # build .pdf files with mini-indexes (needs gtwill and python3)
```

## Usage

```sh
cd examples
mmixal hello.mms                     # assemble into hello.mmo
mmixsim hello                        # run
mmixsim -t2 -l -s hello              # trace and show statistics
mmotype hello.mmo                    # view the object file

mmixsim -Dhello.mmb hello            # dump for the meta-simulator
mmmix -s plain.mmconfig hello.mmb    # run on the pipeline
```

Without `-s`, `mmmix` is interactive: enter a number to run that many cycles, `h` for help,
or `q` to quit. The `.mmconfig` file defines the pipeline and caches.
Run any of the programs without arguments to see its other options.

## NNIX kernel

Knuth named MMIX's operating system NNIX but never wrote it.
`nnix/nnix.mms` is a small NNIX that runs on `mmmix`, with demand paging, preemptive processes,
`Fork`/`Exec`/`Wait`, a file system, and interrupt-driven I/O.
This example puts a program on a disk and starts the shell.

```sh
cd examples
make -C .. nnix
mmixal hello.mms
mmixsim -Dsh.mmb ../nnix/sh
nnixfs mkfs disk.img
nnixfs put disk.img hello.mmo
mmmix -s -k../nnix/nnix.mmo -ddisk.img plain.mmconfig sh.mmb
```

Type `hello` in the shell to run it, and `exit` to leave.
The options `-k` (kernel) and `-d` (disk) are not in the original; without them `mmmix` behaves
exactly as the original does. The design is described in the comments of `nnix/nnix.mms`.

## Reading order

Build the documents with `make doc`.

1. **Learning MMIX**: `mmixdoc`, the first two chapters of `mmixal`, the first two chapters of `mmixsim`
2. **The simple simulator**: `mmixarith`, `mmixio`, the rest of `mmixsim`, `mmotype`
3. **The pipeline**: `mmixpipe`, `mmixconfig`, `mmixmem`, `mmmix`

## Copyright

The original MMIXware is © 1999 Donald E. Knuth. This repository is a modified version under new names
and is **not part of MMIXware.** The original is available from
[Martin Ruckert's repository](https://gitlab.lrz.de/mmix/mmixware) and from
[Knuth's home page](https://www-cs-faculty.stanford.edu/~knuth/mmix.html).

The Go gopher in the logo that marks the translator's additions was designed by Renée French
and is licensed under [Creative Commons Attribution 4.0](https://creativecommons.org/licenses/by/4.0/).
