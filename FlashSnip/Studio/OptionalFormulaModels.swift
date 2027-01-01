// FlashSnip, GPL-3.0. Optional local formula OCR, independent of text OCR.
import AppKit
import Combine
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

nonisolated enum FormulaModels {
    static let upstream = URL(string:"https://github.com/RapidAI/RapidLaTeXOCR/releases/tag/v0.0.0")!
    static let directory = Loom.storage.appendingPathComponent("FormulaModels/v0.0.0", isDirectory:true)
    static let missing = "图片转 LaTeX 需要导入公式模型。仍可手动输入公式并排版。"
    private static let archiveHash = "5e367fb021b5a2f31c4feb33a582fdb6bc49ab3d4378ea2a4385fce3beb5c7f4"
    private static let files: [(name:String, bytes:Int, digest:String)] = [
        ("decoder.onnx", 50_952_726, "bd695497bf1b22279b7626f5916c79226e1e244c84355f8da7edfd2d921d0072"),
        ("encoder.onnx", 89_008_136, "01bf5dc25539ca0cd5b1bd29296ea495977a6ba5f629dc4178277809d26e5e7d"),
        ("image_resizer.onnx", 38_967_751, "e0b075c39700f64d50400f39c8fc186bbb3b5d84d31864008313f376603aca9d"),
        ("tokenizer.json", 24_174, "1dc27b18d6a518d0d5ff3f4bb7bd98521fe80ad39e5b2a246d4109f1bb9d5019")
    ]

    private static func matches(_ url:URL, _ size:Int) -> Bool {
        guard let info = try? url.resourceValues(forKeys:[.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) else { return false }
        return info.isRegularFile == true && info.isSymbolicLink != true && info.fileSize == size
    }

    static var installed:Bool {
        files.allSatisfy { matches(directory.appendingPathComponent($0.name), $0.bytes) }
    }

    // Hash the private copy, never unpack files based on a name or a file extension alone.
    private static func copyVerified(_ input:URL, to dest:URL, size:Int, expected:String) throws {
        let error = StudioError("文件缺失或校验未通过（" + input.lastPathComponent + "）。请从上游获取 v0.0.0 的 models.zip。")
        guard matches(input, size) else { throw error }
        try FileManager.default.copyItem(at:input,to:dest)
        guard matches(dest,size) else { throw error }
        let file = try FileHandle(forReadingFrom:dest)
        defer { try? file.close() }
        var sha = SHA256()
        while let data = try file.read(upToCount:1_048_576), !data.isEmpty { sha.update(data:data) }
        guard sha.finalize().map({ String(format:"%02x",$0) }).joined() == expected else { throw error }
    }

    static func install(_ selection:URL, destination:URL = directory) throws {
        let fm = FileManager.default
        let staging = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory:true)
        try fm.createDirectory(at:staging,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:staging) }
        let source:URL
        if try selection.resourceValues(forKeys:[.isDirectoryKey]).isDirectory == true {
            source = fm.fileExists(atPath:selection.appendingPathComponent("encoder.onnx").path)
                ? selection : selection.appendingPathComponent("models",isDirectory:true)
        } else {
            let archive = staging.appendingPathComponent("models.zip")
            try copyVerified(selection,to:archive,size:164_016_062,expected:archiveHash)
            let task = Process()
            task.executableURL = URL(fileURLWithPath:"/usr/bin/ditto")
            task.arguments = ["-x","-k",archive.path,staging.path]
            try task.run()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { throw StudioError("未能解压。请解压后选择 models 文件夹。") }
            source = staging.appendingPathComponent("models",isDirectory:true)
        }
        let ready = staging.appendingPathComponent("verified",isDirectory:true)
        try fm.createDirectory(at:ready,withIntermediateDirectories:false)
        for file in files {
            try copyVerified(source.appendingPathComponent(file.name),to:ready.appendingPathComponent(file.name),
                             size:file.bytes,expected:file.digest)
        }
        // Preserve the previous install until every file has been validated.
        if fm.fileExists(atPath:destination.path) {
            _ = try fm.replaceItemAt(destination,withItemAt:ready)
        } else {
            try fm.moveItem(at:ready,to:destination)
        }
    }
}

@MainActor final class FormulaImport:ObservableObject {
    static let shared = FormulaImport()
    @Published private(set) var ready = FormulaModels.installed
    @Published private(set) var busy = false
    @Published private(set) var error = ""
    func select(completion:@escaping () -> Void) {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "导入公式模型"
        panel.message = "选择 RapidLaTeXOCR v0.0.0 的 models.zip 或解压后的 models 文件夹。"
        panel.prompt = "导入"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.zip, .folder]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        error = ""
        Task {
            defer { busy = false }
            do {
                try await Task.detached(priority:.userInitiated) { try FormulaModels.install(url) }.value
                ready = FormulaModels.installed
                completion()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct FormulaModelImportView:View {
    @ObservedObject private var importer = FormulaImport.shared
    var hideWhenReady = false
    var completion:() -> Void = {}
    var body:some View {
        if !hideWhenReady || !importer.ready {
            VStack(alignment:.leading,spacing:7) {
                HStack(spacing:10) {
                    Label(importer.ready ? "公式模型已导入" : "可选公式模型", systemImage:importer.ready ? "checkmark.circle.fill":"function")
                        .fontWeight(.medium)
                    Spacer()
                    Link("上游下载页",destination:FormulaModels.upstream)
                    if importer.busy { ProgressView().controlSize(.small) }
                    Button(importer.busy ? "正在校验…" : importer.ready ? "重新导入…" : "导入模型…") {
                        importer.select(completion:completion)
                    }.disabled(importer.busy)
                }
                if !importer.ready {
                    Text("下载 RapidLaTeXOCR v0.0.0 的 models.zip（约 156 MiB），选择压缩包或解压后的 models 文件夹。仅图片转公式需要，普通文字识别和手动排版可直接使用。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                if !importer.error.isEmpty {
                    Text(importer.error).font(.callout).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
                }
            }
        }
    }
}
