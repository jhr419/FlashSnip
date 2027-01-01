// FlashSnip • modified from macshot (GPL-3.0) on 2026-12-30. See NOTICE.md.
import Foundation

/// A separate, identifiable container for every share, drag, or file copy.
/// The marker lets cleanup leave unrelated files and edited folders alone.
nonisolated enum TmpScratchDirectory {
    static let url=FileManager.default.temporaryDirectory.appendingPathComponent("FlashSnip-share",isDirectory:true)
    private static let marker=".pinloom-share"
    static func makeURL(filename:String,in root:URL=url)->URL {
        let name=filename.isEmpty || filename=="." || filename==".." || filename==marker || filename.contains("/") || filename.contains("\0") ? "FlashSnip":filename
        let container=root.appendingPathComponent(UUID().uuidString,isDirectory:true)
        let result=container.appendingPathComponent(name)
        let fm=FileManager.default
        do{
            try fm.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            guard let f=try? root.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]), f.isDirectory==true,f.isSymbolicLink==false else {throw CocoaError(.fileWriteNoPermission)}
            try fm.createDirectory(at:container,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            try Data(name.utf8).write(to:container.appendingPathComponent(marker),options:.withoutOverwriting)
            return result
        }catch{
            // A non-existent container under /dev/null always fails writes.
            return URL(fileURLWithPath:"/dev/null/FlashSnip").appendingPathComponent(name)
        }
    }
    static func isManaged(_ folder:URL)->Bool{
        let m=folder.appendingPathComponent(marker)
        guard UUID(uuidString:folder.lastPathComponent) != nil,
              let container=try? folder.resourceValues(forKeys:[.isSymbolicLinkKey,.isDirectoryKey]),
              container.isSymbolicLink==false,container.isDirectory==true,
              let f=try? m.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey,.fileSizeKey]),
              f.isSymbolicLink==false,f.isRegularFile==true,(f.fileSize ?? Int.max)<=1024,
              let name=try? String(contentsOf:m,encoding:.utf8),
              name==(name as NSString).lastPathComponent,
              let files=try? FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isSymbolicLinkKey,.isRegularFileKey])
        else{return false}
        return files.allSatisfy{url in
            guard [marker,name].contains(url.lastPathComponent),let props=try? url.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey]) else{return false}
            return props.isRegularFile==true && props.isSymbolicLink==false
        }
    }
}
