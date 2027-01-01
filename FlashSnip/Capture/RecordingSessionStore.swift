// FlashSnip • modified from macshot (GPL-3.0) on 2026-12-30. See NOTICE.md.
import Foundation
import Darwin

/// Original takes live outside temporary storage. Saving, closing an editor,
/// launch cleanup, and a failed export must not delete the only recording.
struct RecordingSessionStore: Sendable {
    let directoryURL: URL
    let mediaURL: URL
    private let createdAt: Date

    #if VIDEO_EDITOR_PROBE
    /// The isolated UI probe points the recording library at its fixtures.
    nonisolated(unsafe) static var probeRoot: URL?
    #endif

    nonisolated static var rootURL: URL {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["PINLOOM_QA_PATH"] {
            return URL(fileURLWithPath: path).appendingPathComponent("support/Recordings", isDirectory: true)
        }
        #endif
        #if VIDEO_EDITOR_PROBE
        if let probeRoot { return probeRoot }
        #endif
        return Loom.storage.appendingPathComponent("Recordings",isDirectory:true)
    }

    nonisolated static func owns(_ url: URL, root: URL = Self.rootURL) -> Bool {
        url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(
            root.resolvingSymlinksInPath().standardizedFileURL.path + "/")
    }

    nonisolated init(filename: String, root: URL = Self.rootURL) throws {
        directoryURL = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        // Configuration can also come from an internal driver. Treat its name
        // as a display name, never as a relative path outside this session.
        let cleaned = FilenameSanitizer.sanitize(filename)
        let name = cleaned.isEmpty ? "Recording" : cleaned
        mediaURL = directoryURL.appendingPathComponent(name + ".mp4")
        createdAt = Date()
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        do { try update(status: "recording", error: nil) }
        catch {
            try? FileManager.default.removeItem(at: directoryURL)
            throw error
        }
    }

    /// The small, versioned property list remains readable even if a new
    /// version adds fields. Media never depends on successfully decoding it.
    nonisolated func update(status: String, error: Error?) throws {
        var metadata: [String: Any] = ["version": 1, "createdAt": createdAt,
            "filename": mediaURL.lastPathComponent, "status": status]
        if let error = error { metadata["error"] = error.localizedDescription }
        let data = try PropertyListSerialization.data(fromPropertyList: metadata, format: .xml, options: 0)
        try data.write(to: directoryURL.appendingPathComponent("session.plist"), options: .atomic)
    }

    /// Only startup cancellation before any media file exists may remove an
    /// empty session. Once bytes exist, retain them for recovery.
    nonisolated func removeIfEmpty() {
        let fm=FileManager.default
        guard let dir=try? directoryURL.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]),
              dir.isDirectory==true,dir.isSymbolicLink==false,
              let children=try? fm.contentsOfDirectory(atPath:directoryURL.path),
              children==["session.plist"] else{return}
        let manifest=directoryURL.appendingPathComponent("session.plist")
        guard let props=try? manifest.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              props.isRegularFile==true,props.isSymbolicLink==false,(props.fileSize ?? Int.max)<=128000,
              let data=try? Data(contentsOf:manifest),
              let info=try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any],
              info["filename"] as? String==mediaURL.lastPathComponent,
              let date=info["createdAt"] as? Date,abs(date.timeIntervalSince(createdAt))<1 else{return}
        // POSIX unlink/rmdir do not recurse into newly arrived files.
        if Darwin.unlink(manifest.path)==0 { _=Darwin.rmdir(directoryURL.path) }
    }
}

extension RecordingSessionStore {
    /// Only a newly created, unmodified session can be discarded by the HUD.
    /// An editor project, foreign file or symlink always prevents recycling.
    nonisolated func canRecycle(root: URL = Self.rootURL) -> Bool {
        let fm = FileManager.default
        let folder = directoryURL.resolvingSymlinksInPath().standardizedFileURL
        let manifest=folder.appendingPathComponent("session.plist")
        guard (try? directoryURL.resourceValues(forKeys:[.isSymbolicLinkKey]))?.isSymbolicLink==false,
              folder.deletingLastPathComponent().path == root.resolvingSymlinksInPath().standardizedFileURL.path,
              folder.lastPathComponent == directoryURL.lastPathComponent,
              UUID(uuidString: folder.lastPathComponent) != nil,
              let children = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey]),
              let props=try? manifest.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]),
              props.isSymbolicLink==false,props.isRegularFile==true,(props.fileSize ?? Int.max)<=128000,
              let data = try? Data(contentsOf:manifest),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              info["filename"] as? String == mediaURL.lastPathComponent,
              info["status"] as? String == "complete",
              let created = info["createdAt"] as? Date, abs(created.timeIntervalSince(createdAt)) < 1 else { return false }
        let allowed = Set([mediaURL.lastPathComponent, "session.plist", "cursor.mstl", VideoCameraRecorder.filename,
                           CameraPlacementTrack.filename, "camera-style.json", ".DS_Store"])
        return children.contains { $0.lastPathComponent == mediaURL.lastPathComponent } && children.allSatisfy { url in
            guard allowed.contains(url.lastPathComponent),
                  let f = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey]) else { return false }
            return f.isSymbolicLink == false && f.isRegularFile == true
        }
    }
    nonisolated func recycleConfirmedTake() throws {
        guard canRecycle() else { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.trashItem(at: directoryURL, resultingItemURL: nil)
    }
}
