<p align="center">
  <img src="docs/images/trpaper.png" width="100%" alt="TrPaper · Academic translation for Mac">
</p>

<h1 align="center">TrPaper</h1>

<p align="center"><strong>Translate a whole paper into Chinese, or just the sentence under your cursor.</strong></p>

<p align="center">
  <a href="README.md">简体中文</a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="#translate-a-selection">Shortcuts</a> ·
  <a href="#privacy-and-costs">Privacy</a> ·
  <a href="#troubleshooting">Troubleshooting</a>
</p>

<p align="center">
  <a href="https://github.com/Arrrres2025/TrPaper/tags"><img alt="TrPaper 3.3.4" src="https://img.shields.io/badge/TrPaper-3.3.4-1123c5?style=flat-square"></a>
  <img alt="macOS 13+ · Apple Silicon" src="https://img.shields.io/badge/macOS_13%2B-Apple_Silicon-212734?style=flat-square&amp;logo=apple">
  <img alt="DeepSeek Flash" src="https://img.shields.io/badge/DeepSeek-Flash-2762e9?style=flat-square">
  <a href="LICENSE"><img alt="AGPL-3.0" src="https://img.shields.io/badge/License-AGPL--3.0-415075?style=flat-square"></a>
</p>

TrPaper is a native macOS app with a Chinese interface. It translates English research PDFs into Simplified Chinese, or translates selected text in either direction without leaving your reader. Page analysis and typesetting run on your Mac. Translation uses your own DeepSeek API account.

**New in 3.3.4** · If a browser can't expose a selection directly, TrPaper can translate fresh text copied by the shortcut without an extra confirmation step. [Compare versions](https://github.com/Arrrres2025/TrPaper/compare/f346418...v3.3.4)

## Translate a paper

![Choose Sampling.pdf and start translation to create Sampling-deepseek-layout-zh.pdf](docs/images/paper.png)

1. Drop an English PDF onto the window, or click **选择 PDF…** (Choose PDF). Use one file at a time, up to 200 MB, with a selectable text layer.
2. Click **开始翻译** (Start translation). TrPaper identifies columns, figures and equations, translates paragraphs, and fits the Chinese text back onto the original pages.
3. Click **在 Finder 中显示** (Show in Finder). For example, `Sampling.pdf` becomes `~/Downloads/Sampling-deepseek-layout-zh.pdf`. Name collisions add a numeric suffix, starting at `-2`.

The layout engine wraps text before reducing font size. It aims to keep figures, tables and equations in place so you can cross-check them by page number. Unusual fonts and complex columns can still shift. Verify important equations against the original.

Once TrPaper detects a standalone heading such as *References*, *Reference List*, *Bibliography* or *Works Cited*, it leaves that section and everything after it, including any subsequent appendices, in the original language. Nonstandard headings may go undetected.

## Translate a selection

![An English sentence about sampling density and its Chinese translation in a native floating panel](docs/images/selection.png)

For the global shortcut, click **划词翻译** (Translate selection) → **打开辅助功能设置** (Open Accessibility Settings), then authorize TrPaper. PDF translation alone does not require Accessibility access.

| Action | How |
| :--- | :--- |
| Translate selected text | Hold <kbd>⌘</kbd> and press <kbd>C</kbd> twice within 0.55 seconds. |
| Copy or dismiss | Click **复制译文** or select part of the result. Click outside to dismiss, even while translating. |
| Enter text manually | In TrPaper, press <kbd>⌘</kbd> <kbd>2</kbd>, paste your text, then press <kbd>⌘</kbd> <kbd>Enter</kbd>. |
| Keep just the shortcut | Close the main window. Click the Dock icon to bring it back, or quit with <kbd>⌘</kbd> <kbd>Q</kbd>. |

English becomes Simplified Chinese and Chinese becomes English. Mixed-language selections follow the main sentence: “我们用 Transformer 做实验” is translated into English. The limit is 6,000 UTF-16 code units per selection.

