#if os(macOS)
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision

/// Pictures: asked of Codex, which paints on your ChatGPT plan, and changed on this Mac for nothing.
enum StudioImage {
    /// Each from -1 to 1; 0 leaves it as it is.
    struct Adjust: Codable, Equatable {
        var light = 0.0, contrast = 0.0, color = 0.0, warmth = 0.0, sharpness = 0.0
        var changes: Bool { self != Adjust() }
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static let context = CIContext(options: [.cacheIntermediates: false])
    static let longest: CGFloat = 12_000
    /// More than any camera's: a small file can claim to be a picture that fills the memory.
    static let mostPoints: CGFloat = 250_000_000

    static func load(_ url: URL) throws -> CIImage {
        guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]), image.extent.width >= 1, image.extent.height >= 1,
              max(image.extent.width, image.extent.height) <= 30_000, image.extent.width * image.extent.height <= mostPoints else { throw Failure("That picture couldn't be read.") }
        return image
    }

    static func save(_ image: CIImage, to url: URL) throws {
        let whole = image.transformed(by: .init(translationX: -image.extent.minX.rounded(.down), y: -image.extent.minY.rounded(.down)))
        try context.writePNGRepresentation(of: whole, to: url, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    static func adjusted(_ image: CIImage, _ adjust: Adjust) -> CIImage {
        guard adjust.changes else { return image }
        var made = image
        if adjust.light != 0 {
            let filter = CIFilter.exposureAdjust()
            filter.inputImage = made
            filter.ev = Float(adjust.light * 1.5)
            made = filter.outputImage ?? made
        }
        if adjust.contrast != 0 || adjust.color != 0 {
            let filter = CIFilter.colorControls()
            filter.inputImage = made
            filter.contrast = Float(1 + adjust.contrast * 0.4)
            filter.saturation = Float(1 + adjust.color * (adjust.color > 0 ? 0.8 : 1))
            made = filter.outputImage ?? made
        }
        if adjust.warmth != 0 {
            let filter = CIFilter.temperatureAndTint()
            filter.inputImage = made
            filter.neutral = CIVector(x: 6500 + adjust.warmth * 2000, y: 0)
            filter.targetNeutral = CIVector(x: 6500, y: 0)
            made = filter.outputImage ?? made
        }
        if adjust.sharpness > 0 {
            let filter = CIFilter.sharpenLuminance()
            filter.inputImage = made
            filter.sharpness = Float(adjust.sharpness * 1.5)
            made = filter.outputImage ?? made
        } else if adjust.sharpness < 0 {
            let filter = CIFilter.gaussianBlur()
            filter.inputImage = made.clampedToExtent()
            filter.radius = Float(-adjust.sharpness * max(image.extent.width, image.extent.height) / 200)
            made = filter.outputImage ?? made
        }
        return made.cropped(to: image.extent)
    }

    static func enlarged(_ image: CIImage) throws -> CIImage {
        guard max(image.extent.width, image.extent.height) * 2 <= longest else { throw Failure("It's as large as the Studio makes them.") }
        let filter = CIFilter.lanczosScaleTransform()
        filter.inputImage = image.clampedToExtent()
        filter.scale = 2
        guard let made = filter.outputImage else { throw Failure("It couldn't be enlarged.") }
        let size = CGRect(x: image.extent.minX * 2, y: image.extent.minY * 2, width: image.extent.width * 2, height: image.extent.height * 2)
        let sharpen = CIFilter.sharpenLuminance()
        sharpen.inputImage = made.cropped(to: size)
        sharpen.sharpness = 0.3
        return (sharpen.outputImage ?? made).cropped(to: size)
    }

    /// The largest part of that shape, around what the eye goes to.
    static func cropped(_ image: CIImage, to shape: StudioProject.Shape) -> CIImage {
        let whole = image.extent, size = shape.size(1600)
        let ratio = CGFloat(size.width) / CGFloat(size.height)
        let width = min(whole.width, whole.height * ratio), height = min(whole.height, width / ratio)
        var middle = CGPoint(x: whole.midX, y: whole.midY)
        let look = VNGenerateAttentionBasedSaliencyImageRequest()
        try? VNImageRequestHandler(ciImage: image).perform([look])
        if let boxes = look.results?.first?.salientObjects, let first = boxes.first?.boundingBox {
            let box = boxes.dropFirst().reduce(first) { $0.union($1.boundingBox) }
            middle = CGPoint(x: whole.minX + box.midX * whole.width, y: whole.minY + box.midY * whole.height)
        }
        let x = min(max(middle.x - width / 2, whole.minX), whole.maxX - width), y = min(max(middle.y - height / 2, whole.minY), whole.maxY - height)
        return image.cropped(to: CGRect(x: x.rounded(), y: y.rounded(), width: width.rounded(.down), height: height.rounded(.down)))
    }

    /// What's in front, with nothing behind it.
    static func cutOut(_ image: CIImage) throws -> CIImage {
        guard #available(macOS 14, *) else { throw Failure("Taking the background out needs macOS 14 or later.") }
        let find = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(ciImage: image)
        try handler.perform([find])
        guard let found = find.results?.first, !found.allInstances.isEmpty else { throw Failure("Nothing stands out from the background in this picture.") }
        return CIImage(cvPixelBuffer: try found.generateMaskedImage(ofInstances: found.allInstances, from: handler, croppedToInstancesExtent: false))
    }

    // MARK: Asking for one

    static func message(_ text: String, shape: StudioProject.Shape, changing: Bool) -> String {
        """
        Make one picture with your built-in image generation tool, then copy it into this folder as `result.png`. Do nothing else.
        \(changing ? "The attached picture is the one to change. Change only what the user asks for, and keep everything else in it as it is." : "Shape: \(shape.rawValue).")
        What the user wants: \(text)
        When it's there, answer in one short plain sentence about the picture, without mentioning files or tools. If you can't make it, say why in one sentence.
        """
    }
}
#endif
