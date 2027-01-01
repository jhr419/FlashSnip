# 构建 FlashSnip

[返回项目首页](README.md)

## 从源码构建

使用 Apple Silicon Mac 和完整 Xcode。运行目标为 macOS 15 或更高。构建使用近期 macOS SDK，需包含 macOS 26 的 Vision 文档识别接口。已在 macOS 27 上以 Xcode 27.3 构建，项目启用 Swift 5 语言模式和 OFFLINE 编译条件。请先确保 xcodebuild 和 xcrun 指向完成首次初始化的 Xcode，命令行工具包自身不包含 Xcode 工程构建器。

在解压后的源码目录运行以下命令。标准构建不下载依赖，无需 CocoaPods、Homebrew、Node、Python、开发者证书或网络。

~~~sh
./build.sh Release
cat .build/last-Release.txt
~~~

脚本依次校验模型与运行时，构建主程序、OCR XPC 服务、本地文字识别、公式识别和脚本执行程序，嵌入文档及资源，生成本机临时签名，执行自检并严格验签。最终路径会写入 .build/last-Release.txt。脚本不安装应用，不启动图形界面，也不主动请求系统权限。

Xcode 直接运行工程只适合调试原生部分。需要 PP-OCR、公式、脚本和完整离线帮助时请用 build.sh 打包后的应用。构建日志在 .build/xcode-Release.log。可在不进入图形界面的情况下独立复测签名和必要组件。

~~~sh
app=$(cat .build/last-Release.txt)
codesign --verify --deep --strict --verbose=2 "$app"
"$app/Contents/MacOS/FlashSnip" --self-test
~~~

签名后的应用默认放在系统临时目录，避免 iCloud 云盘等同步服务追加 Finder 属性影响验签。编译缓存、日志和路径记录仍在源码的 .build 下。临时目录可能被系统回收，请在构建后及时打包。希望保留构建副本时，可在运行 build.sh 前将 PINLOOM_BUILD_LOCATION 指向普通本机目录。

## 可选公式识别测试

