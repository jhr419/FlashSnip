// FlashSnip • modified from macshot (GPL-3.0) on 2026-12-30. See NOTICE.md.
import CoreGraphics
import Foundation
import Vision

// App-only entry points. VisionOCR.swift is also compiled into the OCR service,
// which must not know about the client that talks to it.
extension VisionOCR {

    /// All consumers share the same recovery path, including geometry-based tools.
    /// Pass `includeCharacterBoxes` when the caller needs `boundingBox(for:)`
    /// on substrings (PII redaction); it costs one Vision lookup per character.
    nonisolated static func performTextRecognition(
        cgImage: CGImage,
        includeCharacterBoxes: Bool = false,
        preferredLanguages:[String]=userLanguages(),
        completionHandler: @escaping ([OCRTextObservation], Error?) -> Void
    ) {
        Task.detached(priority:.userInitiated) {
            do {
                let lines = try await readLines(cgImage,preferred:preferredLanguages,characterBoxes:includeCharacterBoxes)
                completionHandler(lines,nil)
            } catch {completionHandler([],error)}
        }
    }

    /// Warm Vision usually wins without starting a second model. During a
    /// cold system model compile, a small independent local reader can supply
    /// text without waiting for the service. A cancelled page ticket resumes
    /// immediately even if Vision itself won't accept cancellation.
    nonisolated static func readLines(_ image:CGImage,preferred:[String],characterBoxes:Bool=false,
                                       engine:ReadingEngine = .preferred,documentAttempted:Bool=false) async throws -> [OCRTextObservation] {
        try Task.checkCancellation()
        let client=OCRServiceClient.shared
        if #available(macOS 26.0,*), engine != .compact, !documentAttempted {
            if engine == .automatic, client.serviceName != nil, LocalReader.executable != nil {
                let found=await withTaskGroup(of:[OCRTextObservation]?.self,returning:[OCRTextObservation]?.self) { group in
                    group.addTask(priority:.userInitiated) {
                        guard let page=await recognizedPage(image,preferred:preferred) else {return nil}
                        let lines=pageLines(page)
                        return lines.isEmpty ? nil : lines
                    }
                    group.addTask(priority:.userInitiated) {
                        do {try await Task.sleep(for:.milliseconds(650))}
                        catch {return nil}
                        return await LocalReader.recognize(image)
                    }
                    for await result in group {
                        if let result {group.cancelAll();return result}
                    }
                    return nil
                }
                try Task.checkCancellation()
                if let found {return found}
            } else if let page=await recognizedPage(image,preferred:preferred) {
                let found=pageLines(page)
                if !found.isEmpty{return found}
            }
        } else if engine != .vision, let local=await LocalReader.recognize(image) {
            try Task.checkCancellation()
            return local
        }
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            client.recognize(cgImage:image,preferredLanguages:preferred,includeCharacterBoxes:characterBoxes) { lines,error,_ in
                if let error, lines.isEmpty {continuation.resume(throwing:error)}
                else {continuation.resume(returning:lines)}
            }
        }
    }

    @available(macOS 26.0, *)
    nonisolated static func recognizedPage(_ image: CGImage, preferred: [String] = userLanguages()) async -> DocumentObservation.Container? {
        let client = OCRServiceClient.shared
        guard client.serviceName != nil else {
            // The XCTest runner has no embedded XPC service.
            return await readPageLocally(image, preferred: preferred)
        }
        guard let data = await client.documentData(image, languages: preferred), !Task.isCancelled else { return nil }
        return try? PropertyListDecoder().decode(DocumentObservation.Container.self, from: data)
    }

    @available(macOS 26.0, *)
    nonisolated static func pageLines(_ page:DocumentObservation.Container) -> [OCRTextObservation] {
        page.text.lines.compactMap { line in
            guard let candidate = line.topCandidates(1).first else { return nil }
            return OCRTextObservation(text:candidate.string,boundingBox:line.boundingBox.cgRect,
                substringBounds:{ candidate.boundingBox(for:$0)?.boundingBox.cgRect })
        }
    }

    nonisolated static func performTextAndQRCodeRecognition(
        cgImage: CGImage,
        completionHandler: @escaping (OCRScanResult) -> Void
    ) {
        performTextRecognition(cgImage: cgImage) { observations, _ in
            let text = observations.map(\.text).joined(separator: "\n")
            let qrCodes = detectQRCodes(cgImage: cgImage)
            completionHandler(OCRScanResult(text: text, qrCodes: qrCodes, lines: observations))
        }
    }
}
