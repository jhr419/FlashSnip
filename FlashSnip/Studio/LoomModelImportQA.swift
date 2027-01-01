#if DEBUG
import Foundation
import AppKit

extension LoomQA {
    static func testModelImport() async throws {
        let dir = root.appendingPathComponent("model-import",isDirectory:true)
        let previous = dir.appendingPathComponent("previous",isDirectory:true)
        let marker = previous.appendingPathComponent("marker")
        let fm = FileManager.default
        try fm.createDirectory(at:previous,withIntermediateDirectories:true)
        try Data([42]).write(to:marker)
        let wrong = dir.appendingPathComponent("wrong.zip")
        try Data([0,1,2]).write(to:wrong)
        for input in [wrong,previous] {
            do {
                try FormulaModels.install(input,destination:previous)
                check(false,"invalid input accepted")
            } catch {
                check(fm.fileExists(atPath:marker.path),"invalid import keeps the existing installation")
            }
        }
        let entries = try fm.contentsOfDirectory(atPath:dir.path)
        check(entries.sorted()==["previous","wrong.zip"],"no staging files left after failure")
        if let path = ProcessInfo.processInfo.environment["FLASHSNIP_TEST_MODELS"] {
            try await Task.detached { try FormulaModels.install(URL(fileURLWithPath:path)) }.value
            check(FormulaModels.installed, "atomic reinstall")
            let invalid = dir.appendingPathComponent("corrupted",isDirectory:true)
            try fm.copyItem(at:FormulaModels.directory,to:invalid)
            let file = try FileHandle(forWritingTo:invalid.appendingPathComponent("decoder.onnx"))
            try file.write(contentsOf:Data([0,0,0,0]))
            try file.close()
            do {
                try FormulaModels.install(invalid)
                check(false,"modified model accepted")
            } catch { check(FormulaModels.installed,"reject same-size modification and preserve prior models") }
        } else {
            do { _=try FormulaReader.read(Data());check(false,"unexpected model") }
            catch { check(error.localizedDescription==FormulaModels.missing,"missing model guidance") }
        }
        try await render(StudioPrefs(page:.recognition),size:.init(width:826,height:610),name:"model-prefs")
    }
}
#endif