构建和常规测试无需下载公式模型。若要验证图片转公式，可从 [RapidLaTeXOCR v0.0.0](https://github.com/RapidAI/RapidLaTeXOCR/releases/tag/v0.0.0) 取得原始 models.zip 并检查适用条款。以下命令使用独立测试目录，既不写入日常应用的资料库，也不打包模型。

~~~sh
FLASHSNIP_TEST_MODELS="$HOME/Downloads/models.zip" ./test.sh modelimport
FLASHSNIP_TEST_MODELS="$HOME/Downloads/models.zip" ./test.sh equations
FLASHSNIP_TEST_MODELS="$HOME/Downloads/models.zip" ./test.sh document
~~~

也可将变量设置为解压后的 models 文件夹。导入逻辑见 [OptionalFormulaModels.swift](FlashSnip/Studio/OptionalFormulaModels.swift)，预期哈希值见 [校验清单](Vendor/OptionalFormula-SHA256SUMS)。测试目录、外部公式模型和个人配置均不参与构建。

## 测试

~~~sh
./test.sh unit
./test.sh integration
~~~

不带参数的 ./test.sh 依次运行两组测试。脚本使用 Xcode 的 Apple Silicon macOS 目标，测试滚动拼接和编解码时可能需要几分钟。集成测试使用本机窗口服务、Vision、WebKit、AVFoundation、合成图像和测试媒体，需要已登录的图形桌面会话。集成报告和合成示例保存在脚本打印的 .build/integration-* 目录。运行前请预留足够的构建和临时媒体空间。

也可以只跑指定主题。例如 ./test.sh details、./test.sh localocr、./test.sh service、./test.sh masks、./test.sh retouch、./test.sh equations 或 ./test.sh document。其他主题名称见 FlashSnip/Studio/LoomQA.swift。调试版使用 local.pinloom.debug 标识，集成检查通过调试构建专用的 PINLOOM_QA_PATH 选择测试资料目录。正式版 local.pinloom.desktop 不启用这套入口。

测试覆盖形状选区、标注与撤销、透明度、遮挡、局部背景修补、贴图状态、拼图、超长文件、媒体时间线、编码与中断恢复、识别、文档与表格、公式、脚本、配置迁移和本地化资源。本地 PP-OCR 自检使用内存生成的文字位图。service 使用随应用嵌入的 OCR 服务检查进程通信及识别结果。Vision 与系统编码器的输出随系统、语言和硬件版本变化。用于交付的自动化测试没有启用用户的真实桌面录屏、摄像头、麦克风、输入监控或辅助功能权限，也未替用户安装翻译语言包。

## 制作 DMG

仅制作磁盘映像时需要 Python 3 和两个可选打包依赖。以下步骤需要已有 Python 和可用的包源。首次装入打包依赖时可能需要联网。它们与 Python 均不会进入应用。

~~~sh
python3 -m venv .build/package-env
.build/package-env/bin/python -m pip install ds-store==1.3.4 mac-alias==2.2.4
PYTHON="$PWD/.build/package-env/bin/python" ./Packaging/package.sh
~~~

先完成 Release 构建。打包脚本创建临时卷，写入访达布局，生成压缩只读 DMG，再挂载到临时目录验签并运行自检。默认输出 .build/FlashSnip-1.1.1-arm64.dmg，不覆盖已有文件。可给脚本传入一个新的目标路径。Applications 是供手动拖放使用的链接。安装包没有安装后脚本。

## 代码位置

| 路径 | 内容 |
| --- | --- |
| FlashSnip.xcodeproj | 工程、共享构建方案、Apple Silicon 与系统版本配置 |
| FlashSnip/AppDelegate.swift、FlashSnip/main.swift | 进程入口、菜单、首次打开、全局动作分发 |
| FlashSnip/UI、FlashSnip/Model | 截图覆盖层、编辑器、时间线、工具栏、标注及项目持久化 |
| FlashSnip/Capture | ScreenCaptureKit、录屏、音频、摄像头、滚动拼接和恢复 |
| FlashSnip/Services、FlashSnipOCRService | 历史、导出、快捷键、Vision 及 OCR XPC 服务 |
| FlashSnip/Studio | 主窗口、选区、取色、背景修补、遮挡、贴图与分组、识别、文档、拼图、配置迁移、调试检查 |
| Script | JavaScriptCore 辅助进程和动作接口 |
| Formula | 离线公式模型的 Objective-C++ 推理程序与资源打包脚本 |
| TextReader | PP-OCRv6 小型模型的原生推理、图像处理和文字边界 |
| Vendor | Apple Silicon 依赖、模型、头文件、原始压缩包和完整性清单 |
| FlashSnipTests | XCTest 测试和合成样本生成器 |
| Packaging、Icon.swift | 磁盘映像布局与应用图标生成代码 |
| Documentation | 随应用分发的本地说明、演示图与许可 |

## 可选的编解码器重建

供应目录已含构建应用所需的静态库。若要从随附上游存档重新编译 libpng、libjpeg-turbo 和 libwebp，需有 CMake、完整 Xcode 和标准构建工具。下列命令会更新当前源码副本中的对应库和头文件。

~~~sh
./Vendor/rebuild-codecs.sh
./build.sh Release
~~~

文字模型保存在 Vendor/TextReader，未修改的 ONNX Runtime arm64 动态库保存在 Vendor/Formula。图片转公式使用用户单独导入的模型。两个引擎分别使用独立的本机进程，图片通过内存管道传输。应用不包含训练数据或 Apple 专有 SDK 与语言包。组件版本、源代码获取地址及许可在 NOTICE.md 中列出。分发应用时请按 GPL v3 和各组件的适用许可提供相应源代码及声明。

## 使用边界

- 截图与识别在本机完成，无内置账号和云端同步。
- 应用没有内置上传服务。翻译依赖 Apple 系统语言包。用户选择的同步目录、访问的网页、外部程序和自定义脚本可能触发联网。
- 临时签名仅用于本地构建的完整性校验，没有 Developer ID 签名或 Apple 公证。第三方分发时需自行完成相应的签名流程。
- 可编辑工程、贴图及历史可能包含未遮挡的像素。自动遮挡、识别和背景修补均有误差，分享前请复核合成图。

