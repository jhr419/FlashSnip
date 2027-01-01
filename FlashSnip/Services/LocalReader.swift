import Foundation
import Darwin
import CoreGraphics

/// All three options are on-device. The structured document API has
/// extra layout information, and PP-OCR can run while macOS prepares it.
nonisolated enum ReadingEngine: Int, CaseIterable, Sendable {
    case automatic, vision, compact
    var label: String {
        switch self {
        case .automatic: return "自动选择"
        case .vision: return "系统 Vision"
        case .compact: return "快速识别 · PP-OCR"
        }
    }
    static var preferred: Self { Self(rawValue: UserDefaults.standard.integer(forKey: "loomReadingEngine")) ?? .automatic }
}

nonisolated struct LocalTextLine: Decodable, Sendable {
    let text: String
    let x, y, width, height, confidence: Double
    let anchors: [Double]
    let vertical: Bool
    func observation() -> OCRTextObservation? {
        let rect = CGRect(x:x,y:y,width:width,height:height).intersection(.init(x:0,y:0,width:1,height:1))
        let chars = Array(text)
        guard !rect.isNull, !rect.isEmpty, confidence >= 0.5, chars.count <= 8192,
              !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return nil }
        // CTC frame centres give more precise selection on mixed-width lines.
        // A grapheme may span several model symbols. In that case estimate
        // positions with the type widths instead of indexing by UTF-8 bytes.
        let weights = chars.map { c in c.isASCII ? (c.isWhitespace ? 0.32 : 0.57) : 1.0 }
        let total = max(0.01,weights.reduce(0,+))
        let useAnchors = anchors.count == chars.count && anchors.allSatisfy{ $0.isFinite && (0...1).contains($0) }
        var previous=0.0, extent=0.0
        var boxes=[CGRect?]()
        var edges=[CGFloat(0)]
        for i in chars.indices {
            extent += weights[i]
            let limit: Double
            if i == chars.count-1 { limit = 1 }
            else if useAnchors {
                limit = min(1, max(previous, (anchors[i]+anchors[i+1])/2))
            } else { limit = min(1,extent/total) }
            if chars[i].isWhitespace { boxes.append(nil) }
            else if vertical {
                boxes.append(CGRect(x:rect.minX,y:rect.maxY-rect.height*limit,
                                    width:rect.width,height:max(0,rect.height*(limit-previous))))
            } else {
                boxes.append(CGRect(x:rect.minX+rect.width*previous,y:rect.minY,
                                    width:max(0,rect.width*(limit-previous)),height:rect.height))
            }
            previous=limit
            edges.append(limit)
        }
        let spans=boxes
        return OCRTextObservation(text:text,boundingBox:rect,vertical:vertical,edges:edges,substringBounds:{ [text] in
            OCRCharacterBoxes.union(text:text,boxes:spans,range:$0)
        })
    }
}

