import XCTest
import Foundation

final class PrivateFileTests:XCTestCase{
    let fm=FileManager.default
    var base:URL!
    override func setUpWithError()throws{
        base=fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:base,withIntermediateDirectories:true)
    }
    override func tearDownWithError()throws{try fm.removeItem(at:base)}
    func testRemoveOnlyMarkedUnchangedShareFolders()throws{
        let root=base.appendingPathComponent("private",isDirectory:true)
        let mine=TmpScratchDirectory.makeURL(filename:"capture.jpg",in:root)
        let changed=TmpScratchDirectory.makeURL(filename:"draft.jpg",in:root)
        let foreign=root.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:foreign,withIntermediateDirectories:true)
        let loose=root.appendingPathComponent(UUID().uuidString+".mov")
        let own=changed.deletingLastPathComponent().appendingPathComponent("added.txt")
        let other=base.appendingPathComponent("Recording 11.mp4")
        for url in [mine,changed,own,other,loose,foreign.appendingPathComponent("other.jpg")]{
            try Data("sample".utf8).write(to:url)
        }
        for child in try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil){
            try fm.setAttributes([.modificationDate:Date(timeIntervalSinceNow:-172800)],ofItemAtPath:child.path)
        }
        XCTAssertEqual(ScratchDirectoryCleaner.clean(root).removed,1)
        XCTAssertFalse(fm.fileExists(atPath:mine.path))
        for url in [changed,own,other,loose,foreign.appendingPathComponent("other.jpg")]{
            XCTAssertEqual(try Data(contentsOf:url),Data("sample".utf8))
        }
    }
    func testNoCleanupThroughDirectoryLink()throws{
        let folder=base.appendingPathComponent("folder",isDirectory:true)
        let link=base.appendingPathComponent("link",isDirectory:true)
        let url=TmpScratchDirectory.makeURL(filename:"note.txt",in:folder)
        try Data("safe".utf8).write(to:url)
        try fm.createSymbolicLink(at:link,withDestinationURL:folder)
        XCTAssertEqual(ScratchDirectoryCleaner.clean(link,age:-60).removed,0)
        XCTAssertTrue(fm.fileExists(atPath:url.path))
        XCTAssertEqual(VideoSourceSnapshot.removeAbandonedTemporaryCopies(root:link,olderThan:-60),0)
        XCTAssertTrue(fm.fileExists(atPath:url.path))
        XCTAssertThrowsError(try Data("bad".utf8).write(to:TmpScratchDirectory.makeURL(filename:"x",in:link)))
    }
    func testRecordingWithUnrelatedContentSurvivesCancellation()throws{
        let take=try RecordingSessionStore(filename:"Sample",root:base)
        let extra=take.directoryURL.appendingPathComponent("other.txt")
        try Data("preserve".utf8).write(to:extra)
        take.removeIfEmpty()
        XCTAssertEqual(try Data(contentsOf:extra),Data("preserve".utf8))
    }
    func testRecyclingDoesNotFollowOrReadForeignManifest()throws{
        let take=try RecordingSessionStore(filename:"Note",root:base)
        try Data("movie".utf8).write(to:take.mediaURL)
        try take.update(status:"complete",error:nil)
        let manifest=take.directoryURL.appendingPathComponent("session.plist")
        let relocated=base.appendingPathComponent("other.plist")
        try fm.moveItem(at:manifest,to:relocated)
        try fm.createSymbolicLink(at:manifest,withDestinationURL:relocated)
        XCTAssertFalse(take.canRecycle(root:base))
        XCTAssertTrue(LocalTake.list(root:base).isEmpty)
        try fm.removeItem(at:manifest)
        try Data(repeating:0,count:150000).write(to:manifest)
        XCTAssertFalse(take.canRecycle(root:base))
    }
    func testOnlyPrivateLaunchCleanersRemain(){
        XCTAssertEqual(Set(LaunchCleanup.all.map(\.name)),Set(["ScratchDirectoryCleaner","EditorSourceCleaner"]))
    }
}
