#!/usr/bin/env python3
"""Generate assets/styles/techporch.generated.css: TechPorch recolours of Car Coop's hard-coded colours.

Car Coop's stylesheets use a --cc-* token block, but many rules also carry hard-coded pinks, purples and
gradients. Rather than edit those files (which makes upstream merges painful), this reads them, maps every
off-palette colour to the TechPorch palette, and writes only the changed declarations as overrides
(same selector, same !important, loaded after). Re-run after pulling upstream CSS:

    python3 scripts/gen-techporch-overrides.py

Rules for the "classic" theme are left alone (an opt-in look). Idempotent; no network.
"""
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = ['app.css', 'calendar.css', 'car-show.css', 'messageboard.css', 'parking.css']
OUT = ROOT / 'assets/styles/techporch.generated.css'

# rgb triples (r, g, b) of Car Coop's pinks, purples and blues -> TechPorch (teal / cream / bark) triples
RGB = {
    (245, 181, 234): (240, 235, 229),  # pink wash
    (198, 238, 255): (204, 251, 241),  # pale blue wash -> teal-100
    (214, 167, 203): (224, 214, 204),  # pink border -> bark-200
    (232, 199, 223): (224, 214, 204),
    (247, 217, 241): (240, 235, 229),
    (255, 248, 253): (250, 248, 245),
    (255, 247, 253): (250, 248, 245),
    (94, 43, 168): (15, 118, 110),  # purple -> teal
    (212, 59, 184): (15, 118, 110),  # magenta
    (255, 120, 222): (94, 234, 212),  # dark-mode pink -> teal-300
    (122, 29, 104): (15, 118, 110),
    (22, 74, 99): (11, 94, 90),
    (158, 133, 154): (92, 66, 54),  # dark-mode borders
    (36, 18, 44): (35, 28, 23),  # dark purples -> dark bark
    (30, 16, 38): (35, 28, 23),
    (47, 24, 55): (44, 31, 26),
    (49, 16, 95): (44, 31, 26),
    (83, 64, 79): (61, 46, 38),
    (110, 82, 108): (92, 66, 54),
    (214, 190, 210): (196, 181, 168),
    (99, 198, 243): (20, 184, 166),
    (23, 13, 30): (26, 20, 18),
    (245, 223, 241): (240, 235, 229),
    (37, 21, 37): (44, 31, 26),
}
HEX = {
    '#7a1d68': '#0f766e', '#59368a': '#0b5e5a', '#4f1b7d': '#0a4f4b', '#5a1c8a': '#0b5e5a',
    '#140919': '#0f3f3c', '#261130': '#0a2c2a', '#120818': '#0a2c2a', '#281334': '#0f3f3c',
    '#5b114c': '#0a2c2a', '#f5dff1': '#f0ebe5', '#d6bed2': '#c4b5a8', '#cbb8c8': '#c4b5a8',
    '#fff8fd': '#faf8f5', '#fdf2fb': '#f3efe9', '#ff78de': '#5eead4', '#9d1f85': '#0b5e5a',
    '#251525': '#2c1f1a', '#d43bb8': '#0f766e', '#78d9ff': '#fbbf24',
    '#110915': '#140e0c', '#160d1d': '#1a1412', '#24122c': '#231c17', '#2f1837': '#2c1f1a', '#31105f': '#0a2c2a',
    '#41206f': '#0a4f4b', '#5e2ba8': '#0f766e', '#d6a7cb': '#c4b5a8', '#e8c7df': '#e0d6cc', '#f7d9f1': '#f0ebe5',
    '#fdf7fc': '#faf8f5', '#fff7fd': '#faf8f5',
}


def map_value(v: str) -> str:
    def rgba(m):
        fn, r, g, b, rest = m.group(1), int(m.group(2)), int(m.group(3)), int(m.group(4)), m.group(5)
        t = RGB.get((r, g, b))
        if not t:
            return m.group(0)
        return f'{fn}({t[0]}, {t[1]}, {t[2]}{rest})'

    v = re.sub(r'(rgba?)\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*((?:,\s*[\d.]+\s*)?)\)', rgba, v)
    return re.sub(r'#[0-9a-fA-F]{6}\b', lambda m: HEX.get(m.group(0).lower(), m.group(0)), v)


def strip_comments(s: str) -> str:
    return re.sub(r'/\*.*?\*/', '', s, flags=re.S)


def parse(s: str, i: int = 0, depth: int = 0):
    """Return (items, next_index). item = ('rule', selector, [(prop, value)]) | ('at', header, items)."""
    items = []
    n = len(s)
    while i < n:
        j = i
        while j < n and s[j] not in '{};':
            j += 1
        if j >= n:
            break
        if s[j] == '}':
            return items, j + 1
        if s[j] == ';':  # @import etc.
            i = j + 1
            continue
        head = s[i:j].strip()
        if head.startswith('@media') or head.startswith('@supports'):
            inner, i = parse(s, j + 1, depth + 1)
            items.append(('at', head, inner))
        elif head.startswith('@'):  # @font-face, @keyframes: skip the block
            k, lvl = j + 1, 1
            while k < n and lvl:
                lvl += (s[k] == '{') - (s[k] == '}')
                k += 1
            i = k
        else:
            k = s.index('}', j)
            body = s[j + 1:k]
            decls = []
            for d in re.split(r';(?![^()]*\))', body):
                if ':' in d:
                    p, v = d.split(':', 1)
                    decls.append((p.strip(), v.strip()))
            items.append(('rule', head, decls))
            i = k + 1
    return items, i


def lift(sel: str) -> str:
    """One more class of specificity, so these win over any rule of Car Coop's, wherever its stylesheet is linked."""
    out = []
    for s in re.split(r',\s*(?![^()\[]*[\)\]])', sel):
        s = s.strip()
        if s == ':root':
            out.append('html:root')
        elif s.startswith('html'):
            out.append('html:root' + s[4:])
        else:
            out.append(':root ' + s)
    return ',\n'.join(out)


def emit(items, indent=''):
    out = []
    for it in items:
        if it[0] == 'rule':
            _, sel, decls = it
            if 'data-theme="classic"' in sel:
                continue
            changed = [(p, v) for p, v in decls if not p.startswith('--cc-') and map_value(v) != v]
            if not changed:
                continue
            body = ''.join(f'{indent}    {p}: {map_value(v)};\n' for p, v in changed)
            out.append(f'{indent}{lift(sel)} {{\n{body}{indent}}}\n')
        else:
            inner = emit(it[2], indent + '    ')
            if inner:
                out.append(f'{indent}{it[1]} {{\n' + ''.join(inner) + f'{indent}}}\n')
    return out


def main():
    parts = ['/* GENERATED by scripts/gen-techporch-overrides.py from Car Coop\'s own CSS. Do not edit; re-run the script. */\n']
    for name in SRC:
        css = strip_comments((ROOT / 'assets/styles' / name).read_text())
        items, _ = parse(css)
        blocks = emit(items)
        parts.append(f'\n/* from {name}: {len(blocks)} rules recoloured */\n')
        parts.extend(blocks)
    OUT.write_text(''.join(parts))
    print(f'wrote {OUT.relative_to(ROOT)} ({OUT.stat().st_size} bytes)')


if __name__ == '__main__':
    main()