/// An isolated helper bounds image/model memory and keeps input off disk.
/// A single queue also bounds CPU and RAM when restoring many selectable pins.
nonisolated enum LocalReader {
    private static let queue=DispatchQueue(label:"local.pinloom.recognize-compact",qos:.userInitiated)
    static var executable: URL? {
        guard let home=Bundle.main.executableURL?.deletingLastPathComponent() else {return nil}
        let program=home.appendingPathComponent("FlashSnipReader")
        return FileManager.default.isExecutableFile(atPath:program.path) ? program:nil
    }

    static func run(_ image: CGImage, process: Process = Process(), cancelled: () -> Bool = { false }) throws -> Data {
        guard let url=executable, let resources=Bundle.main.resourceURL else { throw StudioError("缺少本地文字识别组件。") }
        guard !cancelled(), image.width <= 32_000, image.height <= 32_000,
              image.width*image.height<=32*1024*1024, let surface=OCRServicePixels.pack(image) else {
            throw StudioError("图片过大，请缩小识别范围。")
        }
        let input=Pipe(), output=Pipe()
        // A faster Vision reply may cancel the child during a large write.
        // Turn a closed pipe into a recoverable write error for this fd only.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        process.executableURL=url
        process.arguments=[resources.appendingPathComponent("TextModels").path,String(image.width),String(image.height)]
        process.standardInput=input
        process.standardOutput=output
        process.standardError=FileHandle.nullDevice
        if cancelled(){throw CancellationError()}
        try process.run()
        if cancelled(), process.isRunning { process.terminate() }
        let deadline=DispatchWorkItem { [weak process] in
            if let process, process.isRunning { process.terminate() }
        }
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+45,execute:deadline)
        defer {deadline.cancel()}
        do {try input.fileHandleForWriting.write(contentsOf:surface.data)}
        catch {if process.isRunning {process.terminate()}}
        try? input.fileHandleForWriting.close()
        let data=output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard !cancelled() else {throw CancellationError()}
        guard process.terminationStatus==0, !data.isEmpty else {throw StudioError("快速识别未能完成，尝试系统识别。")}
        return data
    }

    static func decode(_ data: Data) throws -> [OCRTextObservation] {
        try JSONDecoder().decode([LocalTextLine].self,from:data).compactMap { $0.observation() }
    }

    static func recognize(_ image: CGImage) async -> [OCRTextObservation]? {
        guard executable != nil else {return nil}
        let job=OCRPageTicket(), process=Process()
        let data: Data? = await withTaskCancellationHandler(operation:{
            await withCheckedContinuation { continuation in
                guard job.register(continuation) else {return}
                queue.async {
                    guard !job.isFinished else {return}
                    job.finish(try? run(image,process:process,cancelled:{job.isFinished}))
                }
            }
        },onCancel:{
            job.finish()
            if process.isRunning {process.terminate()}
        })
        guard let data, !Task.isCancelled else {return nil}
        return try? decode(data)
    }
}

extension OCRTextObservation {
    /// Compute once off the main thread. Vision sometimes returns identical
    /// boxes for every character in a word. Divide such runs by glyph width
    /// and retain the measured boundary between neighbouring words.
    nonisolated func edgesForSelection(vertical:Bool) -> [CGFloat]? {
        if let selectionEdges {return selectionEdges}
        let n=text.count
        guard n>1,n<=512,boundingBox.width>0,boundingBox.height>0 else{return nil}
        var start=text.startIndex
        var result=[CGFloat](repeating:0,count:n+1)
        var sizes=[CGFloat]()
        var points=[(Int,CGFloat,CGFloat)]()
        for i in 0..<n{
            let end=text.index(after:start),c=text[start]
            sizes.append(c.isASCII ? (c.isWhitespace ? 0.32:0.57):1)
            if !c.isWhitespace,let r=boundingBox(for:start..<end),r.width>0,r.height>0 {
                let a=vertical ? (boundingBox.maxY-r.maxY)/boundingBox.height : (r.minX-boundingBox.minX)/boundingBox.width
                let b=vertical ? (boundingBox.maxY-r.minY)/boundingBox.height : (r.maxX-boundingBox.minX)/boundingBox.width
                if a.isFinite,b.isFinite,a<1,b>0 {points.append((i,max(0,a),min(1,b)))}
            }
            start=end
        }
        guard !points.isEmpty else {return nil}
        func interpolate(_ i:Int,_ j:Int,_ lower:CGFloat,_ upper:CGFloat) {
            guard i<j else{return}
            let sum=sizes[i..<j].reduce(0,+)
            var value=lower
            for index in i..<j {
                value+=(upper-lower)*sizes[index]/sum
                result[index+1]=value
            }
        }
        var cursor=0,position:CGFloat=0
        for (left,right) in zip(points,points.dropFirst()){
            guard left.2 <= right.1+0.01 else{continue}
            let boundary=right.0==left.0+1 ? (left.2+right.1)/2 : left.2
            guard boundary>position, boundary<1 else{continue}
            interpolate(cursor,left.0+1,position,boundary)
            position=boundary
            cursor=left.0+1
            if cursor<right.0,right.1>position,right.1<1 {
                interpolate(cursor,right.0,position,right.1)
                cursor=right.0
                position=right.1
            }
        }
        interpolate(cursor,n,position,1)
        result[n]=1
        return result
    }
}
