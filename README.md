<p align="center">
  <img src="Documentation/Images/icon.png" width="104" height="104" alt="FlashSnip">
</p>
<h1 align="center">FlashSnip</h1>
<p align="center"><strong>截一块屏幕，贴在手边。用完双击，随时找回。</strong></p>
<p align="center">原生 macOS 截图、贴图、录屏和文字识别工具 · Apple Silicon · macOS 15+</p>
<p align="center">
  <a href="https://github.com/jhr419/FlashSnip/releases/download/v1.1.1/FlashSnip-1.1.1-arm64.dmg"><strong>下载 Mac 安装包</strong></a> ·
  <a href="https://github.com/jhr419/FlashSnip/releases/latest">版本说明</a> ·
  <a href="https://github.com/jhr419/FlashSnip/releases/download/v1.1.1/FlashSnip-1.1.1-source.zip">完整源码</a> ·
  <a href="BUILD.md">自行构建</a>
</p>

![FlashSnip 截图选区，底部可直接标注，右侧可贴图、识别和录制](Documentation/Images/selected.png)

## 第一次使用

1. 从 [Releases](https://github.com/jhr419/FlashSnip/releases/latest) 下载 **arm64.dmg**，把 FlashSnip 拖到「应用程序」。弹出磁盘映像，再启动应用。
2. 按 <kbd>⌃</kbd> <kbd>1</kbd> 开始截图。首次使用时按提示授予[屏幕录制权限](https://support.apple.com/zh-cn/guide/mac-help/mchld6aa7d23/mac)。若系统提示重新打开应用，请退出后重启。
3. 框选一块内容。按 <kbd>Return</kbd> 复制，或按 <kbd>⌘</kbd> <kbd>T</kbd> 直接贴在桌面上。也可以按 <kbd>⌃</kbd> <kbd>2</kbd> 贴出剪贴板中的图片或文字。

> [!IMPORTANT]
> 当前提供 **Apple Silicon Mac** 版本，界面为简体中文。应用采用本机临时签名，未使用 Developer ID 签名，未经 Apple 公证。若 macOS 无法验证开发者，请先确认下载来源并核对校验值，再参考 [Apple 打开说明](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)。也可以[从源码构建](BUILD.md)。

## 把参考资料留在当前窗口旁

写报告时，把数据表贴在编辑器旁，拖动空白处调整位置，滚轮缩放，按住 ⌘ 滚动可调整透明度。蓝色边缘在深浅背景上都容易辨认，复制或保存图片时不会带上边框。

![同一张桌面贴图在浅色和深色背景下的蓝色边缘](Documentation/Images/pin-edges.png)

贴图表面没有按钮。**右键**打开操作菜单，可原位标注、分组或开启鼠标穿透。双击未锁定的贴图即可关闭，按 <kbd>⌃</kbd> <kbd>3</kbd> 恢复上一次关闭的普通贴图。实时窗口贴图和关闭历史记录后的贴图无法恢复。

## 从画面到可编辑的内容

| 标注与讲解 | 表格与文字识别 |
| :--- | :--- |
| ![箭头、序号、圆环和局部放大](Documentation/Images/detail-canvas.png) | ![从截图识别中英文表格并选中单元格](Documentation/Images/grid-reading.png) |
| 用序号、箭头、局部放大和文字说明标出重点。保存可编辑项目，回来继续修改。 | 通过 Apple Vision 或内置 PP-OCR 在本机识别中英文。选中表格区域，复制单元格或导出 Excel。 |
| **录屏与剪辑** | **拼图与排版** |
| ![录制回放、时间线与键鼠提示](Documentation/Images/movie-player.png) | ![表格、公式和色卡的自由拼图](Documentation/Images/board.png) |
| 录制选区，沿时间线裁剪、变速、添加字幕或按键提示，导出 MP4、GIF、动态 PNG 或 WebP。 | 把剪贴板图片、贴图和本地文件放到同一画布，调整对齐、间距与背景。 |

<details>
<summary><strong>论文与文档 · 从公式图片提取 LaTeX</strong></summary>

手动输入 LaTeX 可直接预览和复制。**图片转公式**与文档中的自动公式提取需要额外导入模型。普通文字识别、表格和录屏无需此步骤。

1. 在「快捷键与偏好 → 识别与翻译 → 公式识别」点击「上游下载页」，或打开 [RapidLaTeXOCR v0.0.0](https://github.com/RapidAI/RapidLaTeXOCR/releases/tag/v0.0.0)。
2. 查看上游条款，在 Assets 中下载 `models.zip`（约 156 MiB）。点击「导入模型…」，选择原始 ZIP 或解压后的 `models` 文件夹。FlashSnip 会逐一[校验四个文件](Vendor/OptionalFormula-SHA256SUMS)，导入后可离线识别。
3. 框选公式按 <kbd>⇧</kbd> <kbd>F</kbd>，逐行校对，复制 LaTeX 或 MathML。识别文档可按 <kbd>⇧</kbd> <kbd>E</kbd>，对照原文后导出 Markdown、Word 或 PDF。

![识别多行公式并校对源码](Documentation/Images/equations-all.png)

</details>

## 常用快捷键

⌃ 表示 Control，⌥ 表示 Option，⇧ 表示 Shift，⌘ 表示 Command。

| 使用时机 | 按键 | 操作 |
| --- | --- | --- |
| 全局 | ⌃1 / ⌥1 | 截图 / 自定义或延时截图 |
| 全局 | ⌃⌥1 | 框选后立即复制 |
| 全局 | ⌃2 / ⌃3 | 贴出剪贴板内容 / 恢复上一张贴图 |
| 全局 | ⌃⇧2 | 隐藏或显示全部贴图 |
| 全局 | ⌃ + 反引号 / ⌥2 | 切换贴图组 / 关闭当前组未锁定的贴图 |
| 框选后 | L / G | 滚动长截图 / 录屏 |
| 框选后 | ⇧C / ⌥Q | 识别文字并复制 / 翻译 |
| 贴图上 | Y | 显示或隐藏蓝色边缘 |

按键被占用时，在「快捷键与偏好 → 全局快捷键」重新检测或改键。详细操作见应用内「使用指南」或 DMG 中的「说明与许可」。

## 隐私与权限

- 无需账号。截图、贴图和 OCR 在本机处理。麦克风、摄像头、辅助功能和输入监控按所用功能授权。
- 翻译依赖系统语言包。打开外部链接、下载模型、使用同步目录或执行自定义脚本可能涉及网络访问。运行导入的脚本前请先检查内容。
- 截图历史和可编辑项目可能保留未遮挡的原图。分享前请核对敏感区域，导出合成后的图片。
- 从旧版升级时请先退出旧应用。继续兼容原有的 `.pinloom` 项目、`.pinloomconfig` 配置和脚本调用名。

## 开发与许可

[构建与测试](BUILD.md) · [问题反馈](https://github.com/jhr419/FlashSnip/issues) · [第三方声明](NOTICE.md) · [GPL v3](LICENSE)

FlashSnip 基于 [sw33tLie 和贡献者的 macshot](https://github.com/sw33tLie/macshot/tree/01bff4022cfd67945d59bf0891dc6ef93c772801) 独立开发，应用及修改以 GPL v3 发布。第三方依赖保留各自的许可。提交问题时请注明 macOS 版本、芯片、复现步骤和预期结果，并移除截图中的个人信息。
