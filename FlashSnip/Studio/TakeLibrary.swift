import AppKit
import SwiftUI
import AVFoundation

/// Read only the local session manifest and the movie next to it. A crashed
/// process can leave a readable, fragmented MP4 and a "recording" manifest.
nonisolated struct LocalTake: Identifiable, Sendable {
    var id: URL { file }
    let file: URL
    let date: Date
    let size: Int64
    let interrupted: Bool

    static func list(root: URL = RecordingSessionStore.rootURL) -> [LocalTake] {
        let parent = root.resolvingSymlinksInPath().standardizedFileURL
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey],
                                                        options: [.skipsHiddenFiles]) else { return [] }
        var result: [LocalTake] = []
        for folder in folders {
            if Task.isCancelled { break }
            let manifest = folder.appendingPathComponent("session.plist")
            guard UUID(uuidString: folder.lastPathComponent) != nil,
                  folder.resolvingSymlinksInPath().standardizedFileURL.path == folder.standardizedFileURL.path,
                  let meta = try? manifest.resourceValues(forKeys: [.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
                  meta.isRegularFile == true, meta.isSymbolicLink == false, (meta.fileSize ?? .max) <= 128_000,
                  let data = try? Data(contentsOf: manifest),
                  let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let name = info["filename"] as? String, name == (name as NSString).lastPathComponent,
                  name.lowercased().hasSuffix(".mp4"), let date = info["createdAt"] as? Date else { continue }
            let file = folder.appendingPathComponent(name)
            guard let attr = try? file.resourceValues(forKeys: [.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
                  attr.isRegularFile == true, attr.isSymbolicLink == false, let length = attr.fileSize, length > 0 else { continue }
            result.append(LocalTake(file: file, date: date, size: Int64(length), interrupted: (info["status"] as? String) != "complete"))
        }
        return result.sorted { $0.date > $1.date }
    }

    @MainActor static func checkRecovery() {
        Task {
            let missing = await Task.detached(priority: .utility) { list().filter(\.interrupted) }.value
            guard let newest = missing.first, Loom.delegate?.canStartGlobalDrag == true else { return }
            let key = "loomRecoveryAcknowledged"
            let defaults = UserDefaults.standard
            let stamp = newest.date.timeIntervalSince1970
            guard stamp > defaults.double(forKey: key) else { return }
            let alert = NSAlert()
            alert.messageText = "检测到未正常结束的录制"
            alert.informativeText = "可以尝试从已写入的视频片段恢复。无论是否打开，原始文件都会保留在本机的录制库。"
            alert.addButton(withTitle: "查看录制库")
            alert.addButton(withTitle: "稍后处理")
            if alert.runModal() == .alertFirstButtonReturn { TakeLibrary.open(interruptedOnly: true) }
            defaults.set(stamp, forKey: key)
        }
    }
}

struct TakeLibrary: View {
    @State var interruptedOnly = false
    @State private var takes = [LocalTake]()
    @State private var search = ""
    @State private var loading = true
    @State private var checking: URL?
    @State private var reloadID = UUID()
    @State private var message = ""

    static func open(interruptedOnly: Bool = false) {
        LoomWindow.present(id: "takes", title: "FlashSnip · 录制库", size: .init(width: 735, height: 520),
                           minimum: .init(width: 560, height: 380)) { TakeLibrary(interruptedOnly: interruptedOnly) }
    }

    private var filtered: [LocalTake] {
        takes.filter { (!interruptedOnly || $0.interrupted) && (search.isEmpty || $0.file.lastPathComponent.localizedCaseInsensitiveContains(search)) }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                StudioTitle(title: "录制库")
                Spacer()
                Button { reloadID = UUID() } label: { Image(systemName: "arrow.clockwise") }.help("刷新")
                Button("打开录制目录") { Loom.delegate?.recordingsFolder() }
            }.padding(.trailing, 18)
            Divider()
            HStack {
                TextField("按名称查找录制", text: $search).textFieldStyle(.roundedBorder)
                Toggle("只看中断的录制", isOn: $interruptedOnly).toggleStyle(.checkbox)
            }.padding(.horizontal,18).padding(.vertical,12)
            if loading { Spacer(); ProgressView(); Spacer() }
            else if filtered.isEmpty {
                ContentUnavailableView(interruptedOnly ? "没有中断的录制" : "没有找到录制", systemImage: "film.stack",
                                       description: Text("录制完成后，原片会保留在本机。"))
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(filtered) { take in
                            HStack(spacing: 13) {
                                Image(systemName: take.interrupted ? "exclamationmark.triangle" : "film")
                                    .foregroundStyle(take.interrupted ? Color.orange : Color.accentColor)
                                    .font(.title2).frame(width: 29)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(take.file.lastPathComponent).font(.headline).lineLimit(1).truncationMode(.middle)
                                    Text(take.date.formatted(date: .numeric, time: .shortened) + "   ·   " +
                                         ByteCountFormatter.string(fromByteCount: take.size, countStyle: .file))
                                    .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if checking == take.file { ProgressView().controlSize(.small) }
                                Button { NSWorkspace.shared.activateFileViewerSelecting([take.file]) } label: { Image(systemName: "folder") }
                                    .help("在访达中显示")
                                Button(take.interrupted ? "尝试恢复" : "回放编辑") { preview(take) }
                                    .disabled(checking != nil)
                            }
                            .padding(14)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
                        }
                    }.padding(.horizontal,18).padding(.vertical, 4)
                }
            }
            Divider()
            Text(message.isEmpty ? "回放时保留原片，可从导出菜单另存为 MP4 或动图。" : message)
                .foregroundStyle(message.isEmpty ? Color.secondary : .orange).font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        }.background(Color(nsColor: .windowBackgroundColor))
        .task(id: reloadID) {
            loading = true
            let list = await Task.detached(priority: .utility) { LocalTake.list() }.value
            guard !Task.isCancelled else { return }
            takes = list
            loading = false
        }
    }

    private func preview(_ take: LocalTake) {
        guard Loom.delegate?.canStartGlobalDrag == true else { message = "停止录屏或退出截图后再打开回放。"; return }
        checking = take.file
        message = ""
        Task {
            defer { checking = nil }
            do {
                guard RecordingSessionStore.owns(take.file),
                      (try take.file.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink == false else {
                    throw CocoaError(.fileReadNoPermission)
                }
                let asset = AVURLAsset(url: take.file)
                guard try await asset.load(.isPlayable), try await asset.load(.duration).seconds > 0,
                      try await !asset.loadTracks(withMediaType: .video).isEmpty else { throw CocoaError(.fileReadCorruptFile) }
                VideoEditorWindowController.open(url: take.file, deleteOnClose: false)
            } catch {
                message = "当前文件中没有可直接回放的完整片段，原片已保留。"
            }
        }
    }
}
