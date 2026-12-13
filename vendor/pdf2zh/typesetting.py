"""Bounded layout for TrPaper's pdf2zh fork. All dimensions are PDF points."""

from dataclasses import dataclass

_OPEN = "（《〈「『【〔“‘([{"
_CLOSE = "，。！？：；、）》〉」』】〕”’…,.!?;:%)]}"


@dataclass(frozen=True, slots=True)
class Atom:
    # Width, ascent and descent at the original paragraph size. An inline
    # formula is one indivisible atom, including its superscripts and rules.
    text: str
    width: float
    font: str = ""
    formula: int | None = None
    ascent: float = 0
    descent: float = 0


@dataclass(slots=True)
class Line:
    atoms: list[Atom]
    x: float
    baseline: float
    width: float


def _breakable(left, right):
    if left.text in _OPEN or right.text in _CLOSE:
        return False
    # Prefer a word boundary, but allow hard wrapping a URL or long identifier.
    return not (left.text.isascii() and right.text.isascii()
                and left.text.isalnum() and right.text.isalnum())


def fit_lines(atoms, width, height, size, indent=0.0, leading=1.4):
    """Return scale and lines relative to the top left, never clip the string.

    Use the original size if it fits, then try smaller sizes with fresh line
    breaks. Merely reducing leading makes lines overlap and cannot fix width.
    """
    if not atoms or min(width, height, size) <= 0:
        return 1.0, []
    indent = min(max(0, indent), max(0, width - size))
    # The interpreter sets font descent to zero, so y0 is a baseline. Reserve
    # a full em of ink around it and extra room for raised/lowered math.
    ascent, descent = 0.88 * size, 0.12 * size
    gap = 0.16 * size

    def layout(scale):
        rows = []
        start = 0
        used = 0.0
        while start < len(atoms):
            while start < len(atoms) and atoms[start].text.isspace():
                start += 1
            if start == len(atoms):
                break
            inset = indent if not rows else 0.0
            capacity = (width - inset) / scale
            end = start
            advance = 0.0
            last_break = start
            while end < len(atoms):
                atom = atoms[end]
                if end > start and _breakable(atoms[end - 1], atom):
                    last_break = end
                if advance + atom.width > capacity + 1e-6:
                    break
                advance += atom.width
                end += 1
            if end == start:
                return None
            if end < len(atoms) and last_break > start:
                end = last_break
            row = atoms[start:end]
            start = end
            while row and row[-1].text.isspace():
                row.pop()
            up = max(ascent, max(a.ascent for a in row))
            down = max(descent, max(a.descent for a in row))
            if rows:
                used += gap
            rows.append(Line(row, inset, (used + up) * scale,
                             sum(a.width for a in row) * scale))
            used += up + down
            if used * scale > height + 1e-6:
                return None
        if len(rows) > 1:
            spare = max(0, height - used * scale) / (len(rows) - 1)
            extra = min(spare, max(0, (leading - 1.16) * size * scale))
            for index, row in enumerate(rows):
                row.baseline += index * extra
        elif rows and height <= 1.1 * size:
            rows[0].baseline += (height - used * scale) / 2
        return rows

    rows = layout(1.0)
    if rows is not None:
        return 1.0, rows
    # Keep a known fitting result even for narrow labels or a very long formula.
    low, high = 0.5, 1.0
    while (best := layout(low)) is None:
        high, low = low, low / 2
    for _ in range(10):
        mid = (low + high) / 2
        rows = layout(mid)
        if rows is None:
            high = mid
        else:
            low, best = mid, rows
    return low, best
