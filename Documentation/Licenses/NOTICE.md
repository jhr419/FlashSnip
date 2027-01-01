# FlashSnip 1.1.1 · Source and attribution

FlashSnip 以独立名称发行，和 PixPin、macshot 及各依赖项目没有官方合作关系。PixPin 仅作为公开功能与操作习惯的参考。包内不含 PixPin 可执行文件、图标、账户数据或原版手册。示例图片由 FlashSnip 自有测试程序绘制。

## Application

FlashSnip is an independently modified version of [macshot](https://github.com/sw33tLie/macshot/tree/01bff4022cfd67945d59bf0891dc6ef93c772801) by sw33tLie and contributors. Base revision 01bff4022cfd67945d59bf0891dc6ef93c772801. Modifications through 2026-12-31 UTC. The FlashSnip application and its modifications are provided under the GNU General Public License, version 3. See LICENSE in the source and License-GPL.txt in Licenses. This software comes without warranty, including the implied warranties of merchantability and fitness for a particular purpose.

Release 1.1.1 separates the optional formula weights from the app and source tree. It adds a local importer, SHA-256 verification, documentation and integration checks.

Release 1.1.0 refreshes branding, shortcut settings, documentation and action examples. It retains legacy script aliases and project identifiers.

Release 1.0.1 adds contextual pin menus, silent double-click dismissal, external blue pin shadows, aligned macOS shortcuts, and new event and rendering checks.

Changes include new artwork and identity, native Chinese desktop interface and settings, local-only build configuration, ScreenCaptureKit capture paths, irregular selections, expanded annotations, pin types and groups, history, scrolling and streaming export, recording controls and editing, recovery, OCR and document tools, local formula processing, collage, shortcuts, scripts, tests and build tooling. The original project's application identity, distribution channels, accounts, update infrastructure and signing keys are not used. This distribution provides the corresponding source for this build alongside the disk image in FlashSnip-1.1.1-source.zip. Keep the source and notices available to anyone to whom you redistribute the disk image.

## Image codecs

This software is based in part on the work of the Independent JPEG Group.

* [libjpeg-turbo 3.2.1](https://github.com/libjpeg-turbo/libjpeg-turbo/tree/3.2.1) by the libjpeg-turbo project and contributors. Include README.ijg and License-libjpeg-turbo.md.
* [libpng 1.6.59](https://github.com/pnggroup/libpng/tree/v1.6.59) by the PNG Reference Library Authors and contributors. See License-libpng.txt.
* [libwebp 1.6.0](https://chromium.googlesource.com/webm/libwebp/+/refs/tags/v1.6.0/) including libwebpmux and libsharpyuv, © Google Inc. and contributors. See License-WebP.txt and Patents-WebP.txt.

The original archive files are included under Vendor/Sources. Vendor/rebuild-codecs.sh builds the static Apple Silicon libraries and SDK headers. No changes are made to the upstream codec code. Apple system frameworks, including zlib, are supplied by macOS.

## On-device text recognition

* [PaddleOCR](https://github.com/PaddlePaddle/PaddleOCR) and PP-OCR by the PaddlePaddle authors, Apache License 2.0. The separate FlashSnipReader executable uses the PP-OCRv6 small text detector and recognizer. See License-PaddleOCR.txt.
* [RapidOCR](https://github.com/RapidAI/RapidOCR), © 2021 RapidOCR Authors, Apache License 2.0. See License-RapidOCR.txt. The two ONNX models in Vendor/TextReader are the unmodified PP-OCRv6_det_small.onnx and PP-OCRv6_rec_small.onnx supplied with [rapidocr 3.10.1](https://pypi.org/project/rapidocr/3.10.1/) (rapidocr-3.10.1-py3-none-any.whl, SHA-256 2ee479ab844a802aaffb22b8dd3ae05b5a5f73094578cfdd533c16bf8431a31d). Their hashes are recorded in Vendor/TextReader-SHA256SUMS. TextReader/read.mm provides a new native implementation of input normalization, detection, connected components, oriented regions and CTC decoding for these models. Python, PaddlePaddle and the RapidOCR package are not runtime dependencies.
* Apple's Vision framework provides a separate recognition path, including document layout on supported systems. Apple frameworks are not redistributed.

## Formula recognition and typesetting

* [RapidLaTeXOCR](https://github.com/RapidAI/RapidLaTeXOCR), © 2023 RapidAI. The independent Objective-C++ command line helper in Formula/recognize.mm adapts model preprocessing, iterative inference and token handling. It uses Apple Accelerate, Core Graphics and ONNX Runtime. The upstream repository and the LICENSE in rapid-latex-ocr 0.0.9 contain the MIT license in License-Rapid.txt. The package metadata also lists Apache-2.0. Both the original wheel and its metadata are included for reference. See License-MathJax.txt for the full Apache-2.0 text.
* [LaTeX-OCR](https://github.com/lukas-blecher/LaTeX-OCR), © 2021 Lukas Blecher. See License-LaTeXOCR.txt. The [pretrained model release](https://github.com/RapidAI/RapidLaTeXOCR/releases/tag/v0.0.0) supplies encoder.onnx, decoder.onnx, image_resizer.onnx and tokenizer.json, used as distributed without training or modification. These four files are not distributed by FlashSnip. Users may obtain them separately from the author and import them locally.
* [ONNX Runtime 1.22.0](https://github.com/microsoft/onnxruntime/releases/tag/v1.22.0), © Microsoft Corporation. The unmodified arm64 runtime and C/C++ headers included in Vendor/Formula/Runtime are from onnxruntime-osx-arm64-1.22.0.tgz. This library is used in the separate formula and text recognition helper processes. See License-ONNX.txt, ThirdPartyNotices-ONNX.txt and Privacy-ONNX.md. [Runtime source at f2174028](https://github.com/microsoft/onnxruntime/tree/f217402897f40ebba457e2421bc0a4702771968e).
* [MathJax 3.2.2](https://www.npmjs.com/package/mathjax/v/3.2.2), MathJax Consortium, Apache License 2.0. The unmodified packaged component es5/tex-svg.js is included as FlashSnip/MathJax.txt and loaded into a local WebKit document. See License-MathJax.txt and [upstream source](https://github.com/mathjax/MathJax-src/tree/3.2.2).

The independent dependencies remain under their respective licenses. The archive includes the app project, the helper programs' preferred source, build scripts, test source, text OCR model files, headers and the redistributable binaries needed for an offline build. Apple's Xcode tools, operating system, system language packs and proprietary frameworks are not bundled.

## Model distribution record

The two PP-OCRv6 ONNX files match both SHA-256 values in section 6 of [RapidOCR's model license record](https://github.com/RapidAI/RapidOCR/blob/main/python/MODEL_LICENSES.md). RapidOCR converted the PaddleOCR weights to ONNX. This package makes no further changes. Copyright Baidu and the applicable PaddleOCR rights holders. Apache License 2.0 is included in License-PaddleOCR.txt. The model authors do not endorse this application.

Optional formula recognition uses a user-provided copy of RapidLaTeXOCR v0.0.0. The code licenses above do not grant any additional rights to external weights. Consult the upstream terms before downloading or redistributing them. Vendor/OptionalFormula-SHA256SUMS lists the expected files and their hashes. The published app never requests or downloads these files automatically.
