# Makefile for go-mmix, a translation of Knuth's MMIXware into GWEB (Go).
#
#   make            # tangle + go vet + go test
#   make tangle     # each .gw -> .go (+ _test.go)
#   make doc        # typeset each .gw as a .pdf (with luatex)
#   make twill      # typeset .pdf files in book form with gtwill, with a
#                   # mini-index on every right-hand page
#   make intro      # user guides from the front parts of the assembler and
#                   # the simulator (*-intro.pdf)
#   make nnix       # the NNIX kernel nnix/nnix.mmo (loaded by mmmix -k) and
#                   # the shell nnix/sh.mmo
#   make test       # go vet + go test
#   make clean      # remove the files made by typesetting (the .gw files stay)
#
# The .gw files are the primary sources. The .go files are committed too, so
# that the packages can be used with go get and go install.

GTANGLE ?= gtangle
GWEAVE  ?= gweave
GTWILL  ?= gtwill
REFSORT ?= gtwill-refsort
LUATEX  ?= luatex
MUTOOL  ?= mutool
WARNS   := 'Overfull\|Underfull\|Error\|Missing\|Undefined'

# The directories of the packages (libraries and commands).
PKGS := mmixarith abstime mmixal mmotype mmixio mmixsim mmmix nnixfs

# The .gw files of each directory. If nothing is said, there's just one .gw
# file, with the same name as the directory.
WEBS_mmmix := mmixpipe mmixconfig mmixmem mmmix
webs = $(or $(WEBS_$(1)),$(1))
# Documents without code, which are typeset but not tangled. They aren't
# packages, so they are in the root directory.
DOCONLY := mmixdoc
DOCS := $(foreach p,$(PKGS),$(foreach w,$(call webs,$(p)),$(p)/$(w))) $(addprefix ./,$(DOCONLY))

.PHONY: all tangle doc twill intro nnix test clean $(PKGS) mmixsim-abstime mmmix-abstime
.DEFAULT_GOAL := all

all: tangle test

tangle: $(PKGS)

$(PKGS):
	cd $@ && for w in $(call webs,$@); do $(GTANGLE) $$w.gw || exit 1; done

# The original's rN contains the time of compilation. As Knuth's Makefile makes
# a new abstime.h, we make a new abstime.go whenever a simulator is tangled.
mmixsim: mmixsim-abstime
mmixsim-abstime: abstime
	go run ./abstime main > mmixsim/abstime.go
mmmix: mmmix-abstime
mmmix-abstime: abstime
	go run ./abstime main > mmmix/abstime.go

test:
	go vet ./...
	go test ./...

# gweave and gtwill ask the Go type checker which names are types and constants.
# The checker reads the .go files, so do a make tangle first if a .gw file has
# changed. With nonstopmode, luatex doesn't stop at errors but puts them all into
# the .log. The number of warnings (Overfull, Underfull, Error, Missing, Undefined)
# must be 0. When luatex dies of a fatal error, the log has only a lowercase
# `error', which WARNS doesn't catch; so we also look to see if there's a PDF that
# isn't older than the .tex file.
NO_PDF = [ ! -s $$w.pdf ] || [ $$w.tex -nt $$w.pdf ]

