<p align="center">
  <img src="docs/images/trpaper.png" width="100%" alt="TrPaper · 为 Mac 设计的论文翻译工具">
</p>

<h1 align="center">TrPaper</h1>

<p align="center">
  <strong>整篇论文译成中文，图表留在原处。只想读懂一句？选中它就好。</strong>
</p>

<p align="center">
  <a href="README.en.md">English</a> ·
  <a href="#从源码安装">从源码安装</a> ·
  <a href="#划词翻译">划词翻译</a> ·
  <a href="#数据与隐私">数据与隐私</a> ·
  <a href="#常见问题">常见问题</a>
</p>

<p align="center">
  <a href="https://github.com/Arrrres2025/TrPaper/tags"><img alt="版本 3.3.4" src="https://img.shields.io/badge/TrPaper-3.3.4-1123c5?style=flat-square"></a>
  <img alt="macOS 13+ · Apple Silicon" src="https://img.shields.io/badge/macOS_13%2B-Apple_Silicon-212734?style=flat-square&amp;logo=apple">
  <img alt="DeepSeek Flash" src="https://img.shields.io/badge/DeepSeek-Flash-2762e9?style=flat-square">
  <a href="LICENSE"><img alt="AGPL-3.0" src="https://img.shields.io/badge/License-AGPL--3.0-415075?style=flat-square"></a>
</p>

TrPaper 是一个原生 macOS 应用。读英文论文时，可以把整篇 PDF 翻成简体中文，也可以留在浏览器或阅读器里，只翻译选中的一段。版面识别和排版在 Mac 上完成，文字翻译使用你自己的 DeepSeek API 额度。

