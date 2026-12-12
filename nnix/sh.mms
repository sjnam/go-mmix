% sh: A small shell for NNIX.
%
% It prints a prompt, reads a line from the standard input, and splits it into words at
% blank spaces. If the first word is exit, we stop. Otherwise we Fork; the child does an
% Exec with those words as its argv, and the parent does a Wait. Exec looks on the disk
% for the name that is the first word (or, if it isn't there, for that name followed by
% .mmo).
%
%   mmixal -b 250 sh.mms && mmixsim -Dsh.mmb sh
%   nnixfs mkfs disk.img && nnixfs put disk.img hello.mmo
%   mmmix -knnix.mmo -ddisk.img plain.mmconfig sh.mmb
%
% The standard input of mmmix doesn't report EOF when it ends (the last line is
% repeated), so finish with exit.

Fork    IS    11
Exec    IS    12
Wait    IS    13

        LOC   Data_Segment
        GREG  @
Prompt  BYTE  "nnix$ ",0
NoExec  BYTE  "sh: cannot execute ",0
NewLine BYTE  #a,0
ExitW   BYTE  "exit",0
        LOC   (@+7)&-8
ArgL    OCTA  Line,256          Fgets(StdIn,Line,256)
        GREG  @
Argv    LOC   @+8*33            pointers to the words, with 0 at the end
        GREG  @
Line    LOC   @+256

p       IS    $2                current place in the line
a       IS    $3                Argv
n       IS    $4                number of words
c       IS    $5
t       IS    $6
s       IS    $7
e       IS    $8
        LOC   #100
Main    LDA   $255,Prompt
        TRAP  0,Fputs,StdOut
        LDA   $255,ArgL
        TRAP  0,Fgets,StdIn
        BN    $255,Done
% Split the line into words. Blanks and newlines are changed to null characters, and the
% beginning of each word is recorded in Argv.
        LDA   p,Line
        LDA   a,Argv
        SET   n,0
1H      LDBU  c,p,0
        BZ    c,4F
        CMP   t,c,' '
        BZ    t,3F
        CMP   t,c,#a
        BZ    t,3F
        CMP   t,n,32
        BNN   t,4F              at most 32 words
        SLU   t,n,3
        STOU  p,a,t             a word begins
        ADD   n,n,1
2H      ADD   p,p,1
        LDBU  c,p,0
        BZ    c,4F
        CMP   t,c,' '
        BZ    t,3F
        CMP   t,c,#a
        BNZ   t,2B
3H      SET   t,0
        STB   t,p,0
        ADD   p,p,1
        JMP   1B
4H      SLU   t,n,3
        STCO  0,a,t             end of Argv
        BZ    n,Main            an empty line
% Is the first word "exit"?
        LDOU  s,a,0
        LDA   e,ExitW
5H      LDBU  c,s,0
        LDBU  t,e,0
        CMP   t,c,t
        BNZ   t,6F
        BZ    c,Done
        ADD   s,s,1
        ADD   e,e,1
        JMP   5B
6H      TRAP  0,Fork,0
        BZ    $255,Child
        BN    $255,Main         if we can't Fork, just go on
        TRAP  0,Wait,0
        JMP   Main
Child   LDA   $255,Argv
        TRAP  0,Exec,0          if it returns, it has failed
        LDA   $255,NoExec
        TRAP  0,Fputs,StdErr
        LDOU  $255,a,0
        TRAP  0,Fputs,StdErr
        LDA   $255,NewLine
        TRAP  0,Fputs,StdErr
        NEG   $255,0,1
        TRAP  0,Halt,0
Done    SET   $255,0
        TRAP  0,Halt,0
