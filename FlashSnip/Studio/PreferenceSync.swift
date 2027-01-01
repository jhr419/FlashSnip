import AppKit
import Combine

/// Optional folder sync is intentionally narrower than an explicit import.
/// It only ever transfers display/editing preferences. An untrusted folder
/// cannot add scripts, register input handlers, enable capture or delete history.
struct PreferenceSync: Codable, Equatable {
    struct Stamp: Codable, Equatable {
        var value: PortableValue?
        var at: Date
    }
    var kind = "local.pinloom.appearance-sync"
    var version = 1
    var entries = [String:Stamp]()
    static let fileName = "Pinloom.preferences.json"
    static let cache = "loomPrefSyncBaseline"
    static let allowed: Set<String> = Set("""
        loomTheme loomUIFont loomAccent loomLockColor loomMaskColor loomPassColor loomStrokeColor
        loomBorderWidth loomAnchorStyle loomToolbarSize loomAnimateFrame loomClassicSave loomCustomStroke
        hudAppearance pinZoomStep pinFineStep pinAlphaStep pinCenterZoom pinCenterReset pinFit pinTextFG
        pinTextBG pinFontName pinFontSize pinTextInset pinScaleText pinMaxTextWidth pinMaxHTMLWidth
        pinTitleTop pinShadow pinOpacity pinPassOpacity pinSmooth pinRichText pinMenuKeys loomLensStep
        loomLensMode loomGuidesMode loomColorFormat loomColorTemplates loomCoordMode loomThirds polygonCorner
        loomEditEraser loomScrollAutoTrim imageFormat imageQuality showToolShortcutsInTooltips
        textFontFamily textOutlineEnabled textBgEnabled textGlyphStrokeEnabled smartMarkerEnabled
        pencilPressureEnabled pencilSmoothEnabled arrowReversed loupeOutlineEnabled
        """.split(whereSeparator:{$0.isWhitespace}).map(String.init))
    static func read(_ data:Data?,now:Date=Date()) throws -> Self {
        guard let data else{return Self()}
        guard data.count<=PreferenceFile.maximumBytes, let doc=try? JSONDecoder().decode(Self.self,from:data),
              doc.kind=="local.pinloom.appearance-sync",doc.version==1,doc.entries.count<=allowed.count,
              doc.entries.allSatisfy({k,stamp in allowed.contains(k) && stamp.at<=now.addingTimeInterval(300)
                && (stamp.value.map{PortableSettings.valid($0,for:k)} ?? true)}) else {
            throw StudioError("同步文件格式或日期异常，已保留原文件。")
        }
        return doc
    }
    mutating func observe(_ snapshot:[String:PortableValue],now:Date=Date()){
        for k in Self.allowed where entries[k]?.value != snapshot[k] {
            let prior=entries[k]?.at ?? .distantPast
            entries[k] = Stamp(value:snapshot[k],at:max(now,prior.addingTimeInterval(0.001)))
        }
    }
    func merge(remote:Self,first:Bool) -> Self {
        var merged=self
        for (k,value) in remote.entries {
            if first || value.at >= (entries[k]?.at ?? .distantPast){merged.entries[k]=value}
        }
        return merged
    }
    func differences(in current:[String:PortableValue])->PortableSettings.Change{
        var changes=PortableSettings.Change()
        for (name,stamp) in entries where current[name] != stamp.value {
            if let v=stamp.value{changes.update[name]=v}else{changes.clear.insert(name)}
        }
        return changes
    }
}

nonisolated private enum PreferenceDisk {
    static func contents(_ url:URL) throws -> Data? {
        let props=try url.deletingLastPathComponent().resourceValues(forKeys:[.isDirectoryKey])
        guard props.isDirectory==true else{throw StudioError("同步文件夹不可用。")}
        guard FileManager.default.fileExists(atPath:url.path) else {
            guard (try? FileManager.default.destinationOfSymbolicLink(atPath:url.path)) == nil else {
                throw StudioError("同步文件不能是符号链接。")
            }
            return nil
        }
        return try PreferenceFile.read(at:url)
    }
    static func compareAndWrite(_ value:Data,at url:URL,expected:Data?) throws {
        let coordinator=NSFileCoordinator()
        var problem:NSError?
        var error:Error?
        coordinator.coordinate(writingItemAt:url,options:.forReplacing,error:&problem){target in
            do{
                guard try contents(target)==expected else{throw StudioError("另一台电脑刚修改了配置，请再同步一次。")}
                try value.write(to:target,options:.atomic)
            }catch let issue{error=issue}
        }
        if let issue=problem ?? error as NSError?{throw issue}
    }
}

