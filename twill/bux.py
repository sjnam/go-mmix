#!/usr/bin/env python3
# Before a web of go-mmix is typeset with gtwill, write two .bux files in its
# directory. This is the twill/bux.py of go-sgb, adapted to this repository.
#
#   python3 twill/bux.py web source...     (called in the directory of the web)
#
# system.bux: For every go-mmix package that the web imports, the @$ lines of the
#   exported names (those that begin with an uppercase letter) in the .aux files of
#   all .gw files of that package. Go shows only the exported names of another
#   package, so these are sufficient. Labels and test functions are left out,
#   because others can't use them. When a package consists of several .gw files,
#   like mmmix, the unexported names of sibling webs are visible too; so we also
#   collect the names that are declared at package level (including the fields of
#   structures) in the .go files of the siblings. This filtering is necessary
#   because an .aux file contains local variables as well. A name used without a
#   qualifier refers to a sibling, so the definition of a sibling wins over that of
#   an imported package (as with mmixpipe's Octa = mmixarith.Octa and the Octa of
#   mmixio). Otherwise, if two places define the same name differently, that name is
#   discarded altogether. Since gtwill doesn't know about types, no reference is
#   better than a wrong one.
#
# <web>.bux: The hints for that web in twill/hints.txt. They give meanings to the
#   names that appear in |...| in the commentary but aren't defined by the code
#   (mostly names of the C originals).
#
# gtwill reads system.bux, then the web's own definitions, then <web>.bux. So the
# web's own definitions win over imported ones, and the hints win over both. The two
# files are generated, so they aren't committed.
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HINTS = os.path.join(ROOT, 'twill', 'hints.txt')
SECTION = re.compile(r'@[ *\t\n]')


def die(msg):
    sys.exit('twill/bux.py: ' + msg)


def webs_in(d):
    """The names of the webs in directory d (relative to ROOT)."""
    return sorted(f[:-3] for f in os.listdir(os.path.join(ROOT, d))
                  if f.endswith('.gw') and f != 'boilerplate.gw')


def webdir(stem):
    for d in sorted(os.listdir(ROOT)) + ['.']:
        if os.path.exists(os.path.join(ROOT, d, stem + '.gw')):
            return os.path.join(ROOT, d)
    die('cannot find the web %s' % stem)


def lines_by_section(path, out=None, n=None):
    """(section number, line) for each line of a web. Sections of files included
    with @i are counted too."""
    if out is None:
        out, n = [], [0]
    for ln in open(path, encoding='utf-8'):
        if ln.startswith('@i '):
            inc = ln[3:].strip().strip('"')
            lines_by_section(os.path.join(os.path.dirname(path), inc), out, n)
            continue
        if SECTION.match(ln):
            n[0] += 1
        out.append((n[0], ln))
    return out


def title(stem):
    w = open(os.path.join(webdir(stem), stem + '.gw'), encoding='utf-8').read()
    m = re.search(r'\\def\\title\{((?:[^{}]|\{[^{}]*\})*)\}', w)
    return m.group(1) if m else stem


def aux_lines(stem):
    path = os.path.join(webdir(stem), stem + '.aux')
    if not os.path.exists(path):
        die('%s is missing: make twill first runs gtwill on every web to make it' % path)
    return [l.rstrip('\n') for l in open(path, encoding='utf-8') if l.startswith('@$')]


def toplevel(stem):
    """The names declared at package level in the .go file of web stem, including
    the names in var, const, and type groups and the fields of structures. We don't
    look inside function bodies."""
    path = os.path.join(webdir(stem), stem + '.go')
    if not os.path.exists(path):
        die('%s is missing: do a make tangle first' % path)
    names, block = set(), False
    for ln in open(path, encoding='utf-8'):
        ln = ln.split('//')[0].rstrip()
        if not ln:              # blank, or a //line directive between parts
            continue
        if not ln.startswith('\t'):
            m = (re.match(r'func (?:\([^)]*\) )?(\w+)', ln) or
                 re.match(r'(?:type|var|const) (\w+)', ln))
            if m:
                names.add(m.group(1))
            block = bool(re.match(r'(?:var|const|type) *\($|type \w+ struct \{$', ln))
        elif block:
            m = re.match(r'\t(\w+(?:, *\w+)*)\b', ln)
            if m:
                names |= set(re.split(r', *', m.group(1)))
    return names


