import AppKit
import ImageIO
import Vision

struct ImageTextRegion: Codable, Equatable {
    var text: String
    var x: Double
    var y: Double
    var width: Double
    var height: Double
}

enum ImageTools {
    static func imageData(in payload: PastePayload) -> Data? {
        let all = payload.items.flatMap(\.self)
        return all.first { $0.type == NSPasteboard.PasteboardType.png.rawValue }?.data
            ?? all.first { $0.type == NSPasteboard.PasteboardType.tiff.rawValue }?.data
    }

    static func recognize(_ data: Data) throws -> [ImageTextRegion] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        try VNImageRequestHandler(data: data).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            let box = observation.boundingBox
            return ImageTextRegion(text: text, x: box.minX, y: box.minY, width: box.width, height: box.height)
        }
    }

    static func rotated(_ data: Data, clockwise: Bool) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let original = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let context = CGContext(data: nil, width: original.height, height: original.width,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: CGFloat(original.height) / 2, y: CGFloat(original.width) / 2)
        context.rotate(by: clockwise ? -.pi / 2 : .pi / 2)
        context.draw(original, in: CGRect(x: -CGFloat(original.width) / 2, y: -CGFloat(original.height) / 2,
                                         width: CGFloat(original.width), height: CGFloat(original.height)))
        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