@MainActor final class PreferenceBridge:ObservableObject {
    static let shared=PreferenceBridge()
    private let store:PortableSettings
    private let folderKey="loomLocalSyncDirectory"
    private let autoKey="loomSyncDisplayPreferences"
    @Published private(set) var folder:URL?
    @Published private(set) var automatic:Bool
    @Published private(set) var status=""
    @Published private(set) var busy=false
    @Published var issue=""
    @Published var message=""
    @Published var undoLabel=""
    private var timer:Timer?
    private var observing:AnyCancellable?
    private var recent:PreferenceSync?
    private var undo:PortableSettings.Change?
    private var added:[LocalAction]=[]
    convenience init(){self.init(PortableSettings())}
    init(_ store:PortableSettings){
        self.store=store
        folder=store.defaults.string(forKey:folderKey).map{URL(fileURLWithPath:$0,isDirectory:true)}
        automatic=store.defaults.bool(forKey:autoKey)
        recent=store.defaults.data(forKey:PreferenceSync.cache).flatMap{try? PreferenceSync.read($0)}
    }
    func launch(){
        timer?.invalidate();timer=nil;observing=nil
        guard folder != nil else{return}
        observing=NotificationCenter.default.publisher(for:UserDefaults.didChangeNotification,object:store.defaults)
            .debounce(for:.milliseconds(500),scheduler:RunLoop.main)
            .sink{[weak self] _ in self?.rememberEdits()}
        guard automatic else{return}
        timer=Timer.scheduledTimer(withTimeInterval:120,repeats:true){[weak self] _ in
            Task{@MainActor in await self?.sync()}
        }
        Task{await sync()}
    }
    private func rememberEdits(){
        guard !busy,var sync=recent else{return}
        sync.observe(store.snapshot())
        if sync != recent{saveCache(sync)}
    }
    private func saveCache(_ state:PreferenceSync){
        recent=state
        store.defaults.set(try? JSONEncoder().encode(state),forKey:PreferenceSync.cache)
    }
    func choose(_ url:URL?){
        guard !busy else{return}
        folder=url;store.defaults.set(url?.path,forKey:folderKey)
        store.defaults.removeObject(forKey:PreferenceSync.cache)
        recent=nil;status="";issue=""
        setAuto(false)
    }
    func setAuto(_ state:Bool){
        automatic=state
        store.defaults.set(state,forKey:autoKey)
        launch()
    }
    func sync() async {
        guard !busy,let directory=folder else{return}
        busy=true;issue=""
        defer{busy=false}
        let url=directory.appendingPathComponent(PreferenceSync.fileName)
        do {
            let data=try await Task.detached{try PreferenceDisk.contents(url)}.value
            let remote=try PreferenceSync.read(data)
            let current=store.snapshot()
            var local=recent ?? PreferenceSync()
            local.observe(current)
            let merged=local.merge(remote:remote,first:recent==nil)
            if merged != remote || data==nil {
                let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys,.prettyPrinted]
                let bytes=try encoder.encode(merged)
                try await Task.detached{try PreferenceDisk.compareAndWrite(bytes,at:url,expected:data)}.value
            }
            // A slider or picker could have changed while a slow volume was
            // writing. Keep those local edits and send them on the next run.
            let latest=store.snapshot()
            var final=merged
            for k in PreferenceSync.allowed where latest[k] != current[k] {
                final.entries[k] = .init(value:latest[k],at:Date())
            }
            let diff=final.differences(in:latest)
            if diff.count>0{
                undo=try store.apply(diff);added=[];undoLabel="撤销上次同步"
                refresh(displayOnly:true)
            }
            saveCache(final)
            status="已同步 · "+Date().formatted(date:.omitted,time:.standard)+" · 本机更新 \(diff.count) 项"
        }catch{issue=error.localizedDescription}
    }
    func importFile(_ file:PreferenceFile,includeActions:Bool,catalog:ScriptCatalog) throws {
        let checked=try PreferenceFile.decode(file.encode())
        let diff=store.differences(from:checked.values)
        let actions=includeActions ? Self.newActions(checked.actions,excluding:catalog.actions):[]
        guard diff.count>0 || !actions.isEmpty else{message="配置相同，没有需要更新的项目。";return}
        let previous=try store.apply(diff)
        do{ if !actions.isEmpty {try catalog.replaceAll(catalog.actions + actions)} }
        catch{try store.apply(previous);throw error}
        undo=previous;added=actions;undoLabel="撤销上次导入"
        message="已更新 \(diff.count) 项设置，新增 \(actions.count) 个动作。"
        refresh()
    }
    static func newActions(_ incoming:[PortableAction],excluding existing:[LocalAction])->[LocalAction] {
        var new=[LocalAction]()
        for entry in incoming where entry.valid{
            let all=existing+new
            guard !all.contains(where:{$0.script==entry.script}) else{continue}
            var title=entry.title
            var n=1
            while all.contains(where:{$0.title==title}){
                title=String(entry.title.prefix(230))+"（导入 \(n)）";n+=1
            }
            new.append(LocalAction(title:title,script:entry.script))
        }
        return new
    }
    func reset() throws{
        let subset=Set(store.snapshot().keys)
        guard !subset.isEmpty else{message="当前已是默认设置。";return}
        undo=try store.apply(.init(clear:subset));added=[];undoLabel="撤销恢复默认"
        message="已还原 \(subset.count) 项偏好。";refresh()
    }
    func rollback(_ catalog:ScriptCatalog) throws{
        guard let change=undo else{return}
        // Do not discard an imported action that the user subsequently edited.
        let remaining=catalog.actions.filter{!added.contains($0)}
        if remaining.count != catalog.actions.count{try catalog.replaceAll(remaining)}
        try store.apply(change)
        added=[];undo=nil;undoLabel="";message="已经恢复上次更改前的配置。"
        refresh()
    }
    private func refresh(displayOnly:Bool=false){
        guard store.defaults === UserDefaults.standard else{return}
        if !displayOnly {
            LocalKeys.shared.reload();MouseBook.shared.reload()
            GlobalSnip.shared.configure();ToolShortcutManager.invalidate()
            SizeShelf.shared.reload()
            Loom.delegate?.rebindStudio()
        }
        LoomTheme.apply()
        CaptureOrb.shared.update()
        NotificationCenter.default.post(name:.loomChanged,object:nil)
    }
}
