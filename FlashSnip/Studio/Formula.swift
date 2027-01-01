import Foundation
import AppKit
import WebKit

struct FormulaArt {
    let latex: String
    let svg: String
    let mathML: String
    let image: NSImage
}

struct StudioError: LocalizedError {
    let message: String
    nonisolated init(_ message: String) { self.message = message }
    nonisolated var errorDescription: String? { message }
}

enum FormulaReader {
    /// Running the neural net in a separate process returns its memory to the
    /// system after each read and isolates the GUI from malformed inputs.
    nonisolated static func read(_ data: Data, bundle: Bundle = .main) throws -> String {
        guard let home = bundle.executableURL?.deletingLastPathComponent() else {
            throw StudioError("未找到内置公式识别资源。")
        }
        let executable = home.appendingPathComponent("FlashSnipFormula")
        guard FormulaModels.installed else { throw StudioError(FormulaModels.missing) }
        let models = FormulaModels.directory
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw StudioError("缺少公式引擎，请使用完整的 FlashSnip 应用包。")
        }
        let task = Process()
        task.executableURL = executable
        task.arguments = [models.path]
        let input = Pipe(), output = Pipe()
        task.standardInput = input
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        try task.run()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now()+35) {
            if task.isRunning { task.terminate() }
        }
        do { try input.fileHandleForWriting.write(contentsOf: data) }
        catch { if task.isRunning { task.terminate() } }
        try? input.fileHandleForWriting.close()
        let result = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0, let value = String(data: result, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { throw StudioError("未能读出公式。请只框选一条清晰、完整的公式后重试。") }
        return value
    }
    nonisolated static func candidate(_ text: String) -> String? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count <= 2_000, !s.isEmpty, s.range(of: #"^[A-Za-z]:[\\/]"#, options: .regularExpression) == nil else { return nil }
        for pair in [("$$","$$"),("$","$"),(#"\("#,#"\)"#),(#"\["#,#"\]"#)] {
            if s.hasPrefix(pair.0) && s.hasSuffix(pair.1) && s.count > pair.0.count + pair.1.count {
                return String(s.dropFirst(pair.0.count).dropLast(pair.1.count))
            }
        }
        if s.range(of: #"\\(begin|frac|dfrac|tfrac|alpha|beta|gamma|theta|delta|sigma|omega|pi|sqrt|sum|prod|int|lim|vec|hat|overline|infty|sin|cos|log|left|mathbb|mathbf|partial|cdot|pm|lambda)\b"#,options:.regularExpression) != nil { return s }
        return nil
    }
}

/// A local MathJax SVG renderer. Formulas are JS arguments (never interpolated
/// source). Disable dynamic extensions, network, links, embeds and styles in TeX.
final class FormulaTypesetter: NSObject, WKNavigationDelegate {
    static let shared = FormulaTypesetter()
    private var browser: WKWebView?
    private var loading: [CheckedContinuation<WKWebView, Error>] = []
    private var ready = false
    private func engine() async throws -> WKWebView {
        if let browser, ready { return browser }
        return try await withCheckedThrowingContinuation { continuation in
            loading.append(continuation)
            if browser != nil { return }
            guard let script = Bundle.main.url(forResource: "MathJax", withExtension: "txt") ?? Bundle(for: FormulaTypesetter.self).url(forResource:"MathJax",withExtension:"txt"),
                  let code = try? String(contentsOf: script, encoding: .utf8) else {
                fail(StudioError("无法加载内置公式排版组件。")); return
            }
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            let web = WKWebView(frame: CGRect(x: 0,y: 0,width: 980,height: 380), configuration: config)
            browser = web; web.navigationDelegate = self
            let html = """
            <!doctype html><meta charset="UTF-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:">
            <style>body{margin:0;background:white;color:#121c2e;font:28px system-ui}</style>
            <script>window.MathJax={startup:{typeset:false},tex:{packages:['base','ams','newcommand','noundefined','boldsymbol'],maxMacros:1000,maxBuffer:8192},svg:{fontCache:'none'}};</script>
            <script>\(code.replacingOccurrences(of:"</script",with:"<\\/script"))</script><body></body>
            """
            web.loadHTMLString(html, baseURL: nil)
            DispatchQueue.main.asyncAfter(deadline: .now()+12) { [weak self, weak web] in
                if let self, let web, self.browser === web, !self.ready { self.fail(StudioError("公式排版超时，请重试。")) }
            }
        }
    }
    private func fail(_ error: Error) {
        browser = nil; ready = false
        let waiting = loading; loading.removeAll()
        waiting.forEach { $0.resume(throwing: error) }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === browser else { return }
        ready = true
        let waiting = loading; loading.removeAll()
        waiting.forEach { $0.resume(returning: webView) }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { fail(StudioError("排版进程已退出，请重试。")) }
    func render(_ input: String) async throws -> FormulaArt {
        let latex = FormulaReader.candidate(input) ?? input
        guard !latex.isEmpty, latex.count <= 4_096, latex.range(of: #"\\(href|url|require|cssId|style|class|includegraphics|html|unicode|def|gdef|newcommand|renewcommand|input|include|write|read)\b"#, options: .regularExpression) == nil else {
            throw StudioError("请使用不含外部资源和宏定义的数学公式。")
        }
        let web = try await engine()
        let js = #"""
        await MathJax.startup.promise;
        const box = MathJax.tex2svg(source, {display:true});
        const svg = box.querySelector('svg');
        if(!svg || svg.querySelector('[data-mml-node="merror"],[data-mml-node="mtext"][fill="red"]')) return {bad:true};
        const dim = svg.getAttribute('viewBox').trim().split(/\s+/).map(Number);
        const sc = Math.min(.030, 2200/dim[2], 1200/dim[3]);
        const w = Math.max(1,Math.ceil(dim[2]*sc)), h = Math.max(1, Math.ceil(dim[3]*sc));
        svg.setAttribute("width",String(w));svg.setAttribute("height",String(h));svg.setAttribute("color","#18243b");
        svg.removeAttribute("style");
        const code = new XMLSerializer().serializeToString(svg);
        const mml = MathJax.tex2mml(source,{display:true});
        const canvas = document.createElement("canvas");
        canvas.width=3*(w+40);canvas.height=3*(h+32);
        const ctx=canvas.getContext("2d");
        ctx.fillStyle="#fff";ctx.fillRect(0,0,canvas.width,canvas.height);
        let image = new Image();
        const result = new Promise((yes,no)=>{image.onload=yes;image.onerror=()=>no(new Error("svg"));});
        image.src="data:image/svg+xml;charset=utf-8,"+encodeURIComponent(code);
        await result;
        ctx.drawImage(image,60,48,w*3,h*3);
        return {svg:code,math:mml,png:canvas.toDataURL("image/png").split(",")[1],width:w+40,height:h+32};
        """#
        let v = try await web.callAsyncJavaScript(js, arguments: ["source":latex], in: nil, contentWorld: .page)
        guard let fields = v as? [String:Any], let svg = fields["svg"] as? String, let math = fields["math"] as? String,
              let png = fields["png"] as? String, let data = Data(base64Encoded: png), let image = NSImage(data:data),
              let w = fields["width"] as? NSNumber, let h = fields["height"] as? NSNumber else { throw StudioError("LaTeX 语法无效，检查括号和命令后重试。") }
        image.size = CGSize(width: w.doubleValue, height: h.doubleValue)
        return FormulaArt(latex: latex, svg: svg, mathML: math, image: image)
    }
}
