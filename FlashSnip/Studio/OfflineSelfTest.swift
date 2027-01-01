import Foundation
import AppKit

/// A packaging smoke test. Takes no input, registers no hotkeys, never
/// starts NSApplication and does not request TCC access or modify settings.
enum OfflineSelfTest{
    static func run()throws{
        guard let resources=Bundle.main.resourceURL,let home=Bundle.main.executableURL?.deletingLastPathComponent(),BuildVariant.isOffline else{
            throw StudioError("未找到离线应用资源。")
        }
        let files:[(String,Int)]=[
            ("MathJax.txt",1_000_000),("AppIcon.icns",1024),("ScriptPrelude.js",2048),
            ("Documentation/Licenses/NOTICE.md",512),
            ("Documentation/使用指南.html",8192),("Documentation/功能对照.html",8192),
            ("Documentation/Images/home.png",8192),("Documentation/Style.css",512),
            ("TextModels/PP-OCRv6_det_small.onnx",9_000_000),("TextModels/PP-OCRv6_rec_small.onnx",21_000_000),

        ]
        for (file,minimum) in files{
            guard let size=try resources.appendingPathComponent(file).resourceValues(forKeys:[.fileSizeKey]).fileSize,size>=minimum else{throw StudioError("缺少资源 "+file)}
        }
        for name in ["FlashSnipReader","FlashSnipFormula","FlashSnipScript","../XPCServices/FlashSnipOCR.xpc/Contents/MacOS/FlashSnipOCR"]{
            guard FileManager.default.isExecutableFile(atPath:home.appendingPathComponent(name).path) else{throw StudioError("缺少组件 "+name)}
        }
        let js=Process(),send=Pipe(),receive=Pipe()
        js.executableURL=home.appendingPathComponent("FlashSnipScript")
        js.arguments=[resources.appendingPathComponent("ScriptPrelude.js").path]
        js.standardInput=send;js.standardOutput=receive
        try js.run()
        let sample=Data("if(flashsnip!==pinloom || flashsnip!==pixpin || flashsnip.genRect(3,4,5,6).width!==5)throw Error('rect');".utf8)
        var n=UInt32(sample.count).bigEndian
        let packet=Data(bytes:&n,count:4)+sample
        try send.fileHandleForWriting.write(contentsOf:packet)
        try send.fileHandleForWriting.close()
        let result=receive.fileHandleForReading.readDataToEndOfFile()
        js.waitUntilExit()
        guard js.terminationStatus==0, result.count>4,
              let parsed=try JSONSerialization.jsonObject(with:result.dropFirst(4)) as? [String:Any],parsed["ok"] as? Bool==true else{throw StudioError("脚本子进程检查未通过。")}
        guard let image=Loom.bitmap(.init(width:180,height:76),{rect in
            NSColor.white.setFill();rect.fill()
            NSColor.black.setFill()
            CGRect(x:26,y:48,width:28,height:4).fill();CGRect(x:38,y:36,width:4,height:28).fill()
            CGRect(x:84,y:47,width:36,height:4).fill();CGRect(x:84,y:33,width:36,height:4).fill()
        }),image.loomPNG != nil else{throw StudioError("无法编码内存测试图像。")}
        var sampleImage=try ImageEncoder.PreparedImage(image)
        sampleImage.quality=0.85
        for format in [ImageEncoder.Format.jpeg,.webp,.png]{
            sampleImage.format=format
            guard let data=sampleImage.encode(),!data.isEmpty else{throw StudioError("图像编码检查未通过。")}
        }
        guard let word=Loom.bitmap(.init(width:480,height:112),scale:1,{ rect in
            NSColor.white.setFill();rect.fill()
            ("Apple 1234" as NSString).draw(at:.init(x:24,y:25),withAttributes:[.font:NSFont.systemFont(ofSize:44),.foregroundColor:NSColor.black])
        })?.loomCG else{throw StudioError("测试图像不可用。")}
        let sampleText=try LocalReader.decode(LocalReader.run(word))
        guard sampleText.contains(where:{$0.text.contains("Apple")}) else{throw StudioError("本地文字模型未能读出测试文字。")}
        guard !FileManager.default.fileExists(atPath:resources.appendingPathComponent("FormulaModels").path) else {
            throw StudioError("发布包不应包含外部公式模型。")
        }
        guard FormulaReader.candidate("$x=1$") == "x=1" else { throw StudioError("公式文本检查未通过。") }
        let content=TableContent([["item","value"],["A","10"]])
        guard OfficeArchive.workbook(content,style:TableStyle()).starts(with:[0x50,0x4b]) else{throw StudioError("表格导出检查未通过。")}
        print("FlashSnip self-test PASS · offline resources · script IPC · image codecs · PP-OCR · formula text · workbook")
    }
}
