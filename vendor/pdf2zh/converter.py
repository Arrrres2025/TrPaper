import concurrent.futures
import logging
import re
import unicodedata
from functools import lru_cache
from string import Template
from typing import Dict

import numpy as np
from pdfminer.converter import PDFConverter
from pdfminer.layout import LTChar, LTFigure, LTLine, LTPage
from pdfminer.pdffont import PDFCIDFont, PDFUnicodeNotDefined
from pdfminer.pdfinterp import PDFGraphicState, PDFResourceManager
from pdfminer.utils import apply_matrix_pt, mult_matrix
from pymupdf import Font
from tenacity import retry, stop_after_attempt, wait_fixed

from pdf2zh.typesetting import Atom, fit_lines
from pdf2zh.translator import (
    AnythingLLMTranslator,
    ArgosTranslator,
    AzureOpenAITranslator,
    AzureTranslator,
    BaseTranslator,
    BingTranslator,
    DeepLTranslator,
    DeepLXTranslator,
    DeepseekTranslator,
    DifyTranslator,
    GeminiTranslator,
    GoogleTranslator,
    GrokTranslator,
    GroqTranslator,
    MiniMaxTranslator,
    ModelScopeTranslator,
    OllamaTranslator,
    OpenAIlikedTranslator,
    OpenAITranslator,
    QwenMtTranslator,
    SiliconTranslator,
    TencentTranslator,
    XinferenceTranslator,
    ZhipuTranslator,
    X302AITranslator,
)

log = logging.getLogger(__name__)


class PDFConverterEx(PDFConverter):
    def __init__(
        self,
        rsrcmgr: PDFResourceManager,
    ) -> None:
        PDFConverter.__init__(self, rsrcmgr, None, "utf-8", 1, None)

    def begin_page(self, page, ctm) -> None:
        # 重载替换 cropbox
        x0, y0, x1, y1 = page.cropbox
        x0, y0 = apply_matrix_pt(ctm, (x0, y0))
        x1, y1 = apply_matrix_pt(ctm, (x1, y1))
        mediabox = (0, 0, abs(x0 - x1), abs(y0 - y1))
        self.cur_item = LTPage(page.pageno, mediabox)

    def end_page(self, page):
        # 重载返回指令流
        return self.receive_layout(self.cur_item)

    def begin_figure(self, name, bbox, matrix) -> None:
        # 重载设置 pageid
        self._stack.append(self.cur_item)
        self.cur_item = LTFigure(name, bbox, mult_matrix(matrix, self.ctm))
        self.cur_item.pageid = self._stack[-1].pageid

    def end_figure(self, _: str) -> None:
        # 重载返回指令流
        fig = self.cur_item
        assert isinstance(self.cur_item, LTFigure), str(type(self.cur_item))
        self.cur_item = self._stack.pop()
        self.cur_item.add(fig)
        return self.receive_layout(fig)

    def render_char(
        self,
        matrix,
        font,
        fontsize: float,
        scaling: float,
        rise: float,
        cid: int,
        ncs,
        graphicstate: PDFGraphicState,
    ) -> float:
        # 重载设置 cid 和 font
        try:
            text = font.to_unichr(cid)
            assert isinstance(text, str), str(type(text))
        except PDFUnicodeNotDefined:
            text = self.handle_undefined_char(font, cid)
        textwidth = font.char_width(cid)
        textdisp = font.char_disp(cid)
        item = LTChar(
            matrix,
            font,
            fontsize,
            scaling,
            rise,
            text,
            textwidth,
            textdisp,
            ncs,
            graphicstate,
        )
        self.cur_item.add(item)
        item.cid = cid  # hack 插入原字符编码
        item.font = font  # hack 插入原字符字体
        item.source_style = (fontsize, scaling, rise)
        return item.adv


class Paragraph:
    def __init__(self, first):
        self.x = self.x0 = self.x1 = first.x0
        self.y0, self.y1 = first.y0, first.y1
        self.size = first.size
        self.glyphs = []


