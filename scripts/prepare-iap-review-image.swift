// Encode the existing native purchase-screen capture as an opaque review PNG.
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 3 else { fatalError("Input and output PNG paths required") }
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
      let space = CGColorSpace(name: CGColorSpace.sRGB) else { fatalError("Native capture unavailable") }
let width = 2560, height = 1600
guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                              bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    else { fatalError("Opaque review image allocation failed") }
context.setFillColor(CGColor(red: 0.96, green: 0.965, blue: 0.97, alpha: 1))
context.fill(CGRect(x: 0, y: 0, width: width, height: height))
context.interpolationQuality = .high
let captureWidth = image.width * 2, captureHeight = image.height * 2
context.draw(image, in: CGRect(x: (width-captureWidth)/2, y: (height-captureHeight)/2,
                              width: captureWidth, height: captureHeight))
try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
guard let opaque = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { fatalError("Review PNG encoding failed") }
CGImageDestinationAddImage(destination, opaque, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Review PNG write failed") }
print("Prepared opaque \(width)x\(height) IAP review PNG from the native StoreKit capture")
