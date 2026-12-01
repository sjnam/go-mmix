<p align="center"><img src="mmix-logo.svg" alt="MMIX" width="500"></p><!-- markdownlint-disable-line MD033 -->

[한국어](README.md) | English

This repository translates Donald E. Knuth's **MMIXware** into Korean literate programs (GWEB) and Go.
MMIX is a 64-bit RISC computer that Knuth designed for the examples in *The Art of Computer Programming* (TAOCP).
MMIXware is the package, written entirely in CWEB, that contains the machine's specification,
an assembler, a simulator, and a pipelined meta-simulator.

The `.gw` files in this repository translate the originals into Korean without omitting a single section,
and rewrite the C code in Go.
Explanations added by the translator are marked "보충:" ("supplement:") in the documents.
The Go programs were verified by checking that, given the same input, they produce byte-for-byte
the same output as Knuth's C programs.

> The original MMIXware is © 1999 Donald E. Knuth. Knuth's original files may be copied freely
> provided they are not changed; modified files must be given new names and must state that they
> are not part of MMIXware. The translations in this repository carry new names under those terms
> and are **not part of the MMIXware package.** The unmodified originals are available from Knuth's
> home page at <https://www-cs-faculty.stanford.edu/~knuth/mmix.html>.

Note that the literate programs and the typeset documents (`.pdf`) are written in Korean.
The Go code, its comments, and the programs' messages are in English, as in Knuth's originals.

## Directory layout

