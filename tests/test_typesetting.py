"""Run from TrPaper with PYTHONPATH=vendor python3 -m unittest discover -s tests."""

import unittest

from pdf2zh.typesetting import Atom, fit_lines


class TypesettingTests(unittest.TestCase):
    def check_fit(self, atoms, width, height, indent=0):
        scale, lines = fit_lines(atoms, width, height, size=10, indent=indent)
        self.assertGreater(scale, 0)
        self.assertLessEqual(scale, 1)
        self.assertEqual([a for a in atoms if not a.text.isspace()],
                         [a for line in lines for a in line.atoms if not a.text.isspace()])
        bottom = 0
        for line in lines:
            self.assertGreaterEqual(line.x, 0)
            self.assertLessEqual(line.x + line.width, width + 1e-5)
            upper = max(8.8, *(a.ascent for a in line.atoms))
            lower = max(1.2, *(a.descent for a in line.atoms))
            self.assertGreaterEqual(line.baseline - upper * scale + 1e-5, bottom)
            bottom = line.baseline + lower * scale
            self.assertLessEqual(bottom, height + 1e-5)
        return scale, lines

    def test_full_size_when_space_allows(self):
        scale, rows = self.check_fit([Atom("字", 10)] * 9, 50, 22, indent=10)
        self.assertEqual(scale, 1)
        self.assertEqual([line.x for line in rows], [10, 0])

    def test_overlong_heading_in_one_line_box(self):
        scale, _ = self.check_fit([Atom("字", 10)] * 17, 100, 10)
        self.assertLess(scale, 1)

    def test_dense_body_keeps_leading(self):
        scale, rows = self.check_fit([Atom("字", 10)] * 135, 200, 40)
        self.assertGreater(len(rows), 1)
        for prev, cur in zip(rows, rows[1:]):
            self.assertGreaterEqual(cur.baseline - prev.baseline + 1e-5, 11.6 * scale)

    def test_superscripts_and_fraction_remain_one_unit(self):
        math = Atom("{v0}", 47, formula=0, ascent=14, descent=5)
        self.check_fit([Atom("字", 10)] * 4 + [math, Atom("。", 10)], 55, 26)

    def test_long_identifier_and_narrow_label(self):
        self.check_fit([Atom(c, 5) for c in "abc123" * 13], 34, 28)
        self.check_fit([Atom("图", 10)], 2, 10)

    def test_punctuation_and_words(self):
        _, rows = self.check_fit([Atom(c, 10) for c in "实验结果，见（图一）"], 40, 42)
        for row in rows:
            self.assertNotIn(row.atoms[0].text, "，）")
            self.assertNotEqual(row.atoms[-1].text, "（")
        _, rows = self.check_fit([Atom(c, 5) for c in "ABC DEF"], 25, 22)
        self.assertEqual(["".join(a.text for a in row.atoms) for row in rows], ["ABC", "DEF"])


if __name__ == "__main__":
    unittest.main()