doc:
	@for d in $(DOCS); do \
	  p=$${d%/*}; w=$${d#*/}; \
	  (cd $$p && $(GWEAVE) $$w.gw || exit 1; \
	   $(LUATEX) --interaction=nonstopmode $$w.tex >/dev/null; \
	   if $(NO_PDF); then echo "$${d#./}.pdf was not made (see $$w.log)"; \
	   else printf '%s: %s typesetting warnings\n' $${d#./} \
	     $$(grep -ac $(WARNS) $$w.log); fi) || exit 1; \
	done

# The original MMIXware book (LNCS 1750) was typeset with CTWILL, and gtwill is
# the GWEB counterpart: gtwill writes .tex and .aux files; the first pass of TeX
# writes the entries of the mini-indexes to .mref; gtwill-refsort sorts them
# alphabetically into .smref; and the second pass of TeX reads that, making the
# mini-indexes. An old .smref refers to pages that no longer exist, so we remove
# it before the first pass. The output has the same name as that of gweave
# (foo.tex, foo.pdf), so make doc and make twill overwrite each other's results.
# This is called in the directory of the web, with the path and the name of the
# web in the shell variables d and w. A mini-index entry whose meaning wasn't found
# is printed as ??? (\uninitialized), so we count those too.
TWILL_TEX = rm -f $$w.smref; \
	  $(LUATEX) --interaction=nonstopmode $$w.tex >/dev/null; \
	  $(REFSORT) < $$w.mref > $$w.smref && \
	  $(LUATEX) --interaction=nonstopmode $$w.tex >/dev/null; \
	  if $(NO_PDF); then echo "$${d\#./}.pdf was not made (see $$w.log)"; \
	  else printf '%s: %s typesetting warnings, %s ???\n' $${d\#./} \
	    `grep -ac $(WARNS) $$w.log` `grep -c '\\uninitialized' $$w.smref`; fi

# Before gtwill processes a web, twill/bux.py writes system.bux (the names from
# imported packages and sibling webs) and <web>.bux (the hints of
# twill/hints.txt) in its directory. Those two files explain what is chosen and
# how. A web borrows from the .aux files of other webs, which might come later in
# the list; so we first run gtwill once on every web, to make the .aux files. That
# run is silent unless it fails, because the second one repeats its messages.
BUX = python3 $(CURDIR)/twill/bux.py

twill:
	@for d in $(DOCS); do \
	  p=$${d%/*}; w=$${d#*/}; \
	  out=$$(cd $$p && $(GTWILL) $$w.gw 2>&1) || { echo "$$out" >&2; exit 1; }; \
	done
	@for d in $(DOCS); do \
	  p=$${d%/*}; w=$${d#*/}; \
	  (cd $$p && $(BUX) $$w $$w.gw && $(GTWILL) $$w.gw >/dev/null && \
	   { $(TWILL_TEX); }) || exit 1; \
	done

# Knuth's Makefile used dvips -pp to extract pages 0--13 of mmixal.dvi and pages
# 0--8 of mmix-sim.dvi as user guides. The pages are different in our
# translation, so instead of page numbers we give the number of the first starred
# section after the guide; the page where that section begins is read from the
# .toc, and we take everything before that page. (A starred section always begins
# a new page.) The page with the table of contents (N, the last page) is
# appended, as in the original.
INTRO := mmixal/mmixal:27 mmixsim/mmixsim:8
intro:
	@for e in $(INTRO); do \
	  d=$${e%:*}; s=$${e#*:}; p=$${d%/*}; w=$${d#*/}; \
	  (cd $$p && \
	   { [ $$w.pdf -nt $$w.gw ] && [ $$w.toc -nt $$w.gw ] || \
	     { $(GWEAVE) $$w.gw >/dev/null && \
	       luatex --interaction=nonstopmode $$w.tex >/dev/null; }; } && \
	   n=$$(sed -n "s/^\\\\Tline{0}{$$s}{.*}{\([0-9]*\)}$$/\1/p" $$w.toc) && \
	   [ -n "$$n" ] && \
	   $(MUTOOL) merge -o $$w-intro.pdf $$w.pdf 1-$$((n-1)),N && \
	   echo "$$p/$$w-intro.pdf: pages 1--$$((n-1)) and the table of contents") || exit 1; \
	done

# The comments of the kernel make its lines long, so we enlarge the input buffer
# of mmixal.
nnix:
	go run ./mmixal -b 250 -o nnix/nnix.mmo nnix/nnix.mms
	go run ./mmixal -b 250 -o nnix/sh.mmo nnix/sh.mms

# The file golang.pdf isn't made by typesetting; it's the picture that marks the
# translator's additions (see boilerplate.gw).
clean:
	rm -f *.tex *.idx *.scn *.toc *.log *.dvi $(filter-out golang.pdf,$(wildcard *.pdf))
	rm -f */*.tex */*.idx */*.scn */*.toc */*.log */*.pdf */*.dvi
	rm -f *.aux *.mref *.smref *.bux */*.aux */*.mref */*.smref */*.bux  # make twill