## Build from source

**Apple Silicon · macOS 13 or later · Python 3.11 · Xcode Command Line Tools**. This is a source release, not a notarized installer. The first build downloads dependencies, a layout model and a Chinese font. Once installed, the app runs from Applications without a separate Python service.

Install the command line tools with `xcode-select --install` if needed. With Python 3.11 available, run:

```bash
git clone https://github.com/Arrrres2025/TrPaper.git
cd TrPaper
python3.11 -m venv .venv
cp -n .env.example .env
open -e .env
```

Set `DEEPSEEK_API_KEY` to your own [DeepSeek API key](https://platform.deepseek.com/api_keys) and save the file. You can also supply the key as an environment variable. Finish any active jobs and quit an existing copy before installing.

```bash
./build-worker.sh
./build-macos-app.sh --install
open /Applications/TrPaper.app
```

Installation replaces `/Applications/TrPaper.app` and writes the key to macOS Keychain. To rebuild after pulling source changes, repeat the build and install commands.

## Privacy and costs

- **Documents**: The PDF stays on your Mac. Text for translation is sent to DeepSeek, not the whole file as an attachment. API usage is billed to your account.
- **Selections**: A single ⌘C still copies normally. In supported browsers such as Safari and Chrome, TrPaper notes the clipboard change count on the first press. After a double press it prefers the accessibility selection. If unavailable, it may automatically send newly copied text from that gesture. Sites can modify copied text, so avoid sensitive content. Results are not automatically written to the clipboard.
- **Local files**: The ignored `.env` file is plain text. The PDF engine may also write settings containing the key to `~/.config/PDFMathTranslate/config.json` and cache translated paragraphs in `~/.cache/pdf2zh/`. Do not share these files. Quick translation does not save a local history.

## Troubleshooting

<details>
<summary><strong>Why did a scanned paper stay in English?</strong></summary>

Try selecting a line in the source PDF. Image-only scans need OCR before importing. TrPaper does not currently include an OCR fallback.

</details>

<details>
<summary><strong>The shortcut stopped working after an update.</strong></summary>

Keep TrPaper running and hold Command throughout both presses. Local builds use ad hoc signing, so macOS may ask for authorization again after a rebuild. In System Settings → Privacy & Security → Accessibility, remove the old entry and add the installed TrPaper again if needed. Keychain has its own access prompt.

If no usable selection or fresh copy is available, a brief notice disappears after about two seconds. Use manual input instead.

</details>

<details>
<summary><strong>Developer notes and offline tests</strong></summary>

[AppKit](main.m) manages file drops, Keychain and the worker. The [selection controller](QuickTranslation.m) coordinates [text capture](QuickSelection.m), [translation](QuickTranslator.m) and the [panel](QuickPanel.m). The [worker](worker.py) uses DocLayout-YOLO and the bundled [pdf2zh](vendor/pdf2zh) engine for layout analysis, [typesetting](vendor/pdf2zh/typesetting.py) and [media restoration](translation_pdf_restore.py).

```bash
PYTHONPATH=vendor .venv/bin/python -m unittest discover -s tests -p 'test_typesetting.py' -v
```

The [native tests](tests) cover the shortcut, browser selection, automatic translation, panel dismissal and mocked API responses. Please use sanitized examples in bug reports.

</details>

## Acknowledgments and license

TrPaper builds on **[PDFMathTranslate / pdf2zh 1.9.11](https://github.com/PDFMathTranslate/PDFMathTranslate)**. Thank you to its maintainers and contributors for open-sourcing the PDF translation engine. TrPaper adds a native macOS interface, DeepSeek Flash integration, reference-section detection and adjustments to Chinese typesetting. It is an independent project, not an official distribution of PDFMathTranslate.

[GNU AGPL v3](LICENSE) · [Upstream license](vendor/PDFMathTranslate-LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md) · [Artwork notes](docs/images/README.md)