**3.3.4** · 网页无法直接提供选区时，快捷键会尝试使用这次新复制的文字，直接显示译文，不再弹出确认框。[查看版本变化](https://github.com/Arrrres2025/TrPaper/compare/f346418...v3.3.4)

## 论文翻译

![在 TrPaper 中选择 Sampling.pdf，点击开始翻译，生成 Sampling-deepseek-layout-zh.pdf](docs/images/paper.png)

1. 拖入一份**有文字层的英文 PDF**，或点「选择 PDF…」。每次处理一份，最大 200 MB。
2. 点「开始翻译」。TrPaper 会识别栏位、图表和公式，分段翻译正文，再按原页位置放回中文。
3. 完成后点「在 Finder 中显示」。例如，`Sampling.pdf` 会生成 `~/Downloads/Sampling-deepseek-layout-zh.pdf`。同名时会追加 `-2`、`-3`，不覆盖原文件。

**需要对照原文时**，可以按原页码回查图表和公式。TrPaper 会先尝试换行，再按栏宽和段落高度调整字号，减少译文与插图重叠。复杂多栏、异常字体仍可能出现偏移，关键公式请对照原文。

**参考文献不必再翻一遍。** 识别到独立的 `References`、`Reference List`、`Bibliography`、`Works Cited` 或「参考文献」等标题后，标题及之后的内容（包括后续附录）会保留原文。非常规标题可能漏识别。

## 划词翻译

![选中一句英文，按住 Command 连按两次 C，鼠标附近的 TrPaper 浮窗显示中文译文](docs/images/selection.png)

首次使用，在 TrPaper 右上角点「划词翻译」→「打开辅助功能设置」，在系统设置中允许 TrPaper。**只翻译 PDF 不需要此权限。**

| 想做什么 | 怎么操作 |
| :--- | :--- |
| 翻译选区 | 在原应用选中文字，按住 <kbd>⌘</kbd>，快速连按 <kbd>C</kbd> <kbd>C</kbd>，间隔不超过 0.55 秒。 |
| 复制或收起 | 点「复制译文」或选取其中几句。点浮窗外即可收起，翻译中也可以取消。 |
| 手动输入 | 在 TrPaper 中按 <kbd>⌘</kbd> <kbd>2</kbd>，粘贴文字，按 <kbd>⌘</kbd> <kbd>Enter</kbd> 提交。 |
| 只留快捷键 | 关闭主窗口即可。点 Dock 图标恢复窗口；按 <kbd>⌘</kbd> <kbd>Q</kbd> 完全退出。 |

英文译成简体中文，中文译成英文。混排时按主句语义判断方向：例如「我们用 Transformer 做实验」会译成英文。每次最多 6,000 个 UTF-16 单元，长文请分段。

## 从源码安装

面向 **Apple Silicon Mac · macOS 13 或更新版本**。当前提供源码，不提供经过 Apple 公证的安装包。首次构建需要联网下载依赖、版面模型和中文字体。安装后可直接从「应用程序」打开，不用手动启动 Python 服务。

### 1. 准备构建环境

需要 Xcode Command Line Tools（未安装时运行 `xcode-select --install`）和 **Python 3.11**。以下命令在「终端」中运行：

```bash
git clone https://github.com/Arrrres2025/TrPaper.git
cd TrPaper
python3.11 -m venv .venv
```

### 2. 配置翻译密钥

在 [DeepSeek 开放平台](https://platform.deepseek.com/api_keys) 创建有可用额度的密钥。在仓库根目录运行：

```bash
cp -n .env.example .env
open -e .env
```

将 `DEEPSEEK_API_KEY=` 右侧的占位文字替换为自己的密钥，保存并关闭。也可以直接使用同名环境变量。不要把真实密钥贴进 Issue、截图或 Git 提交。

### 3. 构建、安装并打开

```bash
./build-worker.sh
./build-macos-app.sh --install
open /Applications/TrPaper.app
```

安装会替换 `/Applications/TrPaper.app`，并把密钥写入 macOS 钥匙串。已有版本请先完成正在运行的任务并退出。更新源码后重新执行上面的构建命令即可。

## 数据与隐私

- **本机处理**：PDF 的版面识别、文字提取和译文回填在本机完成。应用不把整份 PDF 作为附件上传给 DeepSeek；需要翻译的文本会发送给 DeepSeek，产生 API 费用。
- **快捷键**：单按 ⌘C 仍是正常复制。Safari、Chrome 等浏览器中，首次按键只记录剪贴板版本号。连按后优先读取选区；若网页未提供选区，才尝试读取本次发生变化的剪贴板文字并直接发送。网页可能改写复制内容，请勿对敏感信息使用快捷键。译文不会自动写入剪贴板。
- **本地存储**：`.env` 是本地明文文件，已从 Git 排除。当前 PDF 引擎还可能在 `~/.config/PDFMathTranslate/config.json` 保存包含密钥的配置，并在 `~/.cache/pdf2zh/` 缓存翻译段落。不要分享这些文件。划词翻译不保存本地历史。

## 常见问题

<details>
<summary><strong>为什么有的 PDF 翻译后还是原文？</strong></summary>

试着在原 PDF 中选中一行文字。纯扫描件只有图像，没有可提取的文本层；当前版本不内置 OCR，请先识别文字。若从参考文献开始保留原文，则是预期行为。

</details>

<details>
<summary><strong>按了快捷键没反应，或更新后又要求授权？</strong></summary>

确认 TrPaper 仍在运行，并按住 Command 不放，连续按两次 C。当前构建脚本使用本地临时签名；重新构建后，macOS 可能要求重新授权。可在「系统设置 → 隐私与安全性 → 辅助功能」移除旧项，再添加「应用程序」中的 TrPaper。钥匙串授权是独立的，请核对请求应用和密钥条目后再决定是否允许。

若网页禁止复制或未提供文字，提示约两秒后自动消失。此时可用「划词翻译」手动输入。

</details>

<details>
<summary><strong>想了解排版原理或参与开发？</strong></summary>

- [原生窗口](main.m) 管理拖放、钥匙串和工作进程；[划词控制器](QuickTranslation.m) 协调[取词](QuickSelection.m)、[翻译请求](QuickTranslator.m)和[浮窗](QuickPanel.m)。
- [PDF 工作进程](worker.py) 使用 DocLayout-YOLO 分析页面，定位参考文献边界。修改版 [pdf2zh](vendor/pdf2zh) 处理段落，[排版模块](vendor/pdf2zh/typesetting.py) 约束行宽和高度，[媒体恢复模块](translation_pdf_restore.py) 放回图表和公式。
- 修改 Python 后重新构建工作进程。若只修改原生 UI、已有 `worker-dist/`，可直接重新执行 `./build-macos-app.sh --install`。

运行离线排版测试：

```bash
PYTHONPATH=vendor .venv/bin/python -m unittest discover -s tests -p 'test_typesetting.py' -v
```

[其他离线测试](tests)覆盖快捷键、网页选区、自动翻译、浮窗关闭和模拟 API 响应。反馈问题时，请附上 macOS 版本、复现步骤及脱敏后的示例。

</details>

## 致谢与许可

TrPaper 的 PDF 翻译管线基于 **[PDFMathTranslate / pdf2zh 1.9.11](https://github.com/PDFMathTranslate/PDFMathTranslate)**。感谢上游维护者和所有贡献者开放版面解析与译文回填的实现。TrPaper 在此基础上加入了 macOS 原生交互、DeepSeek Flash、参考文献边界识别和中文排版调整。TrPaper 是独立项目，不代表上游团队。

本项目采用 [GNU AGPL v3](LICENSE)。参见[上游许可证](vendor/PDFMathTranslate-LICENSE)、[第三方说明](THIRD_PARTY_NOTICES.md)及[配图说明](docs/images/README.md)。