def system_bux(stem, srcs):
    here = os.path.relpath(webdir(stem), ROOT)
    pkgs = set()
    for s in srcs:
        pkgs |= set(re.findall(r'"github\.com/sjnam/go-mmix/(\w+)"', open(s, encoding='utf-8').read()))
    pkgs.discard(here)
    lines, prog = [], {}

    def take(name, l):
        if l.endswith('\\twilllabel@>') or re.match(r'@\$(Test|Benchmark|Example|Fuzz)', l):
            return
        where = re.sub(r'\}\d*$', '}', l.split(' ', 2)[1])
        if name in prog and prog[name] != where:
            prog[name] = None
        elif name not in prog:
            prog[name] = where
            lines.append((name, l))

    if here != '.':
        for w in webs_in(here):
            if w == stem:
                continue
            top = toplevel(w)
            for l in aux_lines(w):
                name = l.split(' ', 1)[0][2:]
                if name in top:
                    take(name, l)
    sibling = set(prog)
    for p in sorted(pkgs):
        for w in webs_in(p):
            for l in aux_lines(w):
                name = l.split(' ', 1)[0][2:]
                if re.match(r'[A-Z]', name) and name not in sibling:
                    take(name, l)
    return [l for name, l in lines if prog[name]]


def typeset(exprs):
    """Typeset pieces of Go source with gweave to get their \\PB{...}s. The types
    that this repository defines get an @s, so that they come out bold."""
    if not exprs:
        return []
    types = set()
    for d, _, fs in os.walk(ROOT):
        for f in fs:
            if f.endswith('.gw'):
                types |= set(re.findall(r'(?m)^\s*type\s+([A-Za-z_]\w*)',
                                        open(os.path.join(d, f), encoding='utf-8').read()))
    tmp = tempfile.mkdtemp()
    with open(os.path.join(tmp, 'x.gw'), 'w', encoding='utf-8') as f:
        f.write('@i %s/boilerplate.gw\n' % ROOT)
        f.writelines('@s %s int\n' % t for t in sorted(types))
        f.write('@* x.\n')
        f.writelines('|%s|\\par\n' % e for e in exprs)
    subprocess.run(['gweave', 'x.gw'], cwd=tmp, check=True, capture_output=True)
    tex = open(os.path.join(tmp, 'x.tex'), encoding='utf-8').read()
    out, i = [], 0
    while (i := tex.find('\\PB{', i)) >= 0:
        j, depth = i + 3, 0
        while True:
            depth += {'{': 1, '}': -1}.get(tex[j], 0)
            if depth == 0:
                break
            j += 1
        out.append(tex[i:j + 1])
        i = j + 1
    if len(out) != len(exprs):
        die('gweave made %d \\PBs from %d expressions' % (len(out), len(exprs)))
    return out


def hints_for(stem):
    rows, cur = [], None
    for ln in open(HINTS, encoding='utf-8'):
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        if ln.startswith('== '):
            cur = ln[3:].strip()
        elif cur == stem:
            rows.append(ln.split(None, 2))
    return rows


def in_bars(name, line):
    """Does the name appear as a word inside |...| (also in comments of the code)?"""
    pat = re.compile(r'(?<![\w])' + re.escape(name) + r'(?![\w])')
    return any(pat.search(span) for span in line.split('|')[1::2])


def location(stem, name, loc, secs):
    """The place of a hint, in gtwill's form. A bare § means the first section where
    the name appears; with §12 we check that it really appears there. Another web can
    be given too, as in mmixal§."""
    if loc.startswith('"'):
        return loc
    other, _, num = loc.partition('§')
    web = other or stem
    ss = secs if web == stem else lines_by_section(os.path.join(webdir(web), web + '.gw'))
    hits = [n for n, l in ss if n > 0 and in_bars(name, l)]
    if not hits:
        die('%s: %s does not appear in |...| in %s' % (stem, name, web))
    if num and int(num) not in hits:
        die('%s: %s does not appear in %s §%s (it does in %s)' % (stem, name, web, num, hits))
    return '{%s}%s' % (title(web), num or hits[0])


def hint_bux(stem, srcs):
    secs = []
    for s in srcs:
        if s.endswith('.gw'):
            secs = lines_by_section(s)
    rows = hints_for(stem)
    exprs = [m[1:] for _, _, m in rows if m[0] in '=:']
    pbs = iter(typeset(exprs))
    out = []
    for name, loc, mean in rows:
        if mean.startswith('aux:'):
            got = [l for l in aux_lines(mean[4:]) if l.startswith('@$%s ' % name)]
            if not got:
                die('%s: %s.aux has no %s' % (stem, mean[4:], name))
            out.append(got[0])
            continue
        tex = '\\zip' if mean == '-' else ('=' if mean[0] == '=' else '') + next(pbs)
        out.append('@$%s %s %s@>' % (name, location(stem, name, loc, secs), tex))
    return out


def main():
    if len(sys.argv) < 3:
        die('usage: bux.py web source...')
    stem, srcs = sys.argv[1], sys.argv[2:]
    head = '%% This file was made by twill/bux.py. To change it, change %s.\n'
    with open('system.bux', 'w', encoding='utf-8') as f:
        f.write(head % 'the .gw files of the imported packages')
        f.writelines(l + '\n' for l in system_bux(stem, srcs))
    with open(stem + '.bux', 'w', encoding='utf-8') as f:
        f.write(head % 'twill/hints.txt')
        f.writelines(l + '\n' for l in hint_bux(stem, srcs))


main()