| Directory | Original | Kind | Contents |
| --- | --- | --- | --- |
| `mmixarith/` | `mmix-arith.w` | library | 64-bit integer arithmetic and IEEE floating-point arithmetic |
| `mmixio/` | `mmix-io.w` | library | Primitive input/output (`Fopen` and friends for `TRAP`) |
| `mmixal/` | `mmixal.w` | executable | The assembler. Turns `.mms` source files into `.mmo` object files |
| `mmixsim/` | `mmix-sim.w` | executable | The simple (non-pipelined) simulator. The original's `mmix` |
| `mmotype/` | `mmotype.w` | executable | Displays an `.mmo` object file in human-readable form |
| `mmmix/` | `mmmix.w` and three others | executable | The pipelined meta-simulator |
| `abstime/` | `abstime.w` | tool | Generates a number unique to each simulator build (the time stored in `rN`) |
| `nnix/` | | kernel | NNIX, the operating system Knuth never wrote, built up step by step (see [NNIX kernel](#nnix-kernel) below) |
| `nnixfs/` | | tool | Creates NNIX disk images and puts files into and takes files out of them |
| `examples/` | | examples | Examples that come with the original (see [Example files](#example-files) below) |

The originals for `mmmix/` are four files, `mmmix.w`, `mmix-pipe.w`, `mmix-config.w`,
and `mmix-mem.w`, and the translation is likewise split into four `.gw` files of the same names.

The root directory holds the following files.

- `mmixdoc.gw`: a translation of `mmix-doc.w`, the detailed specification of the MMIX architecture.
  It contains no code and is only typeset.
- `mmix-logo.mp`: the MMIX logo (MetaPost) placed on the contents page of `mmixdoc.gw`.
  The `mmix-logo.svg` at the head of this README is also generated from it.
- `boilerplate.gw`: the common preamble that every `.gw` reads in with `@i` at its start.
  It holds the copyright notice and the macros.
- `Makefile`: runs tangling, testing, and typesetting all at once.
- `go.mod`: defines the module `github.com/sjnam/go-mmix`.
- `BUGS.md`: bugs and documentation typos in the originals found during the translation (in English),
  with reproduction steps and patches.

The primary artifact in each directory is the `.gw` file. The Go source files `.go` are extracted
from the `.gw` by `gtangle`, and the `.pdf` documents are typeset with `gweave` and `luatex`.
The library packages (`mmixarith`, `mmixio`) also keep their `.go` files in the repository
so that `go get` works.

## Building

If you only need the executables, Go is all you need.

```sh
go install ./mmixal ./mmixsim ./mmotype ./mmmix    # install into $GOPATH/bin
# or
go build -o bin/ ./mmixal ./mmixsim ./mmotype ./mmmix
```

To modify and rebuild the literate programs `.gw`, you need the GWEB tools (`gtangle`, `gweave`).
To typeset the documents you also need `luatex`, `kotexgweb` for Korean typesetting, and `luamplib`
for the figures.
`make twill` further needs `gtwill` and `gtwill-refsort` built for GWEB 0.10.7 or later, and `python3`.

```sh
make          # tangle every .gw, then go vet and go test
make tangle   # .gw → .go (+ _test.go)
make test     # go vet + go test
make doc      # typeset each .gw into a .pdf and report the number of typesetting warnings
make twill    # use gtwill to build book-style .pdfs with a mini-index on every right-hand page
make intro    # extract the introductory guides of mmixal and mmixsim (*-intro.pdf)
make clean    # remove typesetting byproducts
```

## Executables

All four programs below print a usage message when run without arguments.

### `mmixal`: the assembler

```text
mmixal [-x] [-l listingname] [-b buffersize] [-o objectfilename] sourcefilename
```

Assembles `foo.mms`, written in MMIXAL, into the object file `foo.mmo`.

- `-l`: also produce a listing file.
- `-o`: change the name of the object file.
- `-b`: change the size of the line buffer (default 72 characters).
- `-x`: assemble out-of-range addresses by filling them in with the global register `$255`.

The MMIXAL language itself is described in the first chapter of `mmixal.pdf`, "Definition of MMIXAL."

### `mmixsim`: the simple simulator

```text
mmixsim <options> progfile command line-args...
```

Reads the object file `progfile.mmo` and runs it. The arguments that follow become the MMIX
program's `argc`/`argv`.
The main options are these.

| Option | Meaning |
| --- | --- |
| `-t<n>` | trace each instruction the first n times it is executed |
| `-e<x>` | trace each instruction that raises exception x |
| `-r` | trace hidden actions of the register stack |
| `-l<n>` | list source lines when tracing |
| `-s` | show statistics at the end |
| `-P` | show a profile at the end |
| `-v` / `-q` | be verbose about almost everything / show only the simulated standard output |
| `-i` / `-I` | run interactively / interact only after the program halts |
| `-f<file>` | use the file as the simulated standard input |
| `-D<file>` | produce a binary dump file (`.mmb`) that `mmmix` can read |

In interactive mode (`-i`), typing `h` lists the commands.
A command file is read in with `i filename`, and `q` quits.
This simulator has no caches and no pipeline; instead it counts a fixed time for each instruction
(mems `μ` and oops `υ`).

### `mmotype`: viewing object files

```text
mmotype [-s] [-v] mmofile
```

This program displays an `.mmo` file as addresses and contents, source line numbers, and the symbol table.
With option `-s` it shows only the symbol table; with `-v` it shows every tetrabyte of the input as it is read.

### `mmmix`: the pipelined meta-simulator

```text
mmmix [-s] [-k<kernel>] [-d<disk>] configfile progfile
```

Simulates `progfile` cycle by cycle on the hardware defined by the configuration file
`configfile` (`.mmconfig`).
The configuration file specifies the pipeline width, the functional units, the caches,
branch prediction, and so on.
The program file `progfile` may be in either of two formats.

- **`.mmb`**: a binary dump made by `mmixsim -D`. An ordinary user program, complete with
  text, data, pool, and stack segments and `Main`.
- **`.mmix`**: a hexadecimal text file. It can put anything at all into memory, with neither
  segment boundaries nor `Main`. It can test every aspect of the hardware, such as operating
  system code, virtual address translation, and interrupts, but the starting address must be
  set explicitly with the `@<x>` command.

When it runs, it shows the prompt `mmmix>`. The main commands are these.

| Command | Meaning |
| --- | --- |
| `<n>` | run for n cycles |
| `@<x>` | fetch the next instruction from address x |
| `b<x>` | stop when the instruction at address x is fetched |
| `v<x>` | select diagnostic output (`vff` shows almost everything) |
| `p`, `s` | print the pipeline contents, the statistics |
| `I`, `D`, `S`, etc. | print cache contents |
| `h`, `q` | help, quit |

Option `-s` runs silently until `TRAP 0,Halt,0` is reached.
Options `-k<kernel>` and `-d<disk>` were added by the translator. The former loads the object file of
the NNIX kernel after loading the program, and the latter attaches a disk image as the kernel's
block device (see [NNIX kernel](#nnix-kernel) below).

## Running the examples

The directory `examples/` holds the examples distributed by Knuth.
The examples below assume the executables are on your `PATH` and are run inside `examples/`.
The output files (`.mmo`, `.lst`, `.mmb`) are created in that directory.

```sh
cd examples
```

### 1. Saying hello

```sh
$ mmixal hello.mms          # creates hello.mmo
$ mmixsim hello
hello, world
$ mmotype hello.mmo         # look inside the object file
```

### 2. Copying a file, and a listing file

```sh
mmixal -l copy.lst copy.mms   # creates copy.mmo and the listing copy.lst
mmixsim copy copy.mms         # the MMIX program copies copy.mms to standard output
```

### 3. Tracing and statistics

```sh
mmixal primes.mms
mmixsim -s primes             # the first 500 primes, plus run statistics
mmixsim -t2 -l primes         # trace each instruction up to twice, with source lines
mmixsim -P -L primes          # profile
```

### 4. Testing all 256 instructions

The test program `silly.mms` is a weird test program that exercises almost all of the 256 opcodes.
It comes with the command file `silly.run` and the correct output `silly.out`.

```sh
$ mmixal silly.mms
$ mmixsim -i silly
mmix> i silly.run
...                               # about 100KB of output; it should match silly.out
mmix> q
```

### 5. The pipelined meta-simulator

First make a binary dump with `mmixsim -D`, then hand it to `mmmix` along with a configuration file.

```sh
$ mmixsim -Dhello.mmb hello
$ mmmix plain.mmconfig hello.mmb
mmmix> 10000
Running 10000 at time 0
hello, world
Halted at time 405
mmmix> q
Simulation ended at time 406.
Predictions: 0 in agreement, 0 in opposition; 0 good, 0 bad
Instructions issued per cycle:
  0   380
  1   26
```

The test program `silly` can be run the same way: run `mmixsim -Dsilly.mmb silly`,
then `mmmix plain.mmconfig silly.mmb`.
If you give the diagnostic command `vff` first, every movement in the pipeline is printed,
and there is an enormous amount of it.

A hexadecimal program sets its starting address explicitly. The following is Knuth's first
test program, which demonstrates complicated virtual address translation.

```sh
$ mmmix test1.mmconfig test1.mmix
mmmix> @8000000000010000
mmmix> b0
mmmix> 140
Running 140 at time 0 with breakpoint 0000000000000000
Breakpoint instruction fetched at time 137
mmmix> q
```

If you enter `vff` after the command `b0`, the state of every coroutine and buffer is printed
on every cycle.

### 6. Running under the NNIX kernel

Assemble the kernel with `make nnix` in the parent directory, then load it with `-k`. The kernel
lives in `nnix/`, so seen from `examples/` its path is `../nnix/nnix.mmo`. The output is the same,
but this time it takes many more cycles: the kernel boots first, takes a frame and copies the page in
for every page the user touches for the first time, and a real trap handler does the input/output.

```sh
$ make -C .. nnix
$ mmmix -k../nnix/nnix.mmo plain.mmconfig hello.mmb
mmmix> 1000000
Running 1000000 at time 0
hello, world
Halted at time 141305
mmmix> q
```

If you give the diagnostic command `v40` first, you can see every read and write the kernel makes
to the device registers.

### Example files

| File | Contents |
| --- | --- |
| `hello`, `copy`, `cp`, `echo` | basic input/output |
| `primes*`, `fib*`, `sort*`, `crypto*`, `harm`, … | examples from TAOCP 1.3′ and 1.4′ |
| `sim` | an MMIX simulator written in MMIXAL (TAOCP 1.4.3′) |
| `permu-*`, `coolcomb`, `alpha`, `leadingbit`, … | exercises from TAOCP Volume 7 |
| `silly`, `test`, `iotest*`, `hptest`, `fsubtest`, … | tests of the assembler and the simulator |
| `silly.run`, `silly.out` | the command file and expected output of the `silly` test |
| `*.mmconfig` | `mmmix` configuration files (`plain` is the safest choice) |
| `*.mmix` | hexadecimal programs for `mmmix` (`test1`, `test2`, `primes`, etc.) |

Names without an extension in the table refer to MMIXAL source files `.mms`.

## NNIX kernel

Knuth named MMIX's operating system NNIX but never wrote it (section 2 of `mmixdoc.pdf`).
The meta-simulator `mmmix` fills that gap with "magic": when `RESUME 1` is issued at the trap
address rT, the ten input/output traps such as `Fopen` and `Fputs` happen instantly inside the simulator.
`nnix/nnix.mms` is a small operating system that gradually fills that gap with a real kernel.
It has now reached stage nine.

**Stage 1: a real trap handler.** It decodes `TRAP 0,Y,Z`, reads the arguments from user memory,
issues a command to a memory-mapped input/output device, waits for it to finish, and returns the result.
The device is a host I/O device (HIO) added to `mmmix/mmixmem.gw`. It has seven registers at
physical address 2^48 (`#8001000000000000` as the kernel sees it). Reading and writing host files is
still done by `mmixio` inside the simulator, but now it goes through a hardware interface of device
registers. The device is designed this way because of the nature of the pipeline. Experiments with
`mmmix` show that device loads happen speculatively, that stores to the same address are merged in the
write buffer, and that halting with `SYNC 4` discards stores still left in the write buffer.

**Stage 2: real page tables and demand paging.** `mmmix -k` starts the kernel before the user program.
The kernel sets the trap address, switches rV to an empty page table with 8KB pages, and passes control
to the user with `RESUME 1`. The program image that `mmmix` loaded is treated as "the executable on disk,"
and whenever the user touches a page for the first time, a dynamic trap (an r, w, or x protection fault)
occurs; the kernel then takes a free frame and copies the page in from the image. The code that walks the
page tables follows almost verbatim what Knuth wrote in the specification (section 47 of `mmixdoc.pdf`).
Because the kernel runs with interrupts disabled, it always accesses user memory through this software
translation (paging pages in when needed). The device receives the user's rV in its register `RV` and
translates addresses through the same page table (an IOMMU). So even when a buffer spans several pages
whose frames are scattered through physical memory, input/output can be done with `mmixio`'s semantics
intact, without splitting it up.

**Stage 3: multiple processes.** The new system call `TRAP 0,11,0` (`Fork`) saves the current process's
context with `SAVE`, then builds the child's address space by copying every page that has been paged in
to a new frame. The parent receives the child's pid and the child receives 0. Each process has its own
page table and its own address-space number in rV, so the translation caches are not flushed on a switch.
When the interval counter rI reaches 0 and a timer interrupt occurs, the kernel does a `SAVE` right at the
entrance, switches to the next process's rV, and passes control with `UNSAVE` and `RESUME 1`. `Halt` ends
only that process; the machine halts only when the last process ends. There can be up to four processes.

```text
P0 P1 C0 C1 C2 P2 P3 P4 A        parent (P) and child (C) take turns printing
C3 C4 C                          the parent does not see a variable the child changed
```

**Stage 4: a file system.** `mmmix -d<disk>` attaches a single host file as a disk of 1KB blocks (device 1).
The disk format, NNIXFS, consists of a superblock, a FAT, a directory (64 entries, names up to 47
characters), and data blocks. The kernel mounts the disk at boot and handles files itself, from `Fopen`
to `Ftell`, with exactly the same semantics as `mmixio` (down to `Fseek` being unavailable in text mode,
the rules for alternating reads and writes under `w+b`, and redirecting `StdIn` to a file with `Fopen`).
Standard input/output still goes to the HIO, and if there is no disk, all input/output goes to the HIO
as in stage 3. One block is cached; the FAT and the directory are kept in memory and written to disk when
a file is closed and before the machine halts. Disk images are handled with the tool `nnixfs`.

```sh
$ go build ./nnixfs
$ ./nnixfs mkfs disk.img                 # an empty 1024-block (1MB) disk
$ ./nnixfs put disk.img examples/hello.mms
$ (cd examples && mmixal copy.mms && mmixsim -Dcopy.mmb copy hello.mms)
$ mmmix -s -knnix/nnix.mmo -ddisk.img examples/plain.mmconfig examples/copy.mmb
$ ./nnixfs ls disk.img
```

When Knuth's `iotest2` (which writes to a file the results of corner cases of `Fgets` and `Fgetws`
with embedded null bytes) is run on the disk, the file matches, down to the last byte, the expected
values Knuth recorded in his comments.

**Stage 5: `Exec` and a shell.** The new system call `TRAP 0,12,0` (`Exec`) takes a null-terminated
`argv` array and loads the object file `argv[0]` on the disk (or `argv[0].mmo` if that does not exist)
into a new address space for the current process. It then sets up exactly the same run-time environment
as `mmixsim`: it places `argv` in the pool segment, pushes onto the stack segment an `UNSAVE` context
holding `$0=argc`, `$1=argv`, and the global registers given by the object file's postamble, and starts
at `Main` through the process switch of stage 3. `TRAP 0,13,0` (`Wait`) reaps one terminated child and
returns its pid, sleeping if only living children remain. With these two and `Fork`, the small shell
`nnix/sh.mms` runs programs from the disk.

```text
nnix$ StdIn> hello, world              hello prints argv[0]
nnix$ StdIn> one two three             echo one two three
nnix$ StdIn> First Five Hundred Primes primes
...
nnix$ StdIn>                           exit
```

The `StdIn>` in the output is the prompt `mmmix` prints when it reads standard input. The shell is the
first program `mmmix` loads, so it is dumped with `mmixsim -Dsh.mmb sh`; the programs to run are assembled
and put on the disk with `nnixfs put`. Because `mmmix`'s standard input never signals EOF, you end the
session with `exit`.

**Stage 6: frame reclamation and copy-on-write.** Each frame has a reference count, and the frames of
terminated processes and of address spaces discarded by `Exec` are returned to the free list. No matter
how many times you run `hello` from the shell, the number of frames in use does not grow. `Fork` does not
copy pages, except those of the stack segment; it shares them. It turns off write permission in the PTEs
of both parent and child and leaves a mark in the PTE's `x` field, which the hardware ignores. When someone
writes there, a `w` fault occurs; if the frame then has only one user, the permission is simply restored,
and otherwise the page is copied. The same happens when the kernel writes to user memory (when it pages
pages in before the device writes through the IOMMU). Only the stack segment is copied right away, because
the kernel writes there with `SAVE` while interrupts are disabled, so write permission cannot be turned off.

**Stage 7: interrupt-driven input/output.** A block device command now takes 10000 cycles, and when it
finishes the device sets the input/output bit of rQ. A process waiting for the disk does a `SAVE` deep
inside the kernel (from `FsOp` down to `BlkIO`) and goes to sleep. Because `SAVE` also saves the kernel's
frames piled up on the register stack, when the process wakes it does an `UNSAVE` and returns right to
that spot. Meanwhile other processes run, and when the disk interrupt arrives, control passes immediately
to the awakened process. The block cache is shared, so the file system has a lock. When no process is
runnable, the kernel idles, watching the disk bit of rQ. Running a process that reads 16 blocks together
with a process that computes finishes 18% faster than the busy-waiting of stage 6 and hides nearly all of
the disk time.

**Stage 8: PTPs.** The `b1..b4` fields of rV are changed to 3, 6, 9, 12, the same as the environment
`mmmix` sets up by default, so that each segment has three table pages (levels 0, 1, 2). Page numbers of
1024 or more reach their PTE through one or two PTPs, and intermediate tables are taken from the frame
pool when first needed. The limit of 8MB per segment becomes 8TB. Everything that traverses an address
space (copying in `Fork`, discarding, paging out text pages) is gathered into a single `Walk` that takes
a callback. Segments that do not use PTPs skip the deeper levels by looking at a mark. Knuth's translation
code and the device's IOMMU were written to follow PTPs from the start, so nothing in them needed changing.

**Stage 9: register stack overflow.** At boot the kernel designates one frame as the continuation page
and puts it into `rC`. When the register ring spills into a stack page that has not yet been paged in,
the hardware writes it to the continuation page at the same offset and raises a stack overflow interrupt
(`#80` in rQ). The kernel pages in the empty page around rS and moves the continuation page's contents
there (exactly the use Knuth described in the specification). Since there is only one continuation page,
the interrupt is handled before switching to another process, and every time the kernel is entered it pages
in plenty of room above rS. This is necessary because the kernel runs with interrupts disabled, so a `SAVE`
that writes to a page not paged in is silently discarded, and a `POP` that reads from one silently reads 0.
A program that recurses 300 times with 101 local registers (240KB of register stack) runs, even when two
processes do so at the same time.

The details are in the chapters "Host input/output device" and "Block device" of `mmmix/mmixmem.pdf`,
in `nnixfs/nnixfs.pdf`, in the chapter "Loading the kernel" of `mmmix/mmmix.pdf`, and in the comments
of `nnix/nnix.mms`.

Without `-k`, `mmmix` behaves exactly like the original. The test `TestKernelMatchesMagic` compares the
output of the same program run by magic and run under the kernel;
`TestKernelPaging` tests buffers that cross page boundaries and faults that cannot be paged in;
`TestKernelFork` tests processes alternating through `Fork` and the timer, and a full process table;
`TestKernelFS` tests reading and writing files on the disk;
`TestKernelShell` tests running programs from the disk in the shell, and frame reclamation;
`TestKernelCow` tests copy-on-write;
`TestKernelSleep` tests other processes running while one waits for the disk;
and `TestKernelStack` tests register stack overflow.

The remaining limitations are these. Each segment can use up to 8TB (`2^30` pages). The file system has
a single directory and at most 64 files, and the table of open files is shared by all processes. `Exec`
accepts at most 32 arguments, totaling at most 4KB.

## Reading order for the documents

The documents are read as the `.pdf` files that `make doc` builds in the root and in each directory.
The numbers in the indexes are section numbers, not page numbers. To understand MMIX step by step,
the following order is recommended.

### Stage 1: getting to know the machine

1. **`mmixdoc.pdf`** (48 pages): the MMIX architecture specification. It covers the registers, the 256
   instructions, trips and traps, the special registers, and virtual address translation. Every other
   document assumes it, so read it first.
2. **The first two chapters of `mmixal/mmixal.pdf`**: "Definition of MMIXAL" and "Binary MMO output."
   They cover the assembly language and the object file format. Knuth's original distribution also
   detaches this part as `mmixal-intro`, an introductory text.
3. **The first two chapters of `mmixsim/mmixsim.pdf`**: "Introduction" and "Rudimentary I/O."
   They cover how to use the simulator and its run-time environment (`Main`, `argc`/`argv`,
   input/output through `TRAP`). They correspond to the original's `mmix-sim-intro`.

Read this far and run the programs in `examples/`, and you will be able to write programs for MMIX.

### Stage 2: inside the simple simulator

1. **`mmixarith/mmixarith.pdf`**: 128-bit multiplication and division, packing and unpacking of IEEE
   floating-point numbers, addition, multiplication, decimal conversion, and remainders. The simulator
   calls these routines when it emulates arithmetic instructions.
2. **`mmixio/mmixio.pdf`**: the implementation of `TRAP` input/output such as `Fopen`, `Fread`, and `Fputs`.
3. **The rest of `mmixsim/mmixsim.pdf`**: simulated memory, loading object files, the main loop that
   emulates instructions with a 256-way switch, trips and traps, and tracing.
4. **`mmotype/mmotype.pdf`**: a program that reads back the "Binary MMO output" you read in stage 1.
   It is a good review of the object file format.
5. **`abstime/abstime.pdf`** (3 pages): a small program for a breather.

### Stage 3: the pipelined meta-simulator

1. **`mmmix/mmixpipe.pdf`** (261 pages): the heart of the package. It builds up, piece by piece, a
   pipeline written as coroutines, dynamic speculation, the issue, execution, and commit stages, branch
   prediction, caches, virtual address translation, the write buffer, and interrupts. It helps to keep the
   virtual address and interrupt parts of `mmixdoc` from stage 1 at your side while reading it.
2. **`mmmix/mmixconfig.pdf`**: the `.mmconfig` file format, and how caches and functional units are built
   according to its settings.
3. **`mmmix/mmixmem.pdf`**: the place where memory-mapped input/output is attached. The translator added
   a host I/O device for the NNIX kernel.
4. **`mmmix/mmmix.pdf`**: the driver program that ties the modules above together. It covers loading
   `.mmix` and `.mmb` files and the interactive `mmmix>` commands.

The two simulators, `mmixsim` and `mmmix`, have chapters added by the translator, "Emulating the C library"
and "Testing." The former reproduces in Go exactly the behavior of the C standard library functions the
originals rely on (`fgets`, `sscanf`, and so on). The latter consists of Go tests that check that Knuth's
examples produce the same results as the C originals.
