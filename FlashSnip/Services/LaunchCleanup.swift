// FlashSnip • modified from macshot (GPL-3.0) on 2026-12-30. See NOTICE.md.
import Foundation

// MARK: - DirectorySweeper
//
// One place that knows how to walk a directory, read modification times,
// and delete files older than a TTL that pass a caller-supplied filter.
// Every cleanup we do at launch boils down to this operation — sharing
// the implementation keeps each cleaner down to declarative config.

enum DirectorySweeper {

    /// Result of a sweep, handy for logging.
    struct Result {
        var removed: Int = 0
        var bytesFreed: UInt64 = 0
    }

    /// Walk `directory` (no recursion), and delete regular files that
    /// satisfy `shouldDelete`. When `olderThan` is non-nil, files
    /// modified more recently than `now - olderThan` are skipped so
    /// in-flight writes can't get clobbered. Returns counts for logging.
    ///
    /// - Parameters:
    ///   - directory: Directory to scan. Missing directory → empty result.
    ///   - olderThan: Age gate. Pass nil to skip the age check entirely
    ///     (e.g. when using an independent signal like "orphaned from
    ///     an index file").
    ///   - shouldDelete: Filter run on the filename (last path component
    ///     only). Return true to include the file, false to leave it.
    @discardableResult
    static func sweep(directory: URL,
                      olderThan ttl: TimeInterval?,
                      now: Date = Date(),
                      shouldDelete: (String) -> Bool) -> Result {
        let fm = FileManager.default
        guard let info=try? directory.resourceValues(forKeys:[.isSymbolicLinkKey,.isDirectoryKey]),
              info.isSymbolicLink == false,info.isDirectory==true,
              let contents = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        ) else { return Result() }

        let cutoff: Date? = ttl.map { now.addingTimeInterval(-$0) }
        var result = Result()

        for url in contents {
            guard shouldDelete(url.lastPathComponent) else { continue }
            guard let values = try? url.resourceValues(forKeys: [
                .contentModificationDateKey, .isRegularFileKey, .fileSizeKey,
            ]) else { continue }
            guard values.isRegularFile == true, (try? url.resourceValues(forKeys:[.isSymbolicLinkKey]))?.isSymbolicLink == false else { continue }
            if let cutoff = cutoff {
                guard let modified = values.contentModificationDate,
                      modified < cutoff else { continue }
            }

            let size = UInt64(values.fileSize ?? 0)
            if (try? fm.removeItem(at: url)) != nil {
                result.removed += 1
                result.bytesFreed += size
            }
        }
        return result
    }

    /// Same idea for subdirectories, which `sweep` deliberately skips. Used for
    /// the share scratch folder, where each share gets its own directory so two
    /// files with the same name can't collide.
    @discardableResult
    static func sweepDirectories(in directory: URL,
                                 olderThan ttl: TimeInterval,
                                 shouldDelete: (String) -> Bool = { _ in true }) -> Result {
        let fm = FileManager.default
        guard let info=try? directory.resourceValues(forKeys:[.isSymbolicLinkKey,.isDirectoryKey]),
              info.isSymbolicLink == false,info.isDirectory==true,
              let contents = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
        ) else { return Result() }

        let cutoff = Date().addingTimeInterval(-ttl)
        var result = Result()

        for url in contents {
            guard shouldDelete(url.lastPathComponent) else { continue }
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey]),
                  values.isDirectory == true, (try? url.resourceValues(forKeys:[.isSymbolicLinkKey]))?.isSymbolicLink == false,
                  let modified = values.contentModificationDate,
                  modified < cutoff else { continue }

            let size = directorySize(at: url)
            if (try? fm.removeItem(at: url)) != nil {
                result.removed += 1
                result.bytesFreed += size
            }
        }
        return result
    }

    private static func directorySize(at url: URL) -> UInt64 {
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsSubdirectoryDescendants])) ?? []
        return contents.reduce(0) { total, file in
            total + UInt64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
    }
}

// MARK: - LaunchCleaner

/// One discrete cleanup task that runs at app launch. Each implementation
/// encodes a single rule ("sweep X older than Y") and nothing else —
/// add a new cleaner by conforming, then registering in `LaunchCleanup.all`.
protocol LaunchCleaner {
    /// Short name used for debug logging.
    var name: String { get }
    /// Do the work. Expected to run quickly (I/O only) and return. The
    /// caller dispatches to a background queue, so implementations are
    /// free to block.
    func sweep() -> DirectorySweeper.Result
}

// MARK: - Registry

enum LaunchCleanup {

    /// All cleaners that should run on launch. Order doesn't matter.
    /// Adding a new leak handler is a one-line addition here plus a new
    /// `LaunchCleaner`-conforming type.
    // The desktop build is outside App Sandbox. The system temporary
    // directory also belongs to other applications. Never enumerate or
    // expire files in it by a guessed prefix, age, or media extension.
    static let all: [LaunchCleaner] = [
        EditorSourceCleaner(),
        ScratchDirectoryCleaner()
    ]

    /// Run every cleaner off the main thread. Safe to call from
    /// `applicationDidFinishLaunching`.
    static func runAll() {
        DispatchQueue.global(qos: .utility).async {
            for cleaner in all {
                let result = cleaner.sweep()
                #if DEBUG
                if result.removed > 0 {
                    print("[\(cleaner.name)] removed \(result.removed) files, freed \(result.bytesFreed) bytes")
                }
                #endif
            }
        }
    }
}

// MARK: - Concrete cleaners

private struct EditorSourceCleaner: LaunchCleaner {
    let name = "EditorSourceCleaner"
    func sweep() -> DirectorySweeper.Result {
        // APFS clones can share blocks with the original, so a file's logical
        // size is not a meaningful estimate of reclaimed storage here.
        DirectorySweeper.Result(removed: VideoSourceSnapshot.removeAbandonedTemporaryCopies())
    }
}

struct ScratchDirectoryCleaner: LaunchCleaner {
    let name = "ScratchDirectoryCleaner"
    func sweep() -> DirectorySweeper.Result { Self.clean(TmpScratchDirectory.url) }
    static func clean(_ root:URL,age:TimeInterval=86400) -> DirectorySweeper.Result {
        DirectorySweeper.sweepDirectories(in:root,olderThan:age) { name in
            guard UUID(uuidString:name) != nil else{return false}
            return TmpScratchDirectory.isManaged(root.appendingPathComponent(name,isDirectory:true))
        }
    }
}
