% NNIX: The operating system of MMIX that Knuth didn't make, built little by little.
%
% Knuth gave the name NNIX to the operating system of MMIX, but he didn't make one (see
% mmixdoc.gw, section 2). The meta-simulator mmmix fills that place with ``magic'': When
% RESUME 1 is dispatched at location rT, the ten I/O traps of MMIX-SIM are performed
% behind the scenes, in no time at all.
%
%   Stage 1 (2026-10-06): A genuine trap handler. It classifies the traps, reads the
%     arguments from the user's memory, translates virtual addresses to physical
%     addresses, and has the input or output done by way of device registers.
%   Stage 2: The kernel boots first, with genuine page tables and demand paging. The
%     program image that mmmix has loaded is considered to be ``the executable file on
%     disk''; whenever the user touches a page for the first time, we take a new frame
%     and copy the page into it from the image.
%   Stage 3: Several processes. A new system call Fork (TRAP 0,11,0) makes a child by
%     copying the address space, and the timer interrupts of the interval counter rI run
%     the processes in turn, by means of SAVE and UNSAVE. Halt finishes only its own
%     process; we stop when the last process finishes.
%   Stage 4: A file system. The disk of the block device that is attached by mmmix -d
%     (in NNIXFS format, made by the host tool nnixfs) is mounted when we boot, and the
%     kernel does the file operations itself. Standard input and output (handles 0, 1,
%     2) still go to the HIO. If there is no disk, all I/O goes to the HIO as in stage
%     3.
%   Stage 5: Exec and Wait. Exec (TRAP 0,12,0) loads an object file of the disk into a
%     new address space of the current process, sets up the same environment as MMIX-SIM
%     does, and runs it. Wait (TRAP 0,13,0) reaps a child that has finished. With these
%     two and Fork, a shell (nnix/sh.mms) runs the programs on the disk.
%   Stage 6: Reclaimed frames and copy on write. Every frame has a reference count, and
%     the frames of a finished process, or of an address space that Exec has discarded,
%     return to a free list. Fork doesn't copy pages, except in the stack segment; it
%     shares them, turning off the write permission and putting a COW mark into the x
%     field of the PTE. The copying is done when somebody writes there.
%   Stage 7: Interrupt-driven I/O. Every command of the block device takes time, and the
%     device turns on an I/O bit of rQ when it is done. A process that waits for the
%     disk does a SAVE inside the kernel and goes to sleep (a kernel continuation),
%     while other processes run. The file system has a lock, because the block cache is
%     shared.
%   Stage 8: PTPs. Every segment has three table pages, and intermediate tables are made
%     when they are needed. The limit of 8MB per segment becomes 8TB.
%   Stage 9: Register stack overflow. We put a continuation page into rC. When the
%     register ring spills into a stack page that hasn't been brought in yet, the
%     hardware writes to the continuation page instead and causes a stack overflow
%     interrupt; then the kernel brings the page in and transfers the continuation page
%     to it (see mmixdoc.gw, section 45).
%
%   mmixal -b 250 -o nnix.mmo nnix.mms
%   mmmix -knnix.mmo plain.mmconfig hello.mmb
%
% With -k, mmmix loads this kernel after it has set up its canned environment, and
% starts at Boot, with the place where the user program should start in rWW. The UNSAVE
% that was prefetched restores the user's registers first.
%
% The layout of physical memory:
%   0 .. 4<<32    the program image loaded by mmmix (segment i at i<<32)
%   4<<32         mmmix's skeleton page table (not used after booting)
%   5<<32         the code and data of this kernel
%   6<<32         kernel memory: FAT 16KB, directory 4KB, block cache 1KB, line
%                 buffer 1KB; Exec's argument buffer at #5800; the handle table at
%                 #8000 (256 entries x 64 bytes); Exec's kernel handle at #c000;
%                 a page that is always zero at #10000; frame management at #18000
%                 (next new frame, head of the free list); the reference count of
%                 each frame from #20000 on
%   7<<32         the page tables of process p are at 7<<32+p<<17, three pages
%                 for each segment (levels 0, 1, 2); the intermediate tables
%                 pointed to by PTPs come from the frame pool
%   8<<32 ..      the frame pool; we take a frame from the free list first, and if
%                 that is empty, a new one from the front
%   2^48+d<<16    device d; d=0 is the HIO, d=1 is the block device
%
% The rV of process p is #369C0D0700000000+p<<17+(p+1)<<3. This means b1..b4=3,6,9,12
% (the same as in the canned environment of mmmix), page size 2^13, table root
% r=7<<32+p<<17, address space number n=p+1, and hardware translation (f=0). Since each
% process has its own address space number, we don't flush the translation caches when
% we switch processes. The tables of segment i are pages 3i, 3i+1, and 3i+2 from the
% root. If we write the page number with radix-1024 digits a2 a1 a0, the PTE of a page
% less than 1024 is in the first table; the PTEs of the next million pages are reached
% through a PTP of the second table; and the PTEs of the next billion pages are reached
% through two PTPs, beginning in the third table (see mmixdoc.gw, section 45). Thus each
% segment can use 2^30 pages (8TB). Until stage 7 we had b1..b4=1,2,3,4, and each
% segment had only one table page (8MB).
%
% The kernel runs with interrupts disabled. So if the kernel reads an empty user page
% via hardware translation, there is no fault; it quietly reads 0. Therefore the kernel
% always translates with UserPA (bringing the page in if necessary) when it touches the
% user's memory. However, the PUSHJ of a handler might spill the user's local registers
% into the stack segment (at rS); so the first StackPages pages of the stack segment are
% brought in when we boot, and whenever the stack overflows we bring in two more pages
% above rS (see StackOvf).
%
% The devices receive the user's rV in register RV, and translate addresses with the
% same page tables (an IOMMU). So the kernel passes the user's virtual addresses as they
% are; all it does beforehand is to bring in the pages of the buffer. The frames of the
% buffer may be scattered in physical memory.
%
% Rules for dealing with a device in the pipeline (confirmed by v40 traces of mmmix):
%   - A load from a device can be done speculatively, and it can overtake an earlier
%     store that is still in the write buffer. So we have made sure that reading a
%     device has no side effects.
%   - Consecutive stores to the same address are combined in the write buffer, and the
%     earlier value vanishes. The kernel waits until the previous command is done (that
%     is, until DONE changes) before it gives the next one.
%   - If we stop with SYNC 4, the stores that remain in the write buffer are lost. So we
%     do a SYNC 5 first.

% Registers of the host I/O device. All of them are octabytes.
HIO     IS    #8001             base address of device 0 (made by SETH)
ID      IS    #00               read: the constant "NNIX-HIO"
ARG0    IS    #08               write: the first argument
ARG1    IS    #10               write: the second argument
CMD     IS    #18               write: (op<<8)|handle, performed as soon as it arrives
RESULT  IS    #20               read: the result of the last command
DONE    IS    #28               read: the number of commands finished so far
RV      IS    #30               read and write: the rV value used to translate addresses

% The operation codes are the same as the Y of TRAP (Fopen=1 .. Ftell=10). 0 is a trip
% warning.
TripWarn IS    0
MaxOp   IS    10
Fork    IS    11                TRAP 0,Fork,0: the parent gets the child's pid, the child gets 0

% The process table. Each entry has 16 octabytes.
NProc   IS    4                 at most four processes (this must be a power of 2)
ST      IS    0                 0: free slot, 1: ready, 2: zombie, 3: asleep in Wait, 4: asleep in the kernel
RVO     IS    8                 the rV of this process
CTX     IS    16                address of the context returned by SAVE (a virtual address of this process)
BBO     IS    24                rBB (the user's $255)
WWO     IS    32                rWW
XXO     IS    40                rXX
YYO     IS    48                rYY
ZZO     IS    56                rZZ
Quantum IS    10000             one slice of the timer (in cycles)
PAR     IS    64                pid of the parent (-1 if none)
BACK    IS    72                1 if empty pages come from the program image, 0 if they are filled with zeros
PShift  IS    7                 an entry is 128 bytes long
SCHAN   IS    80                what we're waiting for in state 4 (1: the disk, 2: the file system lock)
KPC     IS    88                if asleep in the kernel, the kernel address to return to when awakened (else 0)
S255    IS    96                the value of $255 at that time
DiskBit IS    #100              the bit of rQ turned on when the block device finishes a command (cleared with ANDNL)
Exec    IS    12                TRAP 0,Exec,0: $255 is an argv array ending with null; no return if successful
Wait    IS    13                TRAP 0,Wait,0: reap a finished child and get its pid (-1 if there are no children)
MaxArg  IS    32                Exec accepts at most 32 arguments
EBufOff IS    #5800             where Exec keeps copies of the argument strings (4KB)
IHOff   IS    #c000             the kernel handle with which Exec reads the object file
COW     IS    #0001             copy-on-write mark in a PTE's x field (ignored by hardware); use ORH and ANDNH

% Registers of the block device (device 1). The offsets of ID, CMD, RESULT, and DONE are
% the same as in the HIO.
BLK     IS    #8001             the base address of device 1 is made by SETH BLK and ORML BLKLO
BLKLO   IS    #0001
BBLOCK  IS    #08               write: the block number
BADDR   IS    #10               write: the address of the buffer in memory
BSize   IS    1024              number of bytes in a block

% The file system (in the same format as nnixfs/nnixfs.gw) and its kernel memory (from
% 6<<32)
NDirBlk IS    4                 number of directory blocks
NEnt    IS    64                number of directory entries
NameMax IS    47                maximum length of a name
MaxFatBlk IS  16                number of FAT blocks that the kernel can hold
DirOff  IS    #4000             offset of the directory (the FAT is at 0)
BufOff  IS    #5000             offset of the block cache
LineOff IS    #5400             offset of the line buffer
HOff    IS    #8000             offset of the handle table
HKIND   IS    0                 handle entry: 0 if closed, 1 if console, 2 if file
HMODE   IS    8                 mode code of mmixio
HENT    IS    16                number of the directory entry
HPOS    IS    24                position
HCBLK   IS    32                the disk block containing the position (0 if unknown)
HCIDX   IS    40                number of that block within the file

PageS   IS    13                the page size is 2^13 bytes
StackPages IS    4              number of pages of the stack segment that are brought in when we boot

        LOC   #8000000500000000
% Booting. mmmix has put the starting address of the user program into rWW and a
% negative value into rXX, and the prefetched UNSAVE has restored the user's registers.
% As at the entrance for traps, we hide the user's local registers and call Init; then
% RESUME 1 takes us to the user.
Boot    PUT   rK,0              the kernel runs with interrupts disabled
        PUT   rBB,$255          RESUME 1 will restore the user's $255
        GET   $255,rJ
        PUSHJ $255,Init
        PUT   rJ,$255
        NEG   $255,0,1          the user's rK: everything enabled
        RESUME 1                go to rWW
Main    IS    Boot

% The entrance for traps. TRAP moves the user's $255 to rBB, sets $255 to rJ, and comes
% here. Since rJ itself is unchanged, we may use $255 as we like. First PreSave provides
% room in the stack for the kernel. In the cases of Fork and Wait we save the context
% immediately; otherwise PUSHJ $255 hides all of the user's local registers and we work
% in a new frame. Global registers are never touched.
TrapEnt GET   $255,rJ
        PUSHJ $255,PreSave      first provide room in the stack for the kernel
        PUT   rJ,$255
        GET   $255,rXX
        SLU   $255,$255,32
        SRU   $255,$255,40      $255=opcode, X, Y from the low tetra of rXX
        CMP   $255,$255,Fork
        BZ    $255,DoFork
        GET   $255,rXX
        SLU   $255,$255,32
        SRU   $255,$255,40
        CMP   $255,$255,Wait
        BZ    $255,DoWait
        GET   $255,rJ
        PUSHJ $255,Syscall
        PUT   rJ,$255           restore the user's rJ
        NEG   $255,0,1          the rK to return with: everything enabled (as in the primitive handlers)
        RESUME 1                rK<-$255, $255<-rBB

% The entrance for dynamic traps. Registers are handed over in the same way as for TRAP.
% First of all, PreSave handles a stack overflow and provides room in the stack for the
% kernel; since there's only one continuation page, this must be done before we switch
% to another process. Then we look for protection faults (r, w, x), and then for the
% disk. If it's the timer, we switch processes only if at least two of them are ready;
% if there's only one, the timer is turned off (we don't set rI again). Fault clears the
% rest.
DynEnt  GET   $255,rJ
        PUSHJ $255,PreSave      stack overflow is handled here too
        PUT   rJ,$255
        GET   $255,rQ
        SRU   $255,$255,32
        AND   $255,$255,#e0
        BNZ   $255,1F           a protection fault
        GET   $255,rQ
        SRU   $255,$255,8
        AND   $255,$255,1
        BNZ   $255,DiskTick     the disk has finished a command
        GET   $255,rQ
        AND   $255,$255,#40     the interval interrupt
        BZ    $255,1F
        GETA  $255,NReady
        LDO   $255,$255,0
        CMP   $255,$255,1
        BP    $255,Tick
        GET   $255,rQ
        ANDN  $255,$255,#40
        PUT   rQ,$255
        NEG   $255,0,1
        RESUME 1
1H      GET   $255,rJ
        PUSHJ $255,Fault
        PUT   rJ,$255
        NEG   $255,0,1
        RESUME 1

% Init: Set the trap addresses, change rV and the device's RV to the page tables of
% process 0, and bring in the front part of the stack segment. The tables are empty at
% first (memory is zero). The register ring is almost empty when we boot, so there's no
% danger that local registers will be spilled, after rV has changed, into stack pages
% that haven't been brought in yet.
        PREFIX Init:
t       IS    $0
k       IS    $1
rj      IS    $2
res     IS    $3
:Init   GET   rj,:rJ
        GETA  t,:TrapEnt
        PUT   :rT,t
        GETA  t,:DynEnt
        PUT   :rTT,t
        SETH  t,#8000
        ORMH  t,#0006
        ORML  t,#0001
        ORL   t,#8000
        SETH  k,#8000
        ORMH  k,#0008
        STO   k,t,0             the first new frame is 8<<32
        PUSHJ res,:AllocFrame   the continuation page (zero, because it's a new frame)
        GETA  t,:ContPage
        STO   res,t,0
        ANDNH res,#8000
        OR    res,res,6         in the form of a PTE: readable and writable
        PUT   :rC,res
        GETA  t,:Procs
        LDO   t,t,:RVO          the rV of process 0
        PUT   :rV,t
        SETH  k,:HIO
        STO   t,k,:RV
        SET   k,0
1H      SETH  res+1,#6000
        SLU   t,k,:PageS
        OR    res+1,res+1,t
        PUSHJ res,:PageIn       page k of the stack segment
        ADD   k,k,1
        CMP   t,k,:StackPages
        BN    t,1B
        PUSHJ res,:Mount        mount the disk, if there is one
        PUT   :rJ,rj
        POP   0,0
        PREFIX :

% System calls. We do something only when the low tetra of rXX is TRAP 0,Y,Z and Y<=10.
% Otherwise we return without changing rBB, as the magic does.
        PREFIX Syscall:
t       IS    $0
op      IS    $1                Y
h       IS    $2                Z (the file handle)
a0      IS    $3                the device's first argument
a1      IS    $4                the device's second argument
kind    IS    $5                how to get the arguments
rj      IS    $6                rJ is kept here, since we do PUSHJ inside
x       IS    $7                entry of the handle table
res     IS    $8                place for the results of subroutines
:Syscall GET   rj,:rJ
        GET   t,:rXX
        SLU   t,t,32
        SRU   t,t,32            t = low tetra of rXX
        SRU   op,t,16
        BNZ   op,Done           if the opcode or X is nonzero, it isn't TRAP 0,Y,Z
        SRU   op,t,8            op = Y
        AND   h,t,#ff           h = Z
        BZ    op,Stop
        CMP   t,op,:Exec
        BNZ   t,4F
        GET   res+1,:rBB
        PUSHJ res,:DoExec       if it returns, it has failed
        JMP   Ret
4H      CMP   t,op,:MaxOp
        BP    t,Done
% Get the arguments. The way to do it is in the table ArgKind:
%   0: no arguments
%   1: read the user's M[rBB] and M[rBB+8], and bring in the byte string that the first
%     of them points to
%   2: read them as in 1, and bring in the buffer [M[rBB], M[rBB]+M[rBB+8]) with write
%     permission
%   3: the same as 2, but with read permission
%   4: bring in the byte string that rBB points to
%   5: bring in the wyde string that rBB points to
%   6: pass the value of rBB as it is
        GETA  t,:ArgKind
        LDBU  kind,t,op
        SET   a0,0
        SET   a1,0
        BZ    kind,1F
        GET   a0,:rBB
        CMP   t,kind,4
        BNN   t,1F
        SET   res+1,a0          the user's argument block is read via UserPA
        INCL  res+1,8
        SETL  res+2,4
        PUSHJ res,:UserPA
        BN    res,Bad
        ORH   res,#8000
        LDO   a1,res,0          a1=M[rBB+8]
        SET   res+1,a0
        SETL  res+2,4
        PUSHJ res,:UserPA
        BN    res,Bad
        ORH   res,#8000
        LDO   a0,res,0          a0=M[rBB]
% If there's a disk, look at the handle table. FsOp takes care of Fopen and files; the
% HIO takes care of the console.
1H      GETA  t,:Mounted
        LDO   t,t,0
        BZ    t,Con
        SETH  x,#8000
        ORMH  x,#0006
        SETL  t,:HOff
        ADDU  x,x,t
        SLU   t,h,6
        ADDU  x,x,t             x=entry of handle h
        CMP   t,op,:Fopen
        BZ    t,Fs
        LDO   t,x,:HKIND
        CMP   t,t,1
        BZ    t,Con
Fs      SET   res+1,x
        SET   res+2,op
        SET   res+3,a0
        SET   res+4,a1
        PUSHJ res,:FsOp
        JMP   Ret
Con     BZ    kind,Call
        CMP   t,kind,6
        BZ    t,Call
        SET   res+1,a0
        CMP   t,kind,2
        BZ    t,Wbuf
        CMP   t,kind,3
        BZ    t,Rbuf
        SETL  res+2,1           a byte string
        CMP   t,kind,5
        BNZ   t,2F
        SETL  res+2,2           a wyde string
2H      PUSHJ res,:Scan
        JMP   3F
Wbuf    SET   res+2,a1
        SETL  res+3,2           p_w
        PUSHJ res,:Prefault
        JMP   3F
Rbuf    SET   res+2,a1
        SETL  res+3,4           p_r
        PUSHJ res,:Prefault
3H      BN    res,Bad
Call    SET   res+1,a0
        SET   res+2,a1
        SLU   t,op,8
        OR    res+3,t,h
        PUSHJ res,:Device
Ret     PUT   :rBB,res          RESUME 1 puts this into the user's $255
Done    PUT   :rJ,rj
        POP   0,0
Bad     NEG   t,0,1
        PUT   :rBB,t
        JMP   Done

% Stop: Halt. If Z=0, Exit finishes this process. If Z=1, a default trip handler (TRAP
% 1) has called us, so we print a trip warning. As with the magic, rBB is not changed.
Stop    BNZ   h,Warn
        JMP   :Exit             the exit code is the user's $255 when it halted, namely rBB
:Halt5  SYNC  5                 empty the write buffer
1H      SYNC  4
        JMP   1B
Warn    CMP   t,h,1
        BNZ   t,Done
        GET   t,:rWW
        SUBU  t,t,4             place of the handler for the trip
        CMPU  a0,t,#f0
        BNN   a0,Done
        SRU   res+1,t,4         the trip number
        GET   res+2,:rW
        SUBU  res+2,res+2,4     place where the trip occurred
        SETL  res+3,:TripWarn
        PUSHJ res,:Device
        JMP   Done
        PREFIX :

% StackOvf: The register stack overflow interrupt. When the register ring spills into a
% stack page without write permission (one that hasn't been brought in yet), the
% hardware writes to the continuation page of rC instead, at the same offset, and turns
% on bit #80 of rQ at the next interruptible instruction. The spilled place is just
% below rS. So we look at four pages, starting with the page that precedes the one
% containing rS-8 (the two pages above it are places where the kernel will spill or
% SAVE). To each one that is empty we give a frame, and copy the whole continuation page
% into it; then we clear the continuation page to zero again. The PUSHJ that enters this
% handler, and the calls inside it, might also spill into a page that hasn't been
% brought in and be written to the continuation page; that's why the upper two pages too
% are filled with the continuation page instead of zeros. If they get data that belongs
% to other pages, no harm is done, because memory above rS is never read before it is
% written. Such a spill causes one more stack overflow, but there are no pages to bring
% in by that time. We do a SYNC 6 whenever we write a PTE, because spills would keep
% going to the continuation page if a failed translation remained in the translation
% cache.
        PREFIX Ovf:
sp      IS    $0
v       IS    $1
t       IS    $2
e       IS    $3
fr      IS    $4
cp      IS    $5
sl      IS    $6
rj      IS    $7
res     IS    $8
:StackOvf GET rj,:rJ
        GET   sp,:rS
        SUBU  v,sp,8
        SETL  t,#1fff
        ANDN  v,v,t             the page containing rS-8
        SETL  t,#2000
        SUBU  v,v,t             starting with the page before it
        GETA  t,:ContPage
        LDO   cp,t,0
        SET   e,4
1H      SETH  t,#6000
        CMPU  t,v,t
        BN    t,2F              it's before the stack segment
        GET   res+1,:rV
        SET   res+2,v
        SETL  res+3,1
        PUSHJ res,:PteSlot
        BZ    res,2F
        SET   sl,res
        LDO   t,sl,0
        BNZ   t,2F              already present
        PUSHJ res,:AllocFrame
        SET   fr,res
        SET   res+1,cp
        SET   res+2,fr
        SET   res+3,0
        PUSHJ res,:CopyPage     transfer the spilled registers
        ANDNH fr,#8000
        GET   t,:rV
        SETL  res,#1ff8
        AND   t,t,res
        OR    fr,fr,t
        OR    fr,fr,6
        STO   fr,sl,0
        SYNC  6
2H      SETL  t,#2000
        ADDU  v,v,t
        SUB   e,e,1
        BP    e,1B
        SET   t,0
        SETL  e,#2000
4H      STCO  0,cp,t            clear the continuation page
        ADDU  t,t,8
        CMP   res,t,e
        BN    res,4B
        GET   t,:rQ
        ANDNL t,#80
        PUT   :rQ,t
        PUT   :rJ,rj
        POP   0,0
        PREFIX :

% PreSave(): Called whenever we enter the kernel. Everything that the kernel writes into
% the user's stack segment (by spilling or by SAVE), and everything that it reads back
% from there (when a POP inside the kernel fills registers that had been spilled), must
% be in pages that have been brought in. For the kernel runs with interrupts disabled; a
% SAVE that writes to an empty page could be quietly discarded, and a POP that reads
% from one would quietly read 0. So if a stack overflow is pending, or if the page
% containing rS+8KB is empty, we bring in the pages around rS with StackOvf. What was
% spilled by the PUSHJ at the entrance went to the continuation page, so StackOvf
% transfers that too.
PreSave GET   $0,rJ
        GET   $1,rQ
        AND   $1,$1,#80
        BNZ   $1,1F
        GET   $4,rV
        GET   $5,rS
        SETL  $1,#2000
        ADDU  $5,$5,$1
        SET   $6,0
        PUSHJ $3,PteSlot
        BZ    $3,1F
        LDO   $1,$3,0
        BNZ   $1,9F             there's plenty
1H      PUSHJ $3,StackOvf
9H      PUT   rJ,$0
        POP   0,0

% OvfCheck(): Called immediately after a SAVE, at places where we might switch to
% another process. Another interrupt or trap could have been caught after the register
% ring spilled into the continuation page but before bit #80 of rQ was turned on (that
% is, before the next interruptible instruction was committed); or the SAVE itself might
% have spilled. That bit comes on when an instruction of the kernel is committed, so we
% can see it here. Since there's only one continuation page, we handle it as belonging
% to the current process. The amount that SAVE writes is within the range that StackOvf
% brings in above rS.
OvfCheck GET  $0,rQ
        AND   $0,$0,#80
        BZ    $0,9F
        GET   $1,rJ
        PUSHJ $2,StackOvf
        PUT   rJ,$1
9H      POP   0,0

% Fault: A dynamic trap. If an r, w, or x protection fault occurred because the user
% touched an empty page, bring that page in. RESUME 1 will execute a load or store again
% (ropcode 0), and its virtual address is in rYY. In the case of an x fault while an
% instruction was being fetched, that instruction was changed to SWYM and committed; so
% we set rWW back to that instruction, to have it fetched again. All other interrupts
% are cleared, as in the primitive handlers.
        PREFIX Fault:
t       IS    $0
q       IS    $1
va      IS    $2
rj      IS    $3
res     IS    $4
:Fault  GET   rj,:rJ
        GET   q,:rQ
        SETMH t,#00e0           the r, w, x bits of rQ
        AND   t,q,t
        BZ    t,Other
        SRU   t,t,32
        AND   t,t,#20
        GET   va,:rYY
        BZ    t,1F
        GET   va,:rWW
        SUBU  va,va,4
        PUT   :rWW,va
1H      SET   res+1,va
        PUSHJ res,:PageIn
        BZ    res,2F
        BN    res,Kill          out of range
        SET   res+1,va
        PUSHJ res,:CowBreak     if already present, is it a copy-on-write page?
        BNZ   res,Kill          a genuine protection violation
2H      GET   q,:rQ
        SETMH t,#00e0
        ANDN  q,q,t
        PUT   :rQ,q
        SYNC  6                 don't let a failed translation remain in the cache
        PUT   :rJ,rj
        POP   0,0
Other   PUT   :rQ,0
        PUT   :rJ,rj
        POP   0,0
% A fault that we cannot serve. Report it on the standard error and finish this process.
% The devices consider a negative address to be a physical address.
Kill    GETA  res+1,:KillMsg
        SET   res+2,0
        SETL  res+3,:Fputs<<8|:StdErr
        PUSHJ res,:Device
        NEG   t,0,1
        PUT   :rBB,t
        JMP   :Exit             finish this process with -1
        PREFIX :

% PageIn(va): Bring in the page of the current process that contains va. We take a free
% frame, copy the same page of the program image into it (physical address i<<32+p<<13,
% if it is page p of segment i), and write the PTE; but if the process has done an Exec,
% or if the page is beyond the image, the frame is filled with zeros. PteSlot finds the
% place for the PTE, making the missing intermediate tables. The text segment is rwx,
% the others are rw- (as in the skeleton page table). The value returned is 0 if the
% page was brought in, 1 if it was already present, -1 if it's out of range.
        PREFIX PageIn:
seg     IS    $1
pg      IS    $2
pte     IS    $3
t       IS    $4
rv      IS    $5
rj      IS    $6
frame   IS    $7
res     IS    $8
:PageIn GET   rj,:rJ
        BN    $0,9F             a user's address must be nonnegative
        GET   rv,:rV
        SET   res+1,rv
        SET   res+2,$0
        SETL  res+3,1
        PUSHJ res,:PteSlot
        BZ    res,9F            at most 2^30 pages per segment
        SET   pte,res
        LDO   t,pte,0
        BNZ   t,8F
        SRU   seg,$0,61
        ANDNH $0,#e000
        SRU   pg,$0,:PageS
        PUSHJ res,:AllocFrame
        SET   frame,res
        GETA  t,:Cur
        LDO   t,t,0
        SLU   t,t,:PShift
        GETA  res+1,:Procs
        ADDU  t,t,res+1
        LDO   t,t,:BACK
        SETH  res+1,#8000
        BZ    t,1F
        SRU   t,pg,19
        BNZ   t,1F              at most 2^32 bytes of image per segment
        SLU   t,seg,32
        OR    res+1,res+1,t
        SLU   t,pg,:PageS
        OR    res+1,res+1,t     the same page within the image
        JMP   3F
1H      ORMH  res+1,#0006
        ORML  res+1,#0001       the page that is always zero
3H      SET   res+2,frame
        ZSZ   res+3,seg,1       is it the text segment?
        PUSHJ res,:CopyPage
        ANDNH frame,#8000       the physical address
        SETL  t,#1ff8
        AND   t,rv,t
        OR    frame,frame,t     the address space number
        SET   t,6               rw-
        BNZ   seg,2F
        SET   t,7               rwx
2H      OR    frame,frame,t
        STO   frame,pte,0
        PUT   :rJ,rj
        SET   $0,0
        POP   1,0
8H      PUT   :rJ,rj
        SET   $0,1
        POP   1,0
9H      PUT   :rJ,rj
        NEG   $0,0,1
        POP   1,0
        PREFIX :

% PteSlot(rv,va,alloc): The place (kernel address) of the PTE for virtual address va, in
% the address space whose rV is rv. The level d table of segment i is page 3i+d from the
% root. If the page number is 1024 or more, we go down from the table of level 1 or 2 by
% following PTPs. When an intermediate table is missing, we make it only if alloc is
% nonzero; otherwise the result is 0. The result is 0 also if the page number is 2^30 or
% more. When we make a table, we put a mark into entry 0 of the level 1 table. Page
% numbers 0..1023 are handled by level 0, so neither the hardware nor Translate nor the
% devices ever read that entry. If a segment has no mark, Walk skips its levels 1 and 2.
        PREFIX Slot:
rv      IS    $0
va      IS    $1
alloc   IS    $2
seg     IS    $3
pg      IS    $4
base    IS    $5
t       IS    $6
n3      IS    $7
d       IS    $8
rj      IS    $9
res     IS    $10
:PteSlot BN   va,Zero
        SRU   seg,va,61
        ANDNH va,#e000
        SRU   pg,va,:PageS
        SLU   base,rv,24
        SRU   base,base,37
        SLU   base,base,13
        ORH   base,#8000        the root
        SLU   t,seg,1
        ADD   t,t,seg
        SLU   t,t,:PageS
        ADDU  base,base,t       the segment's level 0 table
        SETL  t,#1ff8
        AND   n3,rv,t           the address space number (n<<3)
        SRU   d,pg,10
        BNZ   d,1F
        8ADDU $0,pg,base        level 0
        POP   1,0
1H      GET   rj,:rJ
        BZ    alloc,4F
        SETL  t,#2000
        ADDU  t,base,t
        STCO  1,t,0             mark that this segment uses PTPs (entry 0 of the level 1 table)
4H      SRU   t,pg,20
        BNZ   t,2F
        SETL  t,#2000
        ADDU  base,base,t       the level 1 table
        SRU   t,pg,10           a1
        8ADDU res+1,t,base
        SET   res+2,alloc
        SET   res+3,n3
        PUSHJ res,:Follow
        JMP   3F
2H      SRU   t,pg,30
        BNZ   t,Fail
        SETL  t,#4000
        ADDU  base,base,t       the level 2 table
        SRU   t,pg,20           a2
        8ADDU res+1,t,base
        SET   res+2,alloc
        SET   res+3,n3
        PUSHJ res,:Follow
        BZ    res,Fail
        SRU   t,pg,10
        SETL  d,#3ff
        AND   t,t,d             a1
        8ADDU res+1,t,res
        SET   res+2,alloc
        SET   res+3,n3
        PUSHJ res,:Follow
3H      BZ    res,Fail
        SETL  d,#3ff
        AND   t,pg,d            a0
        8ADDU $0,t,res
        PUT   :rJ,rj
        POP   1,0
Fail    PUT   :rJ,rj
Zero    SET   $0,0
        POP   1,0
        PREFIX :

% Follow(pslot,alloc,n3): The kernel address of the next table, pointed to by the PTP in
% pslot. If there's no PTP, then only if alloc is nonzero do we take a frame filled with
% zeros as the table, and write the PTP. A PTP consists of a sign bit, the physical
% address of a table, and the address space number. The kernel address of a frame
% already has the sign bit, so we need only add n<<3 to it.
Follow  LDO   $3,$0,0
        BZ    $3,1F
        SETL  $4,#1fff
        ANDN  $0,$3,$4
        POP   1,0
1H      BZ    $1,9F
        GET   $5,rJ
        PUSHJ $6,AllocFrame
        PUT   rJ,$5
        SET   $7,0
        SETL  $8,#2000
2H      STCO  0,$6,$7
        ADDU  $7,$7,8
        CMP   $9,$7,$8
        BN    $9,2B
        OR    $3,$6,$2
        STO   $3,$0,0
        SET   $0,$6
        POP   1,0
9H      SET   $0,0
        POP   1,0

% Walk(rv,cb,arg,nseg,free): Call cb(slot,virtual address,arg) with PUSHGO for every PTE
% in segments 0..nseg-1 of the address space whose rV is rv. If free is nonzero, the
% frames of the intermediate tables that PTPs point to are also given back, after we
% have scanned them, and those PTPs are erased. Entry 0 isn't used in the tables of
% levels 1 and 2 (page numbers 0..1023 are in level 0).
        PREFIX Walk:
rv      IS    $0
cb      IS    $1
arg     IS    $2
nseg    IS    $3
free    IS    $4
seg     IS    $5
base    IS    $6
i       IS    $7
j       IS    $8
k       IS    $9
e       IS    $10               place of the PTP in the upper table
ps      IS    $11               place of the PTP in the middle table
c       IS    $12               a table of PTEs
c2      IS    $13               the middle table
vb      IS    $14               virtual address of the segment
t       IS    $15
sl      IS    $16               place of the PTE
rj      IS    $17
res     IS    $18
:Walk   GET   rj,:rJ
        SET   seg,0
Seg     CMP   t,seg,nseg
        BNN   t,Done
        SLU   vb,seg,61
        SLU   base,rv,24
        SRU   base,base,37
        SLU   base,base,13
        ORH   base,#8000        the root
        SLU   t,seg,1
        ADD   t,t,seg
        SLU   t,t,:PageS
        ADDU  base,base,t       this segment's level 0 table (page 3i from the root)
% Level 0
        SET   i,0
L0      8ADDU sl,i,base
        LDO   t,sl,0
        BZ    t,L0n
        SET   res+1,sl
        SLU   res+2,i,:PageS
        OR    res+2,res+2,vb
        SET   res+3,arg
        PUSHGO res,cb,0
L0n     ADD   i,i,1
        SETL  t,1024
        CMP   t,i,t
        BN    t,L0
        SETL  t,#2000
        ADDU  t,base,t
        LDO   t,t,0
        BZ    t,NextS           this segment doesn't use PTPs
% Level 1: page numbers a1 a0
        SET   i,1
L1      SETL  t,#2000
        ADDU  e,base,t
        8ADDU e,i,e
        LDO   c,e,0
        BZ    c,L1n
        SETL  t,#1fff
        ANDN  c,c,t
        SET   j,0
L1a     8ADDU sl,j,c
        LDO   t,sl,0
        BZ    t,L1b
        SET   res+1,sl
        SLU   res+2,i,10
        OR    res+2,res+2,j
        SLU   res+2,res+2,:PageS
        OR    res+2,res+2,vb
        SET   res+3,arg
        PUSHGO res,cb,0
L1b     ADD   j,j,1
        SETL  t,1024
        CMP   t,j,t
        BN    t,L1a
        BZ    free,L1n
        SET   res+1,c
        PUSHJ res,:DecRef
        STCO  0,e,0
L1n     ADD   i,i,1
        SETL  t,1024
        CMP   t,i,t
        BN    t,L1
% Level 2: page numbers a2 a1 a0
        SET   i,1
L2      SETL  t,#4000
        ADDU  e,base,t
        8ADDU e,i,e
        LDO   c2,e,0
        BZ    c2,L2n
        SETL  t,#1fff
        ANDN  c2,c2,t
        SET   j,0
L2a     8ADDU ps,j,c2
        LDO   c,ps,0
        BZ    c,L2d
        SETL  t,#1fff
        ANDN  c,c,t
        SET   k,0
L2b     8ADDU sl,k,c
        LDO   t,sl,0
        BZ    t,L2c
        SET   res+1,sl
        SLU   res+2,i,10
        OR    res+2,res+2,j
        SLU   res+2,res+2,10
        OR    res+2,res+2,k
        SLU   res+2,res+2,:PageS
        OR    res+2,res+2,vb
        SET   res+3,arg
        PUSHGO res,cb,0
L2c     ADD   k,k,1
        SETL  t,1024
        CMP   t,k,t
        BN    t,L2b
        BZ    free,L2d
        SET   res+1,c
        PUSHJ res,:DecRef
        STCO  0,ps,0
L2d     ADD   j,j,1
        SETL  t,1024
        CMP   t,j,t
        BN    t,L2a
        BZ    free,L2n
        SET   res+1,c2
        PUSHJ res,:DecRef
        STCO  0,e,0
L2n     ADD   i,i,1
        SETL  t,1024
        CMP   t,i,t
        BN    t,L2
        BZ    free,NextS
        SETL  t,#2000
        ADDU  t,base,t
        STCO  0,t,0             erase the mark
NextS   ADD   seg,seg,1
        JMP   Seg
Done    PUT   :rJ,rj
        POP   0,0
        PREFIX :

% Callbacks for Walk. All of them receive (slot,virtual address,arg).
%
% FreeCb: Erase the PTE and release our reference to its frame.
FreeCb  LDO   $3,$0,0
        STCO  0,$0,0
        SETL  $4,#1fff
        ANDN  $6,$3,$4
        ANDNH $6,#ffff
        ORH   $6,#8000
        GET   $4,rJ
        PUSHJ $5,DecRef
        PUT   rJ,$4
        POP   0,0
% SyncCb: Push that frame down to memory with SYNCD (see CopyPage).
SyncCb  LDO   $3,$0,0
        SETL  $4,#1fff
        ANDN  $3,$3,$4
        ANDNH $3,#ffff
        ORH   $3,#8000
        SET   $4,0
        SETL  $5,#2000
1H      SYNCD #ff,$3,$4
        INCL  $4,#100
        CMP   $6,$4,$5
        BN    $6,1B
        POP   0,0

% Frame management. The next new frame (FMTop) and the head of the free list (FMFree)
% are at kernel memory #8000000600018000, and there's a reference count byte for every
% frame from #8000000600020000 on. The free frames are linked in a list: The first
% octabyte of each one contains the next free frame.
%
% AllocFrame(): Take a frame, set its reference count to 1, and return its kernel
% address.
AllocFrame GET $2,rJ
        SETH  $1,#8000
        ORMH  $1,#0006
        ORML  $1,#0001
        ORL   $1,#8000          FMTop, FMFree
        LDO   $0,$1,8
        BZ    $0,1F
        LDO   $3,$0,0
        STO   $3,$1,8           take it from the free list
        JMP   2F
1H      LDO   $0,$1,0
        SETL  $3,#2000
        ADDU  $3,$0,$3
        STO   $3,$1,0           take a new one
2H      SET   $4,$0
        PUSHJ $3,RefCnt
        SETL  $4,1
        STB   $4,$3,0
        PUT   rJ,$2
        POP   1,0

% RefCnt(f): The kernel address of the reference count byte for frame f (a kernel
% address).
RefCnt  ANDNH $0,#8000
        SETL  $1,8
        SLU   $1,$1,32
        SUBU  $0,$0,$1
        SRU   $0,$0,13          the frame number
        SETH  $1,#8000
        ORMH  $1,#0006
        ORML  $1,#0002
        ADDU  $0,$0,$1
        POP   1,0

% IncRef(f), DecRef(f): Increase or decrease a reference count by one. If it becomes 0,
% the frame goes to the free list.
IncRef  GET   $1,rJ
        SET   $3,$0
        PUSHJ $2,RefCnt
        PUT   rJ,$1
        LDBU  $3,$2,0
        ADD   $3,$3,1
        STB   $3,$2,0
        POP   0,0
DecRef  GET   $1,rJ
        SET   $3,$0
        PUSHJ $2,RefCnt
        PUT   rJ,$1
        LDBU  $3,$2,0
        SUB   $3,$3,1
        STB   $3,$2,0
        BP    $3,9F
        SETH  $4,#8000
        ORMH  $4,#0006
        ORML  $4,#0001
        ORL   $4,#8000
        LDO   $5,$4,8
        STO   $5,$0,0
        STO   $0,$4,8           it becomes the head of the free list
9H      POP   0,0

% FreeSpace(): Make the page tables of the current process empty, releasing the
% references to its frames and intermediate tables. Then remove the old translations
% from the translation caches.
FreeSpace GET $0,rJ
        GET   $2,rV
        GETA  $3,FreeCb
        SET   $4,0
        SETL  $5,4
        SETL  $6,1
        PUSHJ $1,Walk
        SYNC  6
        PUT   rJ,$0
        POP   0,0

% CowBreak(va): Make the copy-on-write page that contains va, in the current process,
% writable. If nobody else uses that frame, we just restore the write permission; if it
% is shared, we copy it into a new frame and use that one instead. The result is -1 if
% the page has no COW mark (a genuine protection violation).
        PREFIX Cow:
va      IS    $0
seg     IS    $1
pg      IS    $2
pte     IS    $3
t       IS    $4
old     IS    $5
e       IS    $6
rj      IS    $7
nf      IS    $8
res     IS    $9
:CowBreak GET  rj,:rJ
        SRU   seg,va,61
        GET   res+1,:rV
        SET   res+2,va
        SET   res+3,0
        PUSHJ res,:PteSlot
        BZ    res,9F
        SET   pte,res           pte=address of the PTE
        LDO   e,pte,0
        SRU   t,e,48
        AND   t,t,1
        BZ    t,9F              not a copy-on-write page
        SETL  t,#1fff
        ANDN  old,e,t
        ANDNH old,#ffff
        ORH   old,#8000         the present frame
        SET   res+1,old
        PUSHJ res,:RefCnt
        LDBU  t,res,0
        CMP   t,t,1
        BZ    t,1F              nobody else uses it
        PUSHJ res,:AllocFrame
        SET   nf,res
        SET   res+1,old
        SET   res+2,nf
        ZSZ   res+3,seg,1       is it the text segment?
        PUSHJ res,:CopyPage
        SET   res+1,old
        PUSHJ res,:DecRef
        SETL  t,#1fff
        AND   e,e,t             keep only the address space number and the protection bits
        ANDNH nf,#8000
        OR    e,e,nf
1H      OR    e,e,2             write permission
        ANDNH e,:COW
        STO   e,pte,0
        SYNC  6
        PUT   :rJ,rj
        SET   $0,0
        POP   1,0
9H      PUT   :rJ,rj
        NEG   $0,0,1
        POP   1,0
        PREFIX :

% CopyPage(src,dst,text): Copy the page at kernel address src to dst. If text is
% nonzero, the page will be used as instructions. What we've copied might still be only
% in the D-cache, and the I-cache is filled from memory; so we push the page down to
% memory, and out of the caches, with SYNCD at a negative address.
CopyPage SET   $3,0
        SETL  $4,#2000
1H      LDO   $5,$0,$3
        STO   $5,$1,$3
        ADDU  $3,$3,8
        CMP   $5,$3,$4
        BN    $5,1B
        BZ    $2,9F
        SET   $3,0
2H      SYNCD #ff,$1,$3
        INCL  $3,#100
        CMP   $5,$3,$4
        BN    $5,2B
9H      POP   0,0

% UserPA(va,need): Convert the user's virtual address va to a physical address. If the
% page is absent, bring it in and convert again. If we want to write and it is a
% copy-on-write page, copy it first. The result is -1 if the protection bits lack need,
% or if the page cannot be brought in.
        PREFIX UserPA:
need    IS    $1
rj      IS    $2
res     IS    $3
:UserPA GET   rj,:rJ
        SET   res+1,$0
        SET   res+2,need
        PUSHJ res,:Translate
        BNN   res,9F
        SET   res+1,$0
        PUSHJ res,:PageIn
        BN    res,8F
        BZ    res,7F
        AND   res,need,2        already present; if we want to write, it might be a copy-on-write page
        BZ    res,8F
        SET   res+1,$0
        PUSHJ res,:CowBreak
        BNZ   res,8F
7H      SET   res+1,$0
        SET   res+2,need
        PUSHJ res,:Translate
        JMP   9F
8H      NEG   res,0,1
9H      PUT   :rJ,rj
        SET   $0,res
        POP   1,0
        PREFIX :

% Prefault(va,len,need): Bring in all pages that [va,va+len) touches. The result is 0 or
% -1.
        PREFIX Prefault:
len     IS    $1
need    IS    $2
last    IS    $3
m       IS    $4
rj      IS    $5
res     IS    $6
:Prefault GET   rj,:rJ
        SET   res,0
        BZ    len,9F
        ADDU  last,$0,len
        SUBU  last,last,1
        SETL  m,#1fff
        ANDN  last,last,m       the last page
1H      SET   res+1,$0
        SET   res+2,need
        PUSHJ res,:UserPA
        BN    res,9F
        ANDN  $0,$0,m
        INCL  $0,#2000          the next page
        CMPU  res,$0,last
        BNP   res,1B
        SET   res,0
9H      PUT   :rJ,rj
        SET   $0,res
        POP   1,0
        PREFIX :

% Scan(va,w): Bring in the pages that a string of width w (1 for bytes, 2 for wydes)
% touches, until the string ends. The result is 0 or -1.
        PREFIX Scan:
w       IS    $1
p       IS    $2
c       IS    $3
m       IS    $4
rj      IS    $5
res     IS    $6
:Scan   GET   rj,:rJ
        SETL  m,#1fff
1H      SET   res+1,$0
        SETL  res+2,4
        PUSHJ res,:UserPA
        BN    res,9F
        ORH   res,#8000
        SET   p,res
2H      LDBU  c,p,0
        CMP   res,w,1
        BZ    res,3F
        LDWU  c,p,0
3H      BZ    c,8F
        ADDU  $0,$0,w
        ADDU  p,p,w
        AND   res,$0,m
        BNZ   res,2B            still in the same page
        JMP   1B
8H      SET   res,0
9H      PUT   :rJ,rj
        SET   $0,res
        POP   1,0
        PREFIX :

% Context switching. Tick (the timer) and DoFork (Fork) come here directly from the
% entrance. At that time rJ and the local registers are the user's, the user's $255 is
% in rBB, and the information for resuming is in rWW..rZZ. SAVE $255,0 saves everything
% else in the register stack of this process (the stack segment), and returns the
% address of the context in $255. After that the register stack is empty, so the kernel
% can use local registers as it likes, and it can call subroutines; but it must not POP
% below that point. Resume changes to the rV of another process and restores its
% information for resuming; then it restores its context with UNSAVE and goes there with
% RESUME 1.
        PREFIX Sched:
t       IS    $0
e       IS    $1
c       IS    $2
cp      IS    $3
u       IS    $4
res     IS    $5
:Tick   SAVE  $255,0
        PUSHJ res,:OvfCheck
        GET   t,:rQ
        ANDN  t,t,#40
        PUT   :rQ,t             clear the interval interrupt
        SETL  t,:Quantum
        PUT   :rI,t             the next slice
        SET   res+1,$255
        PUSHJ res,:Store
        PUSHJ res,:Next
        SET   t,res
        JMP   :Resume

% DiskTick: The interrupt that says the disk has finished a command. Clear the bit of
% rQ, awaken the processes that were waiting for the disk, and switch to one of them
% immediately (Next begins its search just after the current process). An awakened
% process usually computes a little, requests its next block, and goes to sleep again;
% so the disk would be idle if we made it wait until the next tick. If nobody needs to
% be awakened, Next gives the current process.
:DiskTick SAVE $255,0
        PUSHJ res,:OvfCheck
        GET   t,:rQ
        ANDNL t,:DiskBit
        PUT   :rQ,t
        SET   res+1,$255
        PUSHJ res,:Store
        SETL  res+1,1
        PUSHJ res,:Wakeup
        PUSHJ res,:Next
        SET   t,res
        JMP   :Resume

% DoFork: Save the context of the current process, and make a child in a free slot. The
% child has the same context address and the same information for resuming as its
% parent; CopySpace makes its address space. The stack segment is really copied there,
% so the child has the same context at the same address in its own stack segment. The
% parent's rBB is the child's pid, and the child's rBB is 0. If there's no free slot,
% the parent gets -1.
:DoFork SAVE  $255,0
        PUSHJ res,:OvfCheck
        SET   res+1,$255
        PUSHJ res,:Store        the state of the parent
        GETA  t,:Cur
        LDO   t,t,0
        SLU   e,t,:PShift
        GETA  u,:Procs
        ADDU  e,e,u             e=entry of the parent
        SET   cp,0
1H      ADD   cp,cp,1
        CMP   t,cp,:NProc
        BNN   t,Full
        SLU   c,cp,:PShift
        ADDU  c,c,u             c=entry of a candidate for the child
        LDO   t,c,:ST
        BNZ   t,1B
        SETL  t,1
        STO   t,c,:ST
        SETH  t,#369C
        ORMH  t,#0D07
        SLU   u,cp,17
        ADDU  t,t,u
        ADD   u,cp,1
        SLU   u,u,3
        ADDU  t,t,u             t=rV of the child
        STO   t,c,:RVO
        LDO   t,e,:CTX
        STO   t,c,:CTX
        LDO   t,e,:WWO
        STO   t,c,:WWO
        LDO   t,e,:XXO
        STO   t,c,:XXO
        LDO   t,e,:YYO
        STO   t,c,:YYO
        LDO   t,e,:ZZO
        STO   t,c,:ZZO
        STCO  0,c,:BBO          0 for the child
        STO   cp,e,:BBO         the child's pid for the parent
        GETA  u,:Cur
        LDO   u,u,0
        STO   u,c,:PAR
        LDO   u,e,:BACK
        STO   u,c,:BACK         the backing is the same as the parent's
        GETA  u,:NReady
        LDO   t,u,0
        ADD   t,t,1
        STO   t,u,0
        LDO   res+1,e,:RVO
        LDO   res+2,c,:RVO
        PUSHJ res,:CopySpace
        SYNC  6                 remove translations of an old process that used the same address space number
        SETL  t,:Quantum
        PUT   :rI,t             start the timer
        JMP   2F
Full    NEG   t,0,1
        STO   t,e,:BBO
2H      GETA  t,:Cur
        LDO   t,t,0
        JMP   :Resume           return to the parent

% Resume(pid=$0): Discard the register stack and switch to process pid. After changing
% rV we don't call any subroutines, because registers would be spilled into the new
% address space. If that process went to sleep in the kernel (that is, if KPC is
% nonzero), we return to the kernel instead of doing RESUME. We write the return address
% into the place for $255 in the SAVEd context (104 bytes below the top); then UNSAVE
% puts it into $255, and we can go there with GO. The original $255 is kept in S255, and
% Sleep restores it.
:Resume GETA  u,:Cur
        STO   t,u,0
        SLU   e,t,:PShift
        GETA  u,:Procs
        ADDU  e,e,u
        LDO   t,e,:RVO
        PUT   :rV,t
        SETH  u,:HIO
        STO   t,u,:RV           the device sees the same address space
        LDO   t,e,:BBO
        PUT   :rBB,t
        LDO   t,e,:WWO
        PUT   :rWW,t
        LDO   t,e,:XXO
        PUT   :rXX,t
        LDO   t,e,:YYO
        PUT   :rYY,t
        LDO   t,e,:ZZO
        PUT   :rZZ,t
        LDO   $255,e,:CTX
        LDO   t,e,:KPC
        BZ    t,1F
        STCO  0,e,:KPC          it went to sleep in the kernel
        SUBU  u,$255,104        place of $255 in the SAVEd context
        LDO   c,u,0
        STO   c,e,:S255
        STO   t,u,0             make UNSAVE put the return address into $255
        UNSAVE $255
        GO    $255,$255,0       return to Sleep
1H      UNSAVE $255
        NEG   $255,0,1
        RESUME 1
        PREFIX :

% DoWait: Wait. After saving the context, scan the children of this process. If there's
% a zombie, reap it and return its pid. If there are only living children, go to sleep
% (state 3) and switch to another process; Exit will awaken us when a child finishes. If
% there are no children at all, the result is -1.
        PREFIX Wait:
x       IS    $0
e       IS    $1
p       IS    $2
q       IS    $3
t       IS    $4
base    IS    $5
alive   IS    $6
res     IS    $7
:DoWait SAVE  $255,0
        PUSHJ res,:OvfCheck
        SET   res+1,$255
        PUSHJ res,:Store
        GETA  t,:Cur
        LDO   x,t,0
        GETA  base,:Procs
        SLU   e,x,:PShift
        ADDU  e,e,base          e=entry of this process
        SET   alive,0
        SET   p,0
1H      SLU   q,p,:PShift
        ADDU  q,q,base
        LDO   t,q,:ST
        BZ    t,2F              the parent field of a free slot is obsolete
        LDO   t,q,:PAR
        CMP   t,t,x
        BNZ   t,2F
        LDO   t,q,:ST
        CMP   t,t,2
        BZ    t,Reap
        SETL  alive,1
2H      ADD   p,p,1
        CMP   t,p,:NProc
        BN    t,1B
        NEG   t,0,1
        BZ    alive,3F          there are no children
        SETL  t,3
        STO   t,e,:ST           go to sleep
        GETA  t,:NReady
        LDO   q,t,0
        SUB   q,q,1
        STO   q,t,0
        PUSHJ res,:Next
        SET   $0,res
        JMP   :Resume
Reap    STCO  0,q,:ST           reap the zombie
        SET   t,p
3H      STO   t,e,:BBO
        SET   $0,x
        JMP   :Resume
        PREFIX :

% Exit: Finish the current process. The exit code is in rBB (the user's $255). The
% register stack is discarded. The children of this process become orphans (and its
% zombies are reaped). If the parent is asleep in Wait, we awaken it, giving it this
% pid; if the parent is alive but not waiting, we remain as a zombie until the parent
% does a Wait. Then the frames of this process are given back. Registers that are
% spilled after that might vanish, so the next pid is put into memory and read back from
% there.
%
% If no more processes are alive, we synchronize the disk and stop the machine (the exit
% code of mmmix -s is the $255 of this process).
        PREFIX Exit:
x       IS    $0
e       IS    $1
p       IS    $2
q       IS    $3
t       IS    $4
base    IS    $5
u       IS    $6
res     IS    $7
:Exit   GETA  t,:Cur
        LDO   x,t,0
        GETA  base,:Procs
        SLU   e,x,:PShift
        ADDU  e,e,base          e=entry of this process
        GETA  t,:NReady
        LDO   u,t,0
        SUB   u,u,1
        STO   u,t,0
        SET   p,0
1H      SLU   q,p,:PShift
        ADDU  q,q,base
        LDO   t,q,:PAR
        CMP   t,t,x
        BNZ   t,2F
        NEG   t,0,1
        STO   t,q,:PAR          it becomes an orphan
        LDO   t,q,:ST
        CMP   t,t,2
        BNZ   t,2F
        STCO  0,q,:ST           reap a zombie
2H      ADD   p,p,1
        CMP   t,p,:NProc
        BN    t,1B
        STCO  0,e,:ST
        LDO   p,e,:PAR
        BN    p,4F              there's no parent
        SLU   q,p,:PShift
        ADDU  q,q,base          q=entry of the parent
        LDO   t,q,:ST
        CMP   u,t,3
        BZ    u,3F
        BZ    t,4F
        CMP   u,t,2
        BZ    u,4F              there's no parent, or it is a zombie
        SETL  t,2
        STO   t,e,:ST           remain as a zombie until the parent reaps us
        JMP   4F
3H      SETL  t,1
        STO   t,q,:ST           awaken the parent
        STO   x,q,:BBO          the value to be returned by the parent's Wait
        GETA  t,:NReady
        LDO   u,t,0
        ADD   u,u,1
        STO   u,t,0
4H      SET   p,0               are any processes still alive (1, 3, 4)?
5H      SLU   q,p,:PShift
        ADDU  q,q,base
        LDO   t,q,:ST
        CMP   u,t,1
        BZ    u,6F
        CMP   u,t,3
        BZ    u,6F
        CMP   u,t,4
        BZ    u,6F
        ADD   p,p,1
        CMP   t,p,:NProc
        BN    t,5B
        JMP   Stop
6H      PUSHJ res,:Next
        GETA  t,:ExitNext
        STO   res,t,0
        PUSHJ res,:FreeSpace    give back the frames of this process
        GETA  t,:ExitNext       don't trust the registers from now on
        LDO   $0,t,0
        JMP   :Resume
Stop    PUSHJ res,:SyncFS       synchronize the disk (there's nothing to do if there is no disk)
        GET   $255,:rBB
        JMP   :Halt5
        PREFIX :

% Store(ctx): Record the context address, rBB, and rWW..rZZ in the entry of the current
% process.
Store   GETA  $1,Cur
        LDO   $1,$1,0
        SLU   $1,$1,PShift
        GETA  $2,Procs
        ADDU  $1,$1,$2
        STO   $0,$1,CTX
        GET   $2,rBB
        STO   $2,$1,BBO
        GET   $2,rWW
        STO   $2,$1,WWO
        GET   $2,rXX
        STO   $2,$1,XXO
        GET   $2,rYY
        STO   $2,$1,YYO
        GET   $2,rZZ
        STO   $2,$1,ZZO
        POP   0,0

% Next(): The pid of a process that is ready (in state 1), found by going around from
% the one just after the current process. If there isn't any, they're all asleep waiting
% for the disk; so the kernel idles, watching the disk bit of rQ itself, and then
% awakens them. (The kernel runs with interrupts disabled, but the bits of rQ still come
% on.)
Next    GETA  $1,Cur
        LDO   $0,$1,0
        GETA  $2,Procs
        SET   $3,NProc
1H      ADD   $0,$0,1
        AND   $0,$0,NProc-1
        SLU   $1,$0,PShift
        LDO   $1,$2,$1
        CMP   $1,$1,1
        BZ    $1,9F
        SUB   $3,$3,1
        BP    $3,1B
        GET   $4,rJ             no process is ready
2H      GET   $1,rQ
        SRU   $1,$1,8
        AND   $1,$1,1
        BZ    $1,2B             wait for the disk interrupt directly in rQ
        GET   $1,rQ
        ANDNL $1,DiskBit
        PUT   rQ,$1
        SETL  $6,1
        PUSHJ $5,Wakeup
        PUT   rJ,$4
        SET   $3,NProc
        JMP   1B
9H      POP   1,0

% CopySpace(prv,crv): Put the pages that are present in the address space whose rV is
% prv into the same places of the address space whose rV is crv. Walk calls CopyCb for
% every PTE of the parent. PteSlot finds the place for the child's PTE, making the
% missing intermediate tables. The pages of the stack segment are copied into new
% frames; we cannot turn off their write permission, because the kernel writes there by
% SAVE with interrupts disabled. The frames of the other pages are shared, and if such a
% page was writable we turn off the write permission, and set the COW mark, in both
% parent and child. The child's tables are empty (Exit made them empty when a previous
% process with the same pid finished).
CopySpace GET $2,rJ
        SET   $4,$0
        GETA  $5,CopyCb
        SET   $6,$1
        SETL  $7,4
        SET   $8,0
        PUSHJ $3,Walk
        PUT   rJ,$2
        POP   0,0

        PREFIX Copy:
sl      IS    $0                place of the parent's PTE
va      IS    $1
crv     IS    $2
cs      IS    $3                place of the child's PTE
pte     IS    $4
t       IS    $5
cn      IS    $6
fr      IS    $7
rj      IS    $8
res     IS    $9
:CopyCb GET   rj,:rJ
        SET   res+1,crv
        SET   res+2,va
        SETL  res+3,1
        PUSHJ res,:PteSlot
        SET   cs,res
        SETL  t,#1ff8
        AND   cn,crv,t          the child's address space number (n<<3)
        LDO   pte,sl,0
        SRU   t,va,61
        CMP   t,t,3
        BZ    t,Copy            the stack segment is copied immediately
        AND   t,pte,2
        BZ    t,Share
        ANDN  pte,pte,2         turn off the write permission
        ORH   pte,:COW          and say that it's copy-on-write
        STO   pte,sl,0          the same for the parent
Share   SETL  t,#1fff
        ANDN  res+1,pte,t
        ANDNH res+1,#ffff
        ORH   res+1,#8000
        PUSHJ res,:IncRef       share the frame
        SETL  t,#1ff8
        ANDN  fr,pte,t
        OR    fr,fr,cn          with only the address space number changed to the child's
        STO   fr,cs,0
        PUT   :rJ,rj
        POP   0,0
Copy    PUSHJ res,:AllocFrame
        SET   fr,res
        SETL  t,#1fff
        ANDN  res+1,pte,t
        ANDNH res+1,#ffff
        ORH   res+1,#8000       the parent's frame
        SET   res+2,fr
        SET   res+3,0
        PUSHJ res,:CopyPage
        ANDNH fr,#8000
        OR    fr,fr,cn
        AND   t,pte,7
        OR    fr,fr,t
        STO   fr,cs,0
        PUT   :rJ,rj
        POP   0,0
        PREFIX :

% ---- The file system ----
%
% If a disk is attached (Mounted), the kernel deals with files itself. Each entry of the
% handle table contains a kind (0: closed, 1: console, 2: file), the same mode code as
% in mmixio (1: read, 2: write, 4: seek, 8: read and write), the number of the directory
% entry, the position, and also the block that contains the position, with the number of
% that block within the file. Console handles go to the HIO; files are handled by FsOp.
% The return values and errors agree exactly with those of mmixio (mmixio.gw).
%
% FsOp(H,op,a0,a1): Perform operation op on the handle entry H. The arguments are just
% as Syscall obtained them.
        PREFIX Fs:
H       IS    $0
op      IS    $1
a0      IS    $2
a1      IS    $3
rj      IS    $4
mode    IS    $5
n       IS    $6
k       IS    $7
c       IS    $8
t       IS    $9
o       IS    $10
s       IS    $11
eof     IS    $12
ln      IS    $13               kernel address of the line buffer
res     IS    $14
:FsOp   GET   rj,:rJ
        PUSHJ res,:FsLock
        NEG   t,0,1
        GETA  res,:URTag        empty the caches of user pages
        STO   t,res,0
        GETA  res,:UWTag
        STO   t,res,0
        SETH  ln,#8000
        ORMH  ln,#0006
        SETL  t,:LineOff
        ADDU  ln,ln,t
        LDO   mode,H,:HMODE
        CMP   t,op,:Fopen
        BZ    t,Open
        CMP   t,op,:Fclose
        BZ    t,Close
        CMP   t,op,:Fread
        BZ    t,Read
        CMP   t,op,:Fgets
        BZ    t,Gets
        CMP   t,op,:Fgetws
        BZ    t,Getws
        CMP   t,op,:Fwrite
        BZ    t,Write
        CMP   t,op,:Fputs
        BZ    t,Puts
        CMP   t,op,:Fputws
        BZ    t,Putws
        CMP   t,op,:Fseek
        BZ    t,Seek
        JMP   Tell
Neg1    NEG   o,0,1
Ret     PUSHJ res,:FsUnlock
        SET   $0,o
        PUT   :rJ,rj
        POP   1,0

% Fopen(name=a0, mode=a1). Bring the name into the line buffer and look it up in the
% directory. In a reading mode (0, 2) the file must exist; in a writing mode we make it
% empty if it exists, and create it if it doesn't. If we fail, the handle is closed, as
% in mmixio.
Open    CMPU  t,a1,4
        BP    t,Abort
        SET   k,0
1H      ADDU  res+1,a0,k
        PUSHJ res,:UGet
        BN    res,Abort
        STB   res,ln,k
        BZ    res,2F
        ADD   k,k,1
        SETL  t,1024
        CMP   t,k,t
        BN    t,1B
        JMP   Abort             the name doesn't end within 1024 bytes
2H      BZ    k,Abort
        CMP   t,k,:NameMax
        BP    t,Abort
        SETH  s,#8000
        ORMH  s,#0006
        SETL  t,:DirOff
        ADDU  s,s,t             s=the directory
        SET   res+1,ln
        PUSHJ res,:Lookup
        SET   n,res
        BN    n,5F
        SLU   t,n,6
        ADDU  c,s,t             c=entry n
        JMP   Found
5H      CMP   t,a1,0            it's not there
        BZ    t,Abort
        CMP   t,a1,2
        BZ    t,Abort
        SET   n,0
6H      SLU   t,n,6
        ADDU  c,s,t
        LDBU  t,c,0
        BZ    t,7F
        ADD   n,n,1
        CMP   t,n,:NEnt
        BN    t,6B
        JMP   Abort             the directory is full
7H      SET   o,0
8H      LDBU  t,ln,o
        STB   t,c,o
        ADD   o,o,1
        CMP   t,o,k
        BNP   t,8B
        STCO  0,c,48
        STCO  0,c,56
        JMP   Mark
Found   CMP   t,a1,0
        BZ    t,Set
        CMP   t,a1,2
        BZ    t,Set
        LDTU  res+1,c,48        make it empty if it's a writing mode
        PUSHJ res,:FreeChain
        STCO  0,c,48
        STCO  0,c,56
Mark    GETA  t,:MetaDirty
        SETL  res,1
        STO   res,t,0
Set     SETL  t,2
        STO   t,H,:HKIND
        GETA  t,:ModeCode
        LDBU  t,t,a1
        STO   t,H,:HMODE
        STO   n,H,:HENT
        STCO  0,H,:HPOS
        STCO  0,H,:HCBLK
        STCO  0,H,:HCIDX
        SET   o,0
        JMP   Ret
Abort   STCO  0,H,:HKIND
        STCO  0,H,:HMODE
        JMP   Neg1

% Fclose. If it's a file, synchronize the disk.
Close   BZ    mode,Neg1
        LDO   t,H,:HKIND
        CMP   t,t,2
        BNZ   t,1F
        PUSHJ res,:SyncFS
1H      STCO  0,H,:HKIND
        STCO  0,H,:HMODE
        SET   o,0
        JMP   Ret

% Fread(buffer=a0, size=a1): Return the number of bytes read, minus size.
Read    AND   t,mode,1
        BZ    t,8F
        AND   t,mode,8
        BZ    t,1F
        ANDN  mode,mode,2
        STO   mode,H,:HMODE
1H      SRU   t,a1,32
        BNZ   t,8F
        SET   n,0
2H      CMPU  t,n,a1
        BNN   t,3F
        SET   res+1,H
        PUSHJ res,:Getc
        BN    res,3F
        SET   res+2,res
        ADDU  res+1,a0,n
        PUSHJ res,:UPut
        BN    res,8F
        ADD   n,n,1
        JMP   2B
3H      SUBU  o,n,a1
        JMP   Ret
8H      NEG   o,0,1
        SUBU  o,o,a1            -1-size
        JMP   Ret

% Fgets(buffer=a0, size=a1). Like mmixio, collect up to 255 bytes at a time in the line
% buffer and transfer them. If we're already at the end of the file when we begin to
% read a piece, the result is -1.
Gets    AND   t,mode,1
        BZ    t,Neg1
        BZ    a1,Neg1
        AND   t,mode,8
        BZ    t,1F
        ANDN  mode,mode,2
        STO   mode,H,:HMODE
1H      SUB   a1,a1,1
        SET   o,0
2H      SETL  s,255
        CMPU  t,a1,s
        BNN   t,3F
        SET   s,a1
3H      BZ    s,4F
        SET   res+1,H
        PUSHJ res,:AtEnd
        BNZ   res,Neg1
4H      SET   n,0
        SET   eof,0
5H      CMP   t,n,s
        BNN   t,7F
        SET   res+1,H
        PUSHJ res,:Getc
        BN    res,6F
        STB   res,ln,n
        ADD   n,n,1
        CMP   t,res,#a
        BZ    t,7F
        JMP   5B
6H      SET   eof,1
7H      SET   t,0
        STB   t,ln,n
        SET   k,0
8H      LDBU  res+2,ln,k
        ADDU  res+1,a0,k
        PUSHJ res,:UPut
        BN    res,Neg1
        ADD   k,k,1
        CMP   t,k,n
        BNP   t,8B
        ADDU  o,o,n
        SUBU  a1,a1,n
        BNZ   eof,Ret
        BZ    a1,Ret
        BZ    n,9F
        SUB   t,n,1
        LDBU  t,ln,t
        CMP   t,t,#a
        BZ    t,Ret
9H      ADDU  a0,a0,n
        JMP   2B

% Fgetws(buffer=a0, size=a1). Up to 127 wyde characters at a time. At the end of the
% file the result is 0.
Getws   AND   t,mode,1
        BZ    t,Neg1
        BZ    a1,Neg1
        AND   t,mode,8
        BZ    t,1F
        ANDN  mode,mode,2
        STO   mode,H,:HMODE
1H      ANDN  a0,a0,1
        SUB   a1,a1,1
        SET   o,0
2H      SETL  s,127
        CMPU  t,a1,s
        BNN   t,3F
        SET   s,a1
3H      SET   n,0
        SET   k,0
        SET   eof,0
4H      CMP   t,n,s
        BNN   t,6F
        SET   res+1,H
        PUSHJ res,:Getc
        BN    res,5F
        SET   c,res
        SET   res+1,H
        PUSHJ res,:Getc
        BN    res,5F
        STB   c,ln,k
        ADD   k,k,1
        STB   res,ln,k
        ADD   k,k,1
        ADD   n,n,1
        BNZ   c,4B
        CMP   t,res,#a
        BNZ   t,4B
        JMP   6F
5H      SET   eof,1
6H      SET   t,0
        STB   t,ln,k
        ADD   c,k,1
        STB   t,ln,c
        SET   c,0
7H      LDBU  res+2,ln,c
        ADDU  res+1,a0,c
        PUSHJ res,:UPut
        BN    res,Neg1
        ADD   c,c,1
        ADD   t,k,1
        CMP   t,c,t
        BNP   t,7B
        ADDU  o,o,n
        SUBU  a1,a1,n
        BNZ   eof,Ret
        BZ    a1,Ret
        BZ    n,8F
        SUB   t,k,2
        LDBU  t,ln,t
        BNZ   t,8F
        SUB   t,k,1
        LDBU  t,ln,t
        CMP   t,t,#a
        BZ    t,Ret
8H      ADDU  a0,a0,k
        JMP   2B

% Fwrite(buffer=a0, size=a1): 0 if everything was written, else minus the number of
% bytes not written.
Write   AND   t,mode,2
        BNZ   t,1F
        NEG   o,0,a1
        JMP   Ret
1H      AND   t,mode,8
        BZ    t,2F
        ANDN  mode,mode,1
        STO   mode,H,:HMODE
2H      SET   n,0
3H      CMPU  t,n,a1
        BNN   t,4F
        ADDU  res+1,a0,n
        PUSHJ res,:UGet
        BN    res,5F
        SET   res+2,res
        SET   res+1,H
        PUSHJ res,:Putc
        BN    res,5F
        ADD   n,n,1
        JMP   3B
4H      SET   o,0
        JMP   Ret
5H      SUBU  o,n,a1
        JMP   Ret

% Fputs(string=a0): The number of bytes written.
Puts    AND   t,mode,2
        BZ    t,Neg1
        AND   t,mode,8
        BZ    t,1F
        ANDN  mode,mode,1
        STO   mode,H,:HMODE
1H      SET   o,0
2H      ADDU  res+1,a0,o
        PUSHJ res,:UGet
        BN    res,Neg1
        BZ    res,Ret
        SET   res+2,res
        SET   res+1,H
        PUSHJ res,:Putc
        BN    res,Neg1
        ADD   o,o,1
        JMP   2B

% Fputws(string=a0): The number of wyde characters written.
Putws   AND   t,mode,2
        BZ    t,Neg1
        AND   t,mode,8
        BZ    t,1F
        ANDN  mode,mode,1
        STO   mode,H,:HMODE
1H      SET   n,0
2H      ADDU  res+1,a0,n
        PUSHJ res,:UGet
        BN    res,Neg1
        SET   c,res
        ADDU  res+1,a0,n
        ADD   res+1,res+1,1
        PUSHJ res,:UGet
        BN    res,Neg1
        SET   k,res
        OR    t,c,k
        BZ    t,3F
        SET   res+1,H
        SET   res+2,c
        PUSHJ res,:Putc
        BN    res,Neg1
        SET   res+1,H
        SET   res+2,k
        PUSHJ res,:Putc
        BN    res,Neg1
        ADD   n,n,2
        JMP   2B
3H      SRU   o,n,1
        JMP   Ret

% Fseek(offset=a0). A negative offset counts from the end (-1 is the end). The result is
% -1 in a text mode.
Seek    AND   t,mode,4
        BZ    t,Neg1
        AND   t,mode,8
        BZ    t,1F
        SETL  mode,#f
        STO   mode,H,:HMODE
1H      SRU   t,a0,31
        BN    a0,2F
        BNZ   t,Neg1
        SET   c,a0
        JMP   3F
2H      SETL  s,1
        SLU   s,s,33
        SUBU  s,s,1
        CMPU  t,t,s
        BNZ   t,Neg1
        SET   res+1,H
        PUSHJ res,:EntAddr
        LDO   c,res,56
        ADD   c,c,a0
        ADD   c,c,1
        BN    c,Neg1
3H      STO   c,H,:HPOS
        STCO  0,H,:HCBLK
        SET   o,0
        JMP   Ret

% Ftell: The position. The result is -1 in a text mode.
Tell    AND   t,mode,4
        BZ    t,Neg1
        LDO   o,H,:HPOS
        SLU   o,o,32
        SRU   o,o,32
        JMP   Ret
        PREFIX :

% EntAddr(H): The kernel address of the directory entry that handle entry H refers to.
EntAddr LDO   $1,$0,HENT
        SLU   $1,$1,6
        SETH  $0,#8000
        ORMH  $0,#0006
        SETL  $2,DirOff
        ADDU  $0,$0,$2
        ADDU  $0,$0,$1
        POP   1,0

% AtEnd(H): 1 if the position is at or beyond the end of the file, else 0.
AtEnd   GET   $3,rJ
        SET   $5,$0
        PUSHJ $4,EntAddr
        PUT   rJ,$3
        LDO   $1,$4,56
        LDO   $2,$0,HPOS
        CMPU  $1,$2,$1
        ZSNN  $0,$1,1
        POP   1,0

% Getc(H): Read one byte at the position of handle H, and advance the position by one.
% The result is -1 at the end of the file.
        PREFIX Getc:
pos     IS    $1
t       IS    $2
rj      IS    $3
res     IS    $4
:Getc   GET   rj,:rJ
        SET   res+1,$0
        PUSHJ res,:AtEnd
        BNZ   res,9F
        SET   res+1,$0
        SET   res+2,0
        PUSHJ res,:BlockFor
        BZ    res,9F
        SET   res+1,res
        PUSHJ res,:GetBlk
        LDO   pos,$0,:HPOS
        SETL  t,#3ff
        AND   t,pos,t
        SETH  res,#8000
        ORMH  res,#0006
        INCL  res,:BufOff
        LDBU  t,res,t
        ADD   pos,pos,1
        STO   pos,$0,:HPOS
        SET   $0,t
        PUT   :rJ,rj
        POP   1,0
9H      NEG   $0,0,1
        PUT   :rJ,rj
        POP   1,0
        PREFIX :

% Putc(H,c): Write the byte c at the position of handle H, and advance the position by
% one. Blocks are allocated if there aren't enough of them. If the file becomes longer,
% the size in its directory entry is changed. The result is -1 if the disk is full.
        PREFIX Putc:
pos     IS    $2
t       IS    $3
rj      IS    $4
res     IS    $5
:Putc   GET   rj,:rJ
        SET   res+1,$0
        SETL  res+2,1
        PUSHJ res,:BlockFor
        BZ    res,9F
        SET   res+1,res
        PUSHJ res,:GetBlk
        LDO   pos,$0,:HPOS
        SETL  t,#3ff
        AND   t,pos,t
        SETH  res,#8000
        ORMH  res,#0006
        INCL  res,:BufOff
        STB   $1,res,t
        GETA  t,:CacheDirty
        SETL  res,1
        STO   res,t,0
        ADD   pos,pos,1
        STO   pos,$0,:HPOS
        SET   res+1,$0
        PUSHJ res,:EntAddr
        LDO   t,res,56
        CMPU  t,pos,t
        BNP   t,1F
        STO   pos,res,56        the file has become longer
        GETA  t,:MetaDirty
        SETL  res,1
        STO   res,t,0
1H      SET   $0,0
        PUT   :rJ,rj
        POP   1,0
9H      NEG   $0,0,1
        PUT   :rJ,rj
        POP   1,0
        PREFIX :

% BlockFor(H,alloc): The disk block that contains the position of handle H. If the block
% number of the position is the one remembered in the entry, we use it as it is; if it's
% the very next one, we follow the FAT just one step; otherwise we walk from the first
% block. If the chain is too short, we allocate and link blocks only if alloc is
% nonzero; otherwise the result is 0.
        PREFIX BlockFor:
H       IS    $0
alloc   IS    $1
idx     IS    $2
b       IS    $3
t       IS    $4
k       IS    $5
rj      IS    $6
res     IS    $7
:BlockFor GET rj,:rJ
        LDO   idx,H,:HPOS
        SRU   idx,idx,10
        LDO   b,H,:HCBLK
        BZ    b,Walk
        LDO   t,H,:HCIDX
        CMP   k,t,idx
        BZ    k,Done
        ADD   t,t,1
        CMP   k,t,idx
        BNZ   k,Walk
        SET   res+1,b
        SET   res+2,alloc
        PUSHJ res,:FatNext
        BZ    res,Fail
        SET   b,res
        JMP   Done
Walk    SET   res+1,H
        PUSHJ res,:EntAddr
        SET   k,res
        LDTU  b,k,48
        BNZ   b,1F
        BZ    alloc,Fail
        PUSHJ res,:AllocBlk
        BZ    res,Fail
        SET   b,res
        STT   b,k,48            the first block
        GETA  t,:MetaDirty
        SETL  res,1
        STO   res,t,0
1H      SET   k,0
2H      CMP   t,k,idx
        BNN   t,Done
        SET   res+1,b
        SET   res+2,alloc
        PUSHJ res,:FatNext
        BZ    res,Fail
        SET   b,res
        ADD   k,k,1
        JMP   2B
Done    STO   b,H,:HCBLK
        STO   idx,H,:HCIDX
        SET   $0,b
        PUT   :rJ,rj
        POP   1,0
Fail    SET   $0,0
        PUT   :rJ,rj
        POP   1,0
        PREFIX :

% FatNext(b,alloc): The block that follows block b in the FAT. At the end of the chain,
% we allocate and link a new block only if alloc is nonzero; otherwise the result is 0.
% It is 0 also if the chain is broken and leads to a free block.
        PREFIX FatNext:
b       IS    $0
alloc   IS    $1
a       IS    $2
nb      IS    $3
t       IS    $4
rj      IS    $5
res     IS    $6
:FatNext SETH a,#8000
        ORMH  a,#0006
        4ADDU a,b,a             a=address of FAT[b]
        LDTU  nb,a,0
        SETML t,#ffff
        ORL   t,#ffff
        CMP   t,nb,t
        BZ    t,1F
        SET   $0,nb             if 0, it's a broken chain
        POP   1,0
1H      SET   $0,0
        BZ    alloc,9F
        GET   rj,:rJ
        PUSHJ res,:AllocBlk
        PUT   :rJ,rj
        BZ    res,9F
        STT   res,a,0
        GETA  t,:MetaDirty
        SETL  nb,1
        STO   nb,t,0
        SET   $0,res
9H      POP   1,0
        PREFIX :

% AllocBlk(): Find a free block, starting at the front of the data area, mark it as the
% end of a chain, and put it into the block cache filled with zeros (it will be written
% to the disk later). The result is 0 if the disk is full.
        PREFIX AllocBlk:
b       IS    $0
n       IS    $1
a       IS    $2
t       IS    $3
rj      IS    $4
res     IS    $5
:AllocBlk GETA t,:DataStart
        LDO   b,t,0
        GETA  t,:NBlocks
        LDO   n,t,0
1H      CMP   t,b,n
        BNN   t,8F
        SETH  a,#8000
        ORMH  a,#0006
        4ADDU a,b,a
        LDTU  t,a,0
        BZ    t,2F
        ADD   b,b,1
        JMP   1B
2H      SETML t,#ffff
        ORL   t,#ffff
        STT   t,a,0
        GETA  t,:MetaDirty
        SETL  n,1
        STO   n,t,0
        GET   rj,:rJ
        SET   res+1,b
        PUSHJ res,:ZeroBlk
        PUT   :rJ,rj
        POP   1,0
8H      SET   $0,0
        POP   1,0
        PREFIX :

% FreeChain(b): Release, in the FAT, the chain that starts at block b. We flush and
% forget the cache first, so that a released block won't stay there and be written to
% the disk later.
        PREFIX FreeChain:
b       IS    $0
a       IS    $1
nb      IS    $2
end     IS    $3
zero    IS    $4
rj      IS    $5
res     IS    $6
:FreeChain GET rj,:rJ
        PUSHJ res,:FlushBuf
        PUT   :rJ,rj
        NEG   end,0,1
        GETA  a,:CacheBlk
        STO   end,a,0
        SETML end,#ffff
        ORL   end,#ffff
        SET   zero,0
1H      BZ    b,9F
        CMP   nb,b,end
        BZ    nb,9F
        SETH  a,#8000
        ORMH  a,#0006
        4ADDU a,b,a
        LDTU  b,a,0
        STTU  zero,a,0
        JMP   1B
9H      GETA  a,:MetaDirty
        SETL  nb,1
        STO   nb,a,0
        POP   0,0
        PREFIX :

% The block cache. One disk block (CacheBlk, or -1 if none) is kept in kernel memory at
% BufOff. If CacheDirty is nonzero, it hasn't been written to the disk yet.
%
% GetBlk(b): Put block b into the cache.
GetBlk  GETA  $1,CacheBlk
        LDO   $2,$1,0
        CMP   $2,$2,$0
        BZ    $2,9F
        GET   $3,rJ
        PUSHJ $4,FlushBuf
        SET   $5,$0
        SETH  $6,#8000
        ORMH  $6,#0006
        INCL  $6,BufOff
        SETL  $7,1              read
        PUSHJ $4,BlkIO
        PUT   rJ,$3
        GETA  $1,CacheBlk
        STO   $0,$1,0
        GETA  $1,CacheDirty
        STCO  0,$1,0
9H      POP   0,0

% FlushBuf(): If the cache is dirty, write it to the disk.
FlushBuf GETA $0,CacheDirty
        LDO   $1,$0,0
        BZ    $1,9F
        STCO  0,$0,0
        GET   $2,rJ
        GETA  $0,CacheBlk
        LDO   $4,$0,0
        SETH  $5,#8000
        ORMH  $5,#0006
        INCL  $5,BufOff
        SETL  $6,2              write
        PUSHJ $3,BlkIO
        PUT   rJ,$2
9H      POP   0,0

% ZeroBlk(b): Put the newly allocated block b into the cache, filled with zeros. There's
% no need to read it.
ZeroBlk GET   $1,rJ
        PUSHJ $2,FlushBuf
        PUT   rJ,$1
        SETH  $1,#8000
        ORMH  $1,#0006
        INCL  $1,BufOff
        SET   $2,0
        SETL  $3,BSize
1H      STCO  0,$1,$2
        ADDU  $2,$2,8
        CMP   $4,$2,$3
        BN    $4,1B
        GETA  $1,CacheBlk
        STO   $0,$1,0
        GETA  $1,CacheDirty
        SETL  $2,1
        STO   $2,$1,0
        POP   0,0

% WriteBlocks(blk,addr,n): Write n blocks from kernel memory addr to the disk, starting
% at block blk. ReadBlocks(blk,addr,n) reads in the other direction. The two differ only
% in the command for BlkIO.
WriteBlocks SETL $3,2
        JMP   1F
ReadBlocks SETL $3,1
1H      GET   $4,rJ
2H      BZ    $2,9F
        SET   $6,$0
        SET   $7,$1
        SET   $8,$3
        PUSHJ $5,BlkIO
        ADD   $0,$0,1
        INCL  $1,BSize
        SUB   $2,$2,1
        JMP   2B
9H      PUT   rJ,$4
        POP   0,0

% SyncFS(): Write the cache, and also the FAT and the directory if they have changed, to
% the disk. Called when a file is closed and before the machine stops.
        PREFIX Sync:
t       IS    $0
rj      IS    $1
res     IS    $2
:SyncFS GET   rj,:rJ
        PUSHJ res,:FlushBuf
        GETA  t,:MetaDirty
        LDO   res,t,0
        BZ    res,9F
        STCO  0,t,0
        GETA  t,:FatStart
        LDO   res+1,t,0
        SETH  res+2,#8000
        ORMH  res+2,#0006       FAT
        GETA  t,:FatBlocks
        LDO   res+3,t,0
        PUSHJ res,:WriteBlocks
        GETA  t,:DirStart
        LDO   res+1,t,0
        SETH  res+2,#8000
        ORMH  res+2,#0006
        SETL  t,:DirOff
        ADDU  res+2,res+2,t     the directory
        SETL  res+3,:NDirBlk
        PUSHJ res,:WriteBlocks
9H      PUT   :rJ,rj
        POP   0,0
        PREFIX :

% BlkIO(blk,addr,cmd): Give one command (1: read, 2: write) to the block device and
% return the result (0 or -1). The protocol is the same as in Device. The device
% considers a negative address to be a physical address. A command takes time, so if
% another process is ready we go to sleep until it is done.
BlkIO   SETH  $3,BLK
        ORML  $3,BLKLO
        LDO   $4,$3,DONE
        STO   $0,$3,BBLOCK
        STO   $1,$3,BADDR
        STO   $2,$3,CMD
1H      LDO   $5,$3,DONE
        CMPU  $5,$5,$4
        BNZ   $5,2F
        GETA  $5,NReady
        LDO   $5,$5,0
        CMP   $5,$5,1
        BNP   $5,1B             if we're alone, busy-wait
        GET   $6,rJ
        SETL  $8,1
        PUSHJ $7,Sleep          sleep, waiting for the disk
        PUT   rJ,$6
        JMP   1B
2H      SYNC  2
        LDO   $0,$3,RESULT
        POP   1,0

% UGet(va): The byte at user address va. UPut(va,c): Write the byte c there. The result
% is -1 if they fail. Each of them remembers one page, so that we don't have to call
% UserPA for every byte. FsOp erases that memory when it starts (the page tables can
% change between system calls).
        PREFIX UGet:
va      IS    $0
pg      IS    $1
t       IS    $2
m       IS    $3
rj      IS    $4
res     IS    $5
:UGet   SETL  m,#1fff
        ANDN  pg,va,m
        GETA  t,:URTag
        LDO   t,t,0
        CMP   t,t,pg
        BZ    t,1F
        GET   rj,:rJ
        SET   res+1,pg
        SETL  res+2,4           p_r
        PUSHJ res,:UserPA
        PUT   :rJ,rj
        BN    res,9F
        ORH   res,#8000
        GETA  t,:URPA
        STO   res,t,0
        GETA  t,:URTag
        STO   pg,t,0
1H      GETA  t,:URPA
        LDO   t,t,0
        AND   va,va,m
        LDBU  $0,t,va
        POP   1,0
9H      NEG   $0,0,1
        POP   1,0
        PREFIX :

        PREFIX UPut:
va      IS    $0
c       IS    $1
pg      IS    $2
t       IS    $3
m       IS    $4
rj      IS    $5
res     IS    $6
:UPut   SETL  m,#1fff
        ANDN  pg,va,m
        GETA  t,:UWTag
        LDO   t,t,0
        CMP   t,t,pg
        BZ    t,1F
        GET   rj,:rJ
        SET   res+1,pg
        SETL  res+2,2           p_w
        PUSHJ res,:UserPA
        PUT   :rJ,rj
        BN    res,9F
        ORH   res,#8000
        GETA  t,:UWPA
        STO   res,t,0
        GETA  t,:UWTag
        STO   pg,t,0
1H      GETA  t,:UWPA
        LDO   t,t,0
        AND   va,va,m
        STB   c,t,va
        SET   $0,0
        POP   1,0
9H      NEG   $0,0,1
        POP   1,0
        PREFIX :

% Mount(): If there's a block device and its disk is in NNIXFS format, put the FAT and
% the directory into kernel memory and set Mounted to 1. Handles 0, 1, 2 become the
% console (with modes 1, 2, 2 as in mmixio).
        PREFIX Mount:
t       IS    $0
u       IS    $1
d       IS    $2
rj      IS    $3
res     IS    $4
:Mount  GET   rj,:rJ
        SETH  d,:BLK
        ORML  d,:BLKLO
        LDO   t,d,:ID
        SETH  u,#4e4e           "NNIX-BLK"
        ORMH  u,#4958
        ORML  u,#2d42
        ORL   u,#4c4b
        CMP   t,t,u
        BNZ   t,9F              there's no block device
        SET   res+1,0
        SETH  res+2,#8000
        ORMH  res+2,#0006
        INCL  res+2,:BufOff
        SET   res+3,1
        PUSHJ res,:ReadBlocks   the superblock
        SETH  d,#8000
        ORMH  d,#0006
        INCL  d,:BufOff
        LDO   t,d,0
        SETH  u,#4e4e           "NNIXFS01"
        ORMH  u,#4958
        ORML  u,#4653
        ORL   u,#3031
        CMP   t,t,u
        BNZ   t,9F
        LDO   t,d,40
        CMP   t,t,:NDirBlk
        BNZ   t,9F              the directory must have four blocks
        LDO   t,d,24
        CMP   t,t,:MaxFatBlk
        BP    t,9F              the FAT must have at most 16 blocks
        LDO   t,d,8
        GETA  u,:NBlocks
        STO   t,u,0
        LDO   t,d,16
        GETA  u,:FatStart
        STO   t,u,0
        LDO   t,d,24
        GETA  u,:FatBlocks
        STO   t,u,0
        LDO   t,d,32
        GETA  u,:DirStart
        STO   t,u,0
        LDO   t,d,48
        GETA  u,:DataStart
        STO   t,u,0
        GETA  t,:FatStart
        LDO   res+1,t,0
        SETH  res+2,#8000
        ORMH  res+2,#0006
        GETA  t,:FatBlocks
        LDO   res+3,t,0
        PUSHJ res,:ReadBlocks   FAT
        GETA  t,:DirStart
        LDO   res+1,t,0
        SETH  res+2,#8000
        ORMH  res+2,#0006
        SETL  t,:DirOff
        ADDU  res+2,res+2,t
        SETL  res+3,:NDirBlk
        PUSHJ res,:ReadBlocks   the directory
        SETH  d,#8000
        ORMH  d,#0006
        SETL  t,:HOff
        ADDU  d,d,t             the handle table
        SETL  t,1
        STO   t,d,:HKIND
        STO   t,d,:HMODE
        STO   t,d,64+:HKIND
        STO   t,d,128+:HKIND
        SETL  t,2
        STO   t,d,64+:HMODE
        STO   t,d,128+:HMODE
        GETA  t,:Mounted
        SETL  u,1
        STO   u,t,0
9H      PUT   :rJ,rj
        POP   0,0
        PREFIX :

% ---- Exec ----
%
% DoExec(argv): Load the object file argv[0] of the disk (or argv[0].mmo, if that
% doesn't exist) into a new address space of the current process, and run it. The
% environment is exactly the same as the one set up by MMIX-SIM (see the chapter
% ``Loading an object file'' in mmixsim.gw). The first octabyte of the pool segment is
% the first free location; the pointers argv[k] come next; and the strings come after
% them, each one starting at an octabyte boundary. At the beginning of the stack segment
% we build a context to be UNSAVEd: $0=argc, $1=Pool_Segment+8, rL=2, the global
% registers $G..$255 given by the postamble of the object file, twelve special registers
% that are 0, then rG and rA. The starting address is the $255 of the postamble (namely
% Main), or #F0 if there's something at #F0. Finally we set the context address in the
% process table to that UNSAVE frame, and go to Resume.
%
% If we fail before the arguments have been copied and the file and its preamble have
% been checked, the result is -1. After that the old address space has been discarded;
% so if the object file turns out to be bad, we report it and finish this process with
% -1.
        PREFIX Exec:
argv    IS    $0
argc    IS    $1
eb      IS    $2                kernel address of the argument buffer
n       IS    $3
p       IS    $4
c       IS    $5
t       IS    $6
ih      IS    $7                the kernel handle with which we read the object file
loc     IS    $8                the place where we load
tet     IS    $9
g       IS    $10               the G of the postamble
k       IS    $11
ent     IS    $12               entry of this process
main    IS    $13
rj      IS    $14
res     IS    $15
:DoExec GET   rj,:rJ
        GETA  t,:Mounted
        LDO   t,t,0
        BZ    t,Fail0           without a disk there are no files to execute
        PUSHJ res,:FsLock
        NEG   t,0,1
        GETA  c,:URTag
        STO   t,c,0
        SETH  eb,#8000
        ORMH  eb,#0006
        SETL  t,:EBufOff
        ADDU  eb,eb,t
% Copy the argument strings into a kernel buffer. The old address space will soon
% vanish.
        SET   argc,0
        SET   n,0
1H      SLU   res+1,argc,3
        ADDU  res+1,argv,res+1
        SETL  res+2,4
        PUSHJ res,:UserPA
        BN    res,Fail
        ORH   res,#8000
        LDO   p,res,0           p=argv[argc]
        BZ    p,3F
        CMP   t,argc,:MaxArg
        BNN   t,Fail
2H      SET   res+1,p
        PUSHJ res,:UGet
        BN    res,Fail
        STB   res,eb,n
        ADD   n,n,1
        SETL  t,#1000
        CMP   t,n,t
        BNN   t,Fail            the arguments exceed 4KB altogether
        ADD   p,p,1
        BNZ   res,2B
        ADD   argc,argc,1
        JMP   1B
3H      BZ    argc,Fail
% Find the file. If it's not there, try again with ".mmo" appended (as in MMIX-SIM).
        SET   res+1,eb
        PUSHJ res,:Lookup
        BNN   res,Found
        SETH  p,#8000
        ORMH  p,#0006
        SETL  t,:LineOff
        ADDU  p,p,t             make the name in the line buffer
        SET   k,0
4H      LDBU  c,eb,k
        BZ    c,5F
        STB   c,p,k
        ADD   k,k,1
        CMP   t,k,:NameMax
        BP    t,Fail
        JMP   4B
5H      SETL  c,'.'
        STB   c,p,k
        ADD   k,k,1
        SETL  c,'m'
        STB   c,p,k
        ADD   k,k,1
        STB   c,p,k
        ADD   k,k,1
        SETL  c,'o'
        STB   c,p,k
        ADD   k,k,1
        SET   c,0
        STB   c,p,k
        SET   res+1,p
        PUSHJ res,:Lookup
        BN    res,Fail
Found   SETH  ih,#8000
        ORMH  ih,#0006
        SETL  t,:IHOff
        ADDU  ih,ih,t
        SETL  t,2
        STO   t,ih,:HKIND
        SETL  t,5
        STO   t,ih,:HMODE       binary reading
        STO   res,ih,:HENT
        STCO  0,ih,:HPOS
        STCO  0,ih,:HCBLK
        STCO  0,ih,:HCIDX
        SET   res+1,ih
        PUSHJ res,:ReadTet
        BN    res,Fail
        SRU   t,res,8
        SETL  c,#9809
        SLU   c,c,8
        OR    c,c,1
        CMP   t,t,c
        BNZ   t,Fail            it's not a preamble
        AND   k,res,#ff         number of tetras for the time of creation
6H      BZ    k,Clear
        SET   res+1,ih
        PUSHJ res,:ReadTet
        SUB   k,k,1
        JMP   6B
% There's no way back from here. Release the old address space, have empty pages filled
% with zeros when they are brought in, and bring in the front part of the stack segment.
Clear   GETA  t,:Cur
        LDO   ent,t,0
        SLU   ent,ent,:PShift
        GETA  t,:Procs
        ADDU  ent,ent,t
        STCO  0,ent,:BACK
        PUSHJ res,:FreeSpace    give back the frames of the old address space
        NEG   t,0,1
        GETA  c,:URTag
        STO   t,c,0
        GETA  c,:UWTag
        STO   t,c,0
        SET   k,0
8H      SETH  res+1,#6000
        SLU   t,k,:PageS
        OR    res+1,res+1,t
        PUSHJ res,:PageIn
        ADD   k,k,1
        CMP   t,k,:StackPages
        BN    t,8B
% Load the object file. We do the same things as the loader of mmixsim. Ordinary tetras
% and fixups are all loaded by exclusive-or (a new address space is zero).
        SET   loc,0
Item    SET   res+1,ih
        PUSHJ res,:ReadTet
        BN    res,Bad
        SET   tet,res
Disp    SRU   t,tet,24
        CMP   t,t,#98
        BNZ   t,Load
        SRU   c,tet,16
        AND   c,c,#ff           lopcode
        SETL  t,#ffff
        AND   k,tet,t           YZ
        BZ    c,Quote
        CMP   t,c,1
        BZ    t,Loc
        CMP   t,c,2
        BZ    t,Skip
        CMP   t,c,3
        BZ    t,Fixo
        CMP   t,c,4
        BZ    t,Fixr
        CMP   t,c,5
        BZ    t,Fixrx
        CMP   t,c,6
        BZ    t,File
        CMP   t,c,7
        BZ    t,Item            lop_line is ignored
        CMP   t,c,8
        BZ    t,Spec
        CMP   t,c,10
        BZ    t,Post
        JMP   Bad
Quote   CMP   t,k,1
        BNZ   t,Bad
        SET   res+1,ih
        PUSHJ res,:ReadTet
        BN    res,Bad
        SET   tet,res
Load    ANDN  loc,loc,3
        SET   res+1,loc
        SET   res+2,tet
        PUSHJ res,:XorT
        BN    res,Bad
        ADDU  loc,loc,4
        JMP   Item
Loc     SET   res+1,ih
        SET   res+2,tet
        PUSHJ res,:ReadAddr
        BN    res,Bad
        SET   loc,res
        JMP   Item
Skip    ADDU  loc,loc,k
        JMP   Item
Fixo    SET   res+1,ih
        SET   res+2,tet
        PUSHJ res,:ReadAddr
        BN    res,Bad
        SET   p,res
        SET   res+1,p
        SRU   res+2,loc,32
        PUSHJ res,:XorT
        BN    res,Bad
        ADDU  res+1,p,4
        SLU   res+2,loc,32
        SRU   res+2,res+2,32
        PUSHJ res,:XorT
        BN    res,Bad
        JMP   Item
Fixr    SET   p,k               delta
        SET   c,k               the difference d
        JMP   FixIt
Fixrx   CMP   t,k,16
        BZ    t,1F
        CMP   t,k,24
        BNZ   t,Bad
1H      SET   res+1,ih
        PUSHJ res,:ReadTet
        BN    res,Bad
        SET   p,res
        SRU   t,p,25
        BNZ   t,Bad
        SET   c,p
        SRU   t,p,24
        BZ    t,FixIt
        SETML t,#ff
        ORL   t,#ffff
        AND   c,p,t
        SETL  t,1
        SLU   t,t,k
        SUB   c,c,t             a k-bit difference pointing backward
FixIt   SLU   t,c,2
        SUBU  res+1,loc,t
        SET   res+2,p
        PUSHJ res,:XorT
        BN    res,Bad
        JMP   Item
File    AND   k,tet,#ff
9H      BZ    k,Item
        SET   res+1,ih
        PUSHJ res,:ReadTet
        BN    res,Bad
        SUB   k,k,1
        JMP   9B
Spec    SET   res+1,ih
        PUSHJ res,:ReadTet
        BN    res,Bad
        SET   tet,res
        SRU   t,tet,24
        CMP   t,t,#98
        BNZ   t,Spec
        SRU   t,tet,16
        AND   t,t,#ff
        BNZ   t,Disp            that's the end of the special data
        SETL  c,#ffff
        AND   c,tet,c
        CMP   c,c,1
        BNZ   c,Disp
        SET   res+1,ih
        PUSHJ res,:ReadTet      skip a quoted tetra
        BN    res,Bad
        JMP   Spec
% The postamble. Build a context to be UNSAVEd in the stack segment.
Post    AND   g,tet,#ff
        CMP   t,g,32
        BN    t,Bad
        SETH  p,#6000
        SET   res+1,p
        SET   res+2,argc
        PUSHJ res,:PutO         $0=argc
        BN    res,Bad
        ADDU  res+1,p,8
        SETH  res+2,#4000
        ORL   res+2,8
        PUSHJ res,:PutO         $1=Pool_Segment+8
        BN    res,Bad
        ADDU  res+1,p,16
        SETL  res+2,2
        PUSHJ res,:PutO         rL=2
        BN    res,Bad
        ADDU  p,p,24
        SET   k,g
PostL   SET   res+1,ih
        PUSHJ res,:ReadTet
        BN    res,Bad
        SLU   main,res,32
        SET   res+1,ih
        PUSHJ res,:ReadTet
        BN    res,Bad
        OR    main,main,res
        SET   res+1,p
        SET   res+2,main
        PUSHJ res,:PutO         $k
        BN    res,Bad
        ADDU  p,p,8
        ADD   k,k,1
        SETL  t,256
        CMP   t,k,t
        BN    t,PostL           the last main is $255, namely Main
        ADDU  p,p,96            the twelve special registers are 0
        SET   res+1,p
        SLU   res+2,g,56
        PUSHJ res,:PutO         rG and rA
        BN    res,Bad
% Put argv into the pool segment.
        SETH  t,#4000
        ADD   c,argc,2
        SLU   c,c,3
        ADDU  loc,t,c           place of the first string
        SET   k,0
        SET   n,0
ArgL    CMP   t,k,argc
        BNN   t,ArgD
        SETH  res+1,#4000
        ADD   t,k,1
        SLU   t,t,3
        ADDU  res+1,res+1,t
        SET   res+2,loc
        PUSHJ res,:PutO         argv[k]
        BN    res,Bad
        SET   tet,0
ArgC    LDBU  c,eb,n
        ADDU  res+1,loc,tet
        SET   res+2,c
        PUSHJ res,:UPut
        BN    res,Bad
        ADD   n,n,1
        BZ    c,ArgE
        ADD   tet,tet,1
        JMP   ArgC
ArgE    ANDN  tet,tet,7
        ADD   tet,tet,8
        ADDU  loc,loc,tet
        ADD   k,k,1
        JMP   ArgL
ArgD    SETH  res+1,#4000
        SET   res+2,loc
        PUSHJ res,:PutO         the first free location
        BN    res,Bad
% The starting address. If there's something at #F0, start there.
        SETL  res+1,#f0
        SETL  res+2,4
        PUSHJ res,:UserPA
        BN    res,Bad
        ORH   res,#8000
        LDTU  t,res,0
        SET   c,main
        BZ    t,1F
        SETL  c,#f0
1H      PUSHJ res,:FlushText
        STCO  0,ih,:HKIND
        PUSHJ res,:FsUnlock
        STO   p,ent,:CTX
        STO   main,ent,:BBO     the initial $255 is Main
        STO   c,ent,:WWO
        SETH  t,#8000
        STO   t,ent,:XXO        RESUME won't insert an instruction
        STCO  0,ent,:YYO
        STCO  0,ent,:ZZO
        GETA  t,:Cur
        LDO   $0,t,0
        JMP   :Resume
Bad     STCO  0,ih,:HKIND
        PUSHJ res,:FsUnlock
        GETA  res+1,:ExecMsg
        SET   res+2,0
        SETL  res+3,:Fputs<<8|:StdErr
        PUSHJ res,:Device
        NEG   t,0,1
        PUT   :rBB,t
        JMP   :Exit
Fail    PUSHJ res,:FsUnlock
Fail0   NEG   $0,0,1
        PUT   :rJ,rj
        POP   1,0
        PREFIX :

% Lookup(name): Look up the name at kernel address name (ending with null) in the
% directory, and return the entry number, or -1 if it's not there.
        PREFIX Lookup:
name    IS    $0
s       IS    $1
i       IS    $2
e       IS    $3
k       IS    $4
c       IS    $5
d       IS    $6
:Lookup SETH  s,#8000
        ORMH  s,#0006
        SETL  c,:DirOff
        ADDU  s,s,c
        SET   i,0
1H      SLU   e,i,6
        ADDU  e,s,e
        LDBU  c,e,0
        BZ    c,4F
        SET   k,0
2H      LDBU  c,e,k
        LDBU  d,name,k
        CMP   c,c,d
        BNZ   c,4F
        BZ    d,3F
        ADD   k,k,1
        CMP   c,k,48
        BN    c,2B
        JMP   4F
3H      SET   $0,i
        POP   1,0
4H      ADD   i,i,1
        CMP   c,i,:NEnt
        BN    c,1B
        NEG   $0,0,1
        POP   1,0
        PREFIX :

% ReadTet(H): Read one big-endian tetrabyte from handle H. The result is -1 if the file
% has ended.
ReadTet GET   $1,rJ
        SET   $2,0
        SET   $3,4
1H      SET   $5,$0
        PUSHJ $4,Getc
        BN    $4,9F
        SLU   $2,$2,8
        OR    $2,$2,$4
        SUB   $3,$3,1
        BP    $3,1B
        PUT   rJ,$1
        SET   $0,$2
        POP   1,0
9H      PUT   rJ,$1
        NEG   $0,0,1
        POP   1,0

% ReadAddr(H,tet): Read the address that a lop_loc or lop_fixo refers to. If the Z byte
% is 2, the Y byte becomes the most significant byte of the high tetra and the next
% tetra is added to it; if it is 1, only the Y byte is used. The tetra after that is the
% low tetra. The result is -1 if something is wrong (a user's address is nonnegative).
ReadAddr GET  $2,rJ
        SRU   $3,$1,8
        AND   $3,$3,#ff
        SLU   $3,$3,24
        AND   $4,$1,#ff
        CMP   $5,$4,1
        BZ    $5,1F
        CMP   $5,$4,2
        BNZ   $5,9F
        SET   $6,$0
        PUSHJ $5,ReadTet
        BN    $5,9F
        ADDU  $3,$3,$5
1H      SET   $6,$0
        PUSHJ $5,ReadTet
        BN    $5,9F
        SLU   $3,$3,32
        OR    $3,$3,$5
        PUT   rJ,$2
        SET   $0,$3
        POP   1,0
9H      PUT   rJ,$2
        NEG   $0,0,1
        POP   1,0

% XorT(va,val): Load val into the tetra at user address va by exclusive-or.
% PutO(va,val): Write the octabyte val to user address va. The result of either one is
% -1 if it fails.
XorT    GET   $2,rJ
        SET   $4,$0
        SETL  $5,2
        PUSHJ $3,UserPA
        PUT   rJ,$2
        BN    $3,9F
        ORH   $3,#8000
        LDTU  $4,$3,0
        XOR   $4,$4,$1
        STTU  $4,$3,0
        SET   $0,0
        POP   1,0
9H      NEG   $0,0,1
        POP   1,0
PutO    GET   $2,rJ
        SET   $4,$0
        SETL  $5,2
        PUSHJ $3,UserPA
        PUT   rJ,$2
        BN    $3,9F
        ORH   $3,#8000
        STO   $1,$3,0
        SET   $0,0
        POP   1,0
9H      NEG   $0,0,1
        POP   1,0

% FlushText(): Push all frames that are present in the text segment down to memory with
% SYNCD, because the instructions that the kernel loaded with STTU might still be only
% in the D-cache (see CopyPage).
FlushText GET $0,rJ
        GET   $2,rV
        GETA  $3,SyncCb
        SET   $4,0
        SETL  $5,1
        SET   $6,0
        PUSHJ $1,Walk
        PUT   rJ,$0
        POP   0,0

% ---- Sleeping and awakening ----
%
% Sleep(chan): Put the current process to sleep on chan (1: the disk, 2: the file system
% lock) and switch to another process. It can be called from anywhere in the kernel.
% SAVE saves not only the user's registers but also all the frames of the kernel that
% are stacked on top of them; so when we are awakened, Resume does an UNSAVE and comes
% back to Cont here, and we POP to the caller. At that time $255 is restored from S255.
        PREFIX Sleep:
chan    IS    $0
e       IS    $1
t       IS    $2
rj      IS    $3
res     IS    $4
:Sleep  GET   rj,:rJ
        GETA  t,:Cur
        LDO   e,t,0
        SLU   e,e,:PShift
        GETA  t,:Procs
        ADDU  e,e,t             e=entry of this process
        STO   chan,e,:SCHAN
        SETL  t,4
        STO   t,e,:ST
        GETA  t,:NReady
        LDO   res,t,0
        SUB   res,res,1
        STO   res,t,0
        GETA  t,Cont
        STO   t,e,:KPC
        PUSHJ res,:PreSave
        PUT   :rJ,rj            the rJ that SAVE saves is the address for returning to the caller of Sleep
        SAVE  $255,0
        PUSHJ res,:OvfCheck
        SET   res+1,$255
        PUSHJ res,:Store
        PUSHJ res,:Next
        SET   $0,res
        JMP   :Resume
Cont    LDO   $255,e,:S255      we have been awakened
        POP   0,0
        PREFIX :

% Wakeup(chan): Awaken all processes that are asleep on chan. If that makes two or more
% processes ready, start the timer (it may have been turned off while one was alone).
Wakeup  GETA  $1,Procs
        SET   $2,0
        SET   $5,0              the number of processes awakened
1H      SLU   $3,$2,PShift
        ADDU  $3,$3,$1
        LDO   $4,$3,ST
        CMP   $4,$4,4
        BNZ   $4,2F
        LDO   $4,$3,SCHAN
        CMP   $4,$4,$0
        BNZ   $4,2F
        SETL  $4,1
        STO   $4,$3,ST
        ADD   $5,$5,1
2H      ADD   $2,$2,1
        CMP   $4,$2,NProc
        BN    $4,1B
        BZ    $5,9F
        GETA  $4,NReady
        LDO   $6,$4,0
        ADD   $6,$6,$5
        STO   $6,$4,0
        CMP   $6,$6,1
        BNP   $6,9F
        SETL  $4,Quantum
        PUT   rI,$4
9H      POP   0,0

% FsLock(), FsUnlock(): The lock of the file system. The block cache and the handle
% table are shared, so when a process has gone to sleep to wait for the disk in the
% middle of a file operation, no other process may come in. If the lock is held, we
% sleep until it is released. The kernel isn't preempted; so a process that holds the
% lock, if it isn't running, can only be asleep waiting for the disk.
FsLock  GET   $0,rJ
1H      GETA  $1,FsOwner
        LDO   $2,$1,0
        BN    $2,2F
        SETL  $4,2
        PUSHJ $3,Sleep
        JMP   1B
2H      GETA  $2,Cur
        LDO   $2,$2,0
        STO   $2,$1,0
        PUT   rJ,$0
        POP   0,0
FsUnlock GETA $1,FsOwner
        NEG   $2,0,1
        STO   $2,$1,0
        GET   $0,rJ
        SETL  $4,2
        PUSHJ $3,Wakeup
        PUT   rJ,$0
        POP   0,0

% Device(a0,a1,cmd): Give one command to the HIO and return its result. The previous
% command has finished, so no stores for this device remain in the write buffer. Reading
% DONE has no side effects, so it doesn't matter if it is read speculatively; we loop
% until its value changes. The SYNC 2 after that keeps RESULT from being read before
% DONE.
        PREFIX Device:
dev     IS    $3
seq     IS    $4
:Device SETH  dev,:HIO
        LDO   seq,dev,:DONE
        STO   $0,dev,:ARG0
        STO   $1,dev,:ARG1
        STO   $2,dev,:CMD
1H      LDO   $5,dev,:DONE
        CMPU  $5,$5,seq
        BZ    $5,1B
        SYNC  2
        LDO   $0,dev,:RESULT
        POP   1,0
        PREFIX :

% Translate(virt,need): Convert the nonnegative virtual address virt to a physical
% address. All bits of need (p_r=4, p_w=2) must be present in the protection bits of its
% page. The result is -1 if we fail; physical addresses are less than 2^48, so there's
% no confusion.
%
% The middle part is almost exactly the software translation routine that Knuth gave in
% the specification (see mmixdoc.gw, section 47). There are three differences: We
% receive virt as a parameter instead of in rYY; at the end we make a physical address
% and POP, instead of putting the PTE into rZZ and doing a RESUME; and when we fail we
% return -1 instead of a PTE that is 0.
        PREFIX Translate:
virt    IS    $8
base    IS    $9
limit   IS    $10
s       IS    $11
mask    IS    $12
need    IS    $13
:Translate SET   virt,$0
        SET   need,$1
        BN    virt,Fail         a user's address must be nonnegative
        GET   $7,:rV            $7=(virtual translation register)
        SRU   $1,virt,61        $1=i (segment number of virtual address)
        SLU   $1,$1,2
        NEG   $1,52,$1          $1=52-4i
        SRU   $1,$7,$1
        SLU   $2,$1,4
        SETL  $0,#f000
        AND   $1,$1,$0          $1=b[i]<<12
        AND   $2,$2,$0          $2=b[i+1]<<12
        SLU   $3,$7,24
        SRU   $3,$3,37
        SLU   $3,$3,13          $3=(r field of rV)
        ORH   $3,#8000          make $3 a physical address
        2ADDU base,$1,$3        base=address of first page table
        2ADDU limit,$2,$3       limit=address after last page table
        SRU   s,$7,40
        AND   s,s,#ff           s=(s field of rV)
        CMP   $0,s,13
        BN    $0,Fail           s must be 13 or more
        CMP   $0,s,49
        BNN   $0,Fail           s must be 48 or less
        SETH  mask,#8000
        ORL   mask,#1ff8        mask=(sign bit and n field)
        ORH   $7,#8000          set sign bit for PTP validation below
        ANDNH virt,#e000        zero out the segment number
        SRU   $0,virt,s         $0=a4a3a2a1a0 (page number of virt)
        ZSZ   $1,$0,1           $1=[page number is zero]
        ADD   limit,limit,$1    increase limit if page number is zero
        SETL  $6,#3ff
% Find the ``digits'' of the page number, from right to left.
        CMP   $5,base,limit
        SRU   $1,$0,10
        PBZ   $1,1F
        AND   $0,$0,$6
        INCL  base,#2000
        CMP   $5,base,limit
        SRU   $2,$1,10
        PBZ   $2,2F
        AND   $1,$1,$6
        INCL  base,#2000
        CMP   $5,base,limit
        SRU   $3,$2,10
        PBZ   $3,3F
        AND   $2,$2,$6
        INCL  base,#2000
        CMP   $5,base,limit
        SRU   $4,$3,10
        PBZ   $4,4F
        AND   $3,$3,$6
        INCL  base,#2000
% Then the process cascades back through PTPs.
        CMP   $5,base,limit
        BNN   $5,Fail
        8ADDU $6,$4,base
        LDO   base,$6,0
        XOR   $6,base,$7
        AND   $6,$6,mask
        BNZ   $6,Fail
        ANDNL base,#1fff
4H      BNN   $5,Fail
        8ADDU $6,$3,base
        LDO   base,$6,0
        XOR   $6,base,$7
        AND   $6,$6,mask
        BNZ   $6,Fail
        ANDNL base,#1fff
3H      BNN   $5,Fail
        8ADDU $6,$2,base
        LDO   base,$6,0
        XOR   $6,base,$7
        AND   $6,$6,mask
        BNZ   $6,Fail
        ANDNL base,#1fff
2H      BNN   $5,Fail
        8ADDU $6,$1,base
        LDO   base,$6,0
        XOR   $6,base,$7
        AND   $6,$6,mask
        BNZ   $6,Fail
        ANDNL base,#1fff        remove low 13 bits of PTP
1H      BNN   $5,Fail
        8ADDU $6,$0,base
        LDO   base,$6,0         base=PTE
        XOR   $6,base,$7
        ANDN  $6,$6,#7
        SLU   $6,$6,51
        PBZ   $6,Ready          branch if n matches
Fail    NEG   $0,0,1
        POP   1,0
% From here on it isn't Knuth's code. We look at the protection bits and make a physical
% address. The format is PTE = x(16) a(48-s) y(s-13) n(10) p(3), and the physical
% address is 2^s a + (virt mod 2^s).
Ready   AND   $6,base,need
        CMP   $6,$6,need
        BNZ   $6,Fail
        SETL  $6,1
        SLU   $6,$6,s
        SUBU  $6,$6,1           $6=2^s-1
        AND   $0,virt,$6        offset within the page
        ANDN  base,base,$6      remove y, n, p
        ANDNH base,#ffff        remove x
        OR    $0,base,$0
        POP   1,0
        PREFIX :

ExitNext OCTA  0                the pid that Exit will run next
ContPage OCTA 0                 kernel address of the continuation page (rC points to it)
FsOwner OCTA  -1                pid that holds the file system lock (-1 if none)
Cur     OCTA  0                 pid of the process now running
NReady  OCTA  1                 number of processes that are ready
Procs   OCTA  1,#369C0D0700000008,0,0,0,0,0,0,-1,1 process 0: ready, tables at 7<<32, n=1, no parent, image
        LOC   Procs+NProc*128
KillMsg BYTE  "NNIX: page fault I can't serve",#a,0
        LOC   (@+3)&-4
ExecMsg BYTE  "NNIX: exec failed",#a,0
        LOC   (@+3)&-4          a place that GETA points to must be at a tetra boundary
ArgKind BYTE  0,1,0,2,2,2,3,4,5,6,0
        LOC   (@+3)&-4
ModeCode BYTE 1,2,5,6,#f        mode codes of mmixio for the Fopen modes 0..4
        LOC   (@+7)&-8
Mounted OCTA  0                 has a disk been mounted?
NBlocks OCTA  0                 number of blocks on the disk
FatStart OCTA 0                 the block where the FAT begins
FatBlocks OCTA 0                number of FAT blocks
DirStart OCTA 0                 the block where the directory begins
DataStart OCTA 0                the block where the data begins
CacheBlk OCTA -1                the block that's in the block cache (-1 if none)
CacheDirty OCTA 0               is the cache not yet written to the disk?
MetaDirty OCTA 0                is the FAT or the directory not yet written to the disk?
URTag   OCTA  -1                the user page that UGet remembers
URPA    OCTA  0                 kernel address of that page
UWTag   OCTA  -1                the user page that UPut remembers
UWPA    OCTA  0                 kernel address of that page