def _separate_blocks(prev, current, size):
    """Model boxes can span columns; undetected text shares one class."""
    em = max(prev.size, current.size, size, 1.0)
    dy = current.y0 - prev.y0
    if dy > 0.85 * em or dy < -1.85 * em:
        return True
    if abs(dy) < 0.45 * em:
        return current.x0 - prev.x1 > 1.65 * em or prev.x0 - current.x1 > 1.65 * em
    return False


def _free_space_below(p, occupied):
    """Borrow at most one line of verified whitespace within this column."""
    h, w = occupied.shape
    end = min(h, int(p.y0 - 0.12 * p.size))
    start = max(0, int(end - 1.35 * p.size))
    left, right = max(0, int(p.x0)), min(w, int(np.ceil(p.x1)))
    if end <= start or right <= left:
        return 0.0
    obstacles = occupied[start:end, left:right].any(axis=1).nonzero()[0]
    available = end - start if not obstacles.size else end - start - obstacles[-1] - 1
    return max(0, available - max(1.5, p.size * 0.18))


# fmt: off
class TranslateConverter(PDFConverterEx):
    def __init__(
        self,
        rsrcmgr,
        vfont: str = None,
        vchar: str = None,
        thread: int = 0,
        layout={},
        lang_in: str = "",
        lang_out: str = "",
        service: str = "",
        noto_name: str = "",
        noto: Font = None,
        envs: Dict = None,
        prompt: Template = None,
        ignore_cache: bool = False,
    ) -> None:
        super().__init__(rsrcmgr)
        self.vfont = vfont
        self.vchar = vchar
        self.thread = thread
        self.layout = layout
        self.noto_name = noto_name
        self.noto = noto
        self.translator: BaseTranslator = None
        # e.g. "ollama:gemma2:9b" -> ["ollama", "gemma2:9b"]
        param = service.split(":", 1)
        service_name = param[0]
        service_model = param[1] if len(param) > 1 else None
        if not envs:
            envs = {}
        self.reference_page = int(envs.get("TRPAPER_REFERENCE_PAGE", -1) or -1)
        self.reference_y_top = float(envs.get("TRPAPER_REFERENCE_Y_TOP", -1) or -1)
        for translator in [GoogleTranslator, BingTranslator, DeepLTranslator, DeepLXTranslator, OllamaTranslator, XinferenceTranslator, AzureOpenAITranslator,
                           OpenAITranslator, ZhipuTranslator, ModelScopeTranslator, SiliconTranslator, GeminiTranslator, AzureTranslator, TencentTranslator, DifyTranslator, AnythingLLMTranslator, ArgosTranslator, GrokTranslator, GroqTranslator, DeepseekTranslator, MiniMaxTranslator, OpenAIlikedTranslator, QwenMtTranslator, X302AITranslator]:
            if service_name == translator.name:
                self.translator = translator(lang_in, lang_out, service_model, envs=envs, prompt=prompt, ignore_cache=ignore_cache)
        if not self.translator:
            raise ValueError("Unsupported translation service")

    def receive_layout(self, ltpage: LTPage):
        # 段落
        sstk: list[str] = []            # 段落文字栈
        pstk: list[Paragraph] = []      # 段落属性栈
        vbkt: int = 0                   # 段落公式括号计数
        # 公式组
        vstk: list[LTChar] = []         # 公式符号组
        vlstk: list[LTLine] = []        # 公式线条组
        vfix: float = 0                 # 公式纵向偏移
        # 公式组栈
        var: list[list[LTChar]] = []    # 公式符号组栈
        varl: list[list[LTLine]] = []   # 公式线条组栈
        varf: list[float] = []          # 公式纵向偏移栈
        # 全局
        lstk: list[LTLine] = []         # 全局线条栈
        xt: LTChar = None               # 上一个字符
        xt_cls: int = -1                # 上一个字符所属段落，保证无论第一个字符属于哪个类别都可以触发新段落
        vmax: float = ltpage.width / 4  # 行内公式最大宽度

        def vflag(font: str, char: str):    # 匹配公式（和角标）字体
            if isinstance(font, bytes):     # 不一定能 decode，直接转 str
                try:
                    font = font.decode('utf-8')  # 尝试使用 UTF-8 解码
                except UnicodeDecodeError:
                    font = ""
            font = font.split("+")[-1]      # 字体名截断
            if re.match(r"\(cid:", char):
                return True
            # 基于字体名规则的判定
            if self.vfont:
                if re.match(self.vfont, font):
                    return True
            else:
                if re.match(                                            # latex 字体
                    r"(CM[^R]|MS.M|XY|MT|BL|RM|EU|LA|RS|LINE|LCIRCLE|TeX-|rsfs|txsy|wasy|stmary|.*Mono|.*Code|.*Ital|.*Sym|.*Math)",
                    font,
                ):
                    return True
            # 基于字符集规则的判定
            if self.vchar:
                if re.match(self.vchar, char):
                    return True
            else:
                if (
                    char
                    and char != " "                                     # 非空格
                    and (
                        unicodedata.category(char[0])
                        in ["Lm", "Mn", "Sk", "Sm", "Zl", "Zp", "Zs"]   # 文字修饰符、数学符号、分隔符号
                        or ord(char[0]) in range(0x370, 0x400)          # 希腊字母
                    )
                ):
                    return True
            return False

        ############################################################
        # A. 原文档解析
        for child in ltpage:
            if isinstance(child, LTChar):
                cur_v = False
                layout = self.layout[ltpage.pageid]
                # ltpage.height 可能是 fig 里面的高度，这里统一用 layout.shape
                h, w = layout.shape
                # 读取当前字符在 layout 中的类别
                cx = min(w - 1, max(0, int((child.x0 + child.x1) / 2)))
                cy = min(h - 1, max(0, int((child.y0 + child.y1) / 2)))
                cls = layout[cy, cx]
                # A model box can end a few points before the final letter.
                # Keep a contiguous word on one baseline together, but never
                # extend into protected media (0) or a different text box.
                if (cls == 1 and xt_cls > 1 and xt is not None
                        and abs(xt.y0 - child.y0) < 0.15 * child.size
                        and abs(child.x0 - xt.x1) < 0.15 * child.size
                        and not xt.get_text().isspace()
                        and not child.get_text().isspace()):
                    cls = xt_cls
                # 锚定文档中 bullet 的位置
                if child.get_text() == "•":
                    cls = 0
                if (xt is not None and cls == xt_cls and cls != 0
                        and _separate_blocks(xt, child, pstk[-1].size)
                        and (not vstk or abs(xt.y0 - child.y0) > pstk[-1].size)):
                    xt_cls = -1
                # 判定当前字符是否属于公式
                if (                                                                                        # 判定当前字符是否属于公式
                    cls == 0                                                                                # 1. 类别为保留区域
                    or (cls == xt_cls and len(sstk[-1].strip()) > 1 and child.size < pstk[-1].size * 0.79)  # 2. 角标字体，有 0.76 的角标和 0.799 的大写，这里用 0.79 取中，同时考虑首字母放大的情况
                    or vflag(child.fontname, child.get_text())                                              # 3. 公式字体
                    or (child.matrix[0] == 0 and child.matrix[3] == 0)                                      # 4. 垂直字体
                ):
                    cur_v = True
                # 判定括号组是否属于公式
                if not cur_v:
                    if vstk and child.get_text() == "(":
                        cur_v = True
                        vbkt += 1
                    if vbkt and child.get_text() == ")":
                        cur_v = True
                        vbkt -= 1
                if (                                                        # 判定当前公式是否结束
                    not cur_v                                               # 1. 当前字符不属于公式
                    or cls != xt_cls                                        # 2. 当前字符与前一个字符不属于同一段落
                    # or (abs(child.x0 - xt.x0) > vmax and cls != 0)        # 3. 段落内换行，可能是一长串斜体的段落，也可能是段内分式换行，这里设个阈值进行区分
                    # 禁止纯公式（代码）段落换行，直到文字开始再重开文字段落，保证只存在两种情况
                    # A. 纯公式（代码）段落（锚定绝对位置）sstk[-1]=="" -> sstk[-1]=="{v*}"
                    # B. 文字开头段落（排版相对位置）sstk[-1]!=""
                    or (sstk[-1] != "" and abs(child.x0 - xt.x0) > vmax)    # 因为 cls==xt_cls==0 一定有 sstk[-1]==""，所以这里不需要再判定 cls!=0
                ):
                    if vstk:
                        if (                                                # 根据公式右侧的文字修正公式的纵向偏移
                            not cur_v                                       # 1. 当前字符不属于公式
                            and cls == xt_cls                               # 2. 当前字符与前一个字符属于同一段落
                            and child.x0 > max([vch.x0 for vch in vstk])    # 3. 当前字符在公式右侧
                        ):
                            vfix = vstk[0].y0 - child.y0
                        if sstk[-1] == "":
                            xt_cls = -1 # 禁止纯公式段落（sstk[-1]=="{v*}"）的后续连接，但是要考虑新字符和后续字符的连接，所以这里修改的是上个字符的类别
                        sstk[-1] += f"{{v{len(var)}}}"
                        var.append(vstk)
                        varl.append(vlstk)
                        varf.append(vfix)
                        vstk = []
                        vlstk = []
                        vfix = 0
                # 当前字符不属于公式或当前字符是公式的第一个字符
                if not vstk:
                    if cls == xt_cls:               # 当前字符与前一个字符属于同一段落
                        if child.x0 > xt.x1 + 1:    # 添加行内空格
                            sstk[-1] += " "
                        elif child.x1 < xt.x0:      # 添加换行空格并标记原文段落存在换行
                            sstk[-1] += " "
                    else:                           # 根据当前字符构建一个新的段落
                        sstk.append("")
                        pstk.append(Paragraph(child))
                pstk[-1].glyphs.append(child)
                if not cur_v:                                               # 文字入栈
                    if (                                                    # 根据当前字符修正段落属性
                        child.size > pstk[-1].size                          # 1. 当前字符比段落字体大
                        or len(sstk[-1].strip()) == 1                       # 2. 当前字符为段落第二个文字（考虑首字母放大的情况）
                    ) and child.get_text() != " ":                          # 3. 当前字符不是空格
                        pstk[-1].size = child.size
                    sstk[-1] += child.get_text()
                else:                                                       # 公式入栈
                    if (                                                    # 根据公式左侧的文字修正公式的纵向偏移
                        not vstk                                            # 1. 当前字符是公式的第一个字符
                        and cls == xt_cls                                   # 2. 当前字符与前一个字符属于同一段落
                        and child.x0 > xt.x0                                # 3. 前一个字符在公式左侧
                    ):
                        vfix = child.y0 - xt.y0
                    vstk.append(child)
                # 更新段落边界，因为段落内换行之后可能是公式开头，所以要在外边处理
                pstk[-1].x0 = min(pstk[-1].x0, child.x0)
                pstk[-1].x1 = max(pstk[-1].x1, child.x1)
                pstk[-1].y0 = min(pstk[-1].y0, child.y0)
                pstk[-1].y1 = max(pstk[-1].y1, child.y1)
                # 更新上一个字符
                xt = child
                xt_cls = cls
            elif isinstance(child, LTFigure):   # 图表
                pass
            elif isinstance(child, LTLine):     # 线条
                layout = self.layout[ltpage.pageid]
                # ltpage.height 可能是 fig 里面的高度，这里统一用 layout.shape
                h, w = layout.shape
                # 读取当前线条在 layout 中的类别
                cx, cy = np.clip(int(child.x0), 0, w - 1), np.clip(int(child.y0), 0, h - 1)
                cls = layout[cy, cx]
                if vstk and cls == xt_cls:      # 公式线条
                    vlstk.append(child)
                else:                           # 全局线条
                    lstk.append(child)
            else:
                pass
        # 处理结尾
        if vstk:    # 公式出栈
            sstk[-1] += f"{{v{len(var)}}}"
            var.append(vstk)
            varl.append(vlstk)
            varf.append(vfix)

        ############################################################
        # B. 段落翻译
        log.debug("\n==========[SSTACK]==========\n")

        @retry(wait=wait_fixed(1), stop=stop_after_attempt(3), reraise=True)
        def worker(item: tuple[int, str]):  # 多线程翻译
            paragraph_index, s = item
            if not s.strip() or re.match(r"^\{v\d+\}$", s):  # 空白和公式不翻译
                return s
            if self.reference_page == int(ltpage.pageid) and self.reference_y_top >= 0:
                # Markdown/layout bboxes use top-left coordinates, while
                # PDFMiner paragraphs use bottom-left coordinates. Skip the
                # References heading itself and every paragraph below it.
                cutoff_y = self.layout[ltpage.pageid].shape[0] - self.reference_y_top
                paragraph_top = float(pstk[paragraph_index].y1)
                tolerance = max(4.0, float(pstk[paragraph_index].size) * 0.5)
                if paragraph_top <= cutoff_y + tolerance:
                    return s
            try:
                new = self.translator.translate(s)
                return new
            except BaseException as e:
                if log.isEnabledFor(logging.DEBUG):
                    log.exception(e)
                else:
                    log.exception(e, exc_info=False)
                raise e
        with concurrent.futures.ThreadPoolExecutor(
            max_workers=self.thread
        ) as executor:
            news = list(executor.map(worker, enumerate(sstk)))

        ############################################################
        # C. 新文档排版
        def raw_string(fcur: str, cstk: str):  # 编码字符串
            if fcur == self.noto_name:
                return "".join(["%04x" % self.noto.has_glyph(ord(c)) for c in cstk])
            elif isinstance(self.fontmap[fcur], PDFCIDFont):  # 判断编码长度
                return "".join(["%04x" % ord(c) for c in cstk])
            else:
                return "".join(["%02x" % ord(c) for c in cstk])

        def text_op(font, size, x, y, encoded):
            return f"/{font} {size:f} Tf 1 0 0 1 {x:f} {y:f} Tm [<{encoded}>] TJ "

        def rule_op(line, scale=1.0, dx=0.0, dy=0.0):
            (x, y), (end_x, end_y) = line.pts[:2]
            return (f"ET q 1 0 0 1 {dx+x*scale:f} {dy+y*scale:f} cm [] 0 d 0 J "
                    f"{line.linewidth*scale:f} w 0 0 m {(end_x-x)*scale:f} "
                    f"{(end_y-y)*scale:f} l S Q BT ")

        def original_glyph(ch, scale=1.0, dx=0.0, dy=0.0):
            font = self.fontid[ch.font]
            size, stretch, rise = ch.source_style
            a, b, c, d, x, y = ch.matrix
            x, y = dx + (x + c * rise) * scale, dy + (y + d * rise) * scale
            return (f"/{font} {size*scale:f} Tf {a*stretch:f} {b*stretch:f} "
                    f"{c:f} {d:f} {x:f} {y:f} Tm [<{raw_string(font, chr(ch.cid))}>] TJ ")

        @lru_cache(maxsize=4096)
        def measure(ch):
            try:
                if self.fontmap["tiro"].to_unichr(ord(ch)) == ch:
                    return "tiro", self.fontmap["tiro"].char_width(ord(ch))
            except (KeyError, PDFUnicodeNotDefined, ValueError, OverflowError):
                pass
            return self.noto_name, self.noto.char_lengths(ch, 1)[0]

        # Treat the ink of a formula as a unit. Measure and paint with exactly
        # the same origin, offsets and scale, including fraction rules.
        pattern = re.compile(r"\{\s*v\s*(\d+(?:\s+\d+)*)\s*\}", re.I)

        def formula_ids(text):
            return [int("".join(m[1].split())) for m in pattern.finditer(text)]

        def atoms_for(text, size):
            atoms = []
            origins = {}
            pos = 0
            for m in pattern.finditer(text):
                for ch in text[pos:m.start()]:
                    font, advance = measure(ch)
                    atoms.append(Atom(ch, advance * size, font))
                pos = m.end()
                vid = int("".join(m[1].split()))
                glyphs = var[vid]
                rules = varl[vid]
                ox = min(g.x0 for g in glyphs)
                right = max(g.x1 for g in glyphs)
                oy = glyphs[0].y0 - varf[vid]
                top = max(g.y0 + 0.88 * g.size for g in glyphs)
                bottom = min(g.y0 - 0.12 * g.size for g in glyphs)
                for rule in rules:
                    ox, right = min(ox, rule.x0), max(right, rule.x1)
                    top, bottom = max(top, rule.y1), min(bottom, rule.y0)
                origins[vid] = ox, oy
                atoms.append(Atom(m[0], right - ox, formula=vid,
                                  ascent=top - oy, descent=oy - bottom))
            for ch in text[pos:]:
                font, advance = measure(ch)
                atoms.append(Atom(ch, advance * size, font))
            return atoms, origins

        if not pstk and not lstk:
            return ""
        occupied = self.layout[ltpage.pageid] == 0
        for p in pstk:
            # Mark all source paragraphs before laying out any translations,
            # even if the PDF streams draw the next paragraph first.
            y0 = max(0, int(p.y0 - 0.12 * p.size))
            y1 = max(0, int(np.ceil(p.y1 - 0.12 * p.size)))
            occupied[y0:y1, max(0, int(p.x0)):max(0, int(np.ceil(p.x1)))] = True
        for rule in lstk:
            occupied[max(0, int(rule.y0)-1):max(0, int(rule.y1)+2),
                     max(0, int(rule.x0)):max(0, int(rule.x1)+1)] = True

        ops = []
        for paragraph, source, translated in zip(pstk, sstk, news):
            translated = re.sub(r"\s+", " ", translated or "").strip()
            ids = formula_ids(source)
            width = paragraph.x1 - paragraph.x0
            height = paragraph.y1 - paragraph.y0
            if (not translated or translated == re.sub(r"\s+", " ", source).strip()
                    or min(width, height, paragraph.size) <= 0
                    or sorted(ids) != sorted(formula_ids(translated))
                    or any(i >= len(var) for i in ids)):
                # Do not reflow references, charts, standalone equations or
                # a translation with missing / duplicated math placeholders.
                ops.extend(original_glyph(g) for g in paragraph.glyphs)
                for vid in ids:
                    if vid < len(varl):
                        ops.extend(rule_op(l) for l in varl[vid] if l.linewidth < 5)
                continue

            atoms, origins = atoms_for(translated, paragraph.size)
            scale, lines = fit_lines(atoms, width, height, paragraph.size,
                                     paragraph.x - paragraph.x0)
            if scale < 0.88 and isinstance(ltpage, LTPage):
                extra = _free_space_below(paragraph, occupied)
                if extra > 0:
                    bigger, trial = fit_lines(atoms, width, height + extra,
                                              paragraph.size, paragraph.x - paragraph.x0)
                    if bigger > scale + 0.02:
                        scale, lines = bigger, trial
            # PDFMiner's descent is zeroed in pdfinterp: y0 is the lowest
            # baseline, not the bottom of the ink. Top-align shorter translations.
            top = paragraph.y1 - 0.12 * paragraph.size
            for line in lines:
                x = paragraph.x0 + line.x
                y = top - line.baseline
                buffer = []
                start = x
                font = None
                for a in line.atoms:
                    if buffer and (a.formula is not None or a.font != font):
                        ops.append(text_op(font, paragraph.size * scale, start, y,
                                           raw_string(font, "".join(buffer))))
                        buffer.clear()
                    if a.formula is not None:
                        ox, oy = origins[a.formula]
                        dx, dy = x - ox * scale, y - oy * scale
                        ops.extend(original_glyph(g, scale, dx, dy) for g in var[a.formula])
                        ops.extend(rule_op(l, scale, dx, dy) for l in varl[a.formula]
                                   if l.linewidth < 5)
                    else:
                        if not buffer:
                            font, start = a.font, x
                        buffer.append(a.text)
                    x += a.width * scale
                if buffer:
                    ops.append(text_op(font, paragraph.size * scale, start, y,
                                       raw_string(font, "".join(buffer))))

        ops.extend(rule_op(line) for line in lstk if line.linewidth < 5)
        return f"BT {''.join(ops)}ET "
