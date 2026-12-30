import AVFoundation
import SwiftUI

/// Turns the recap into a picture or a video.
@MainActor
enum RecapExport {
    private static let pixels = Int(RecapScene.side) * 2

    static func image(_ recap: Recap, time: Double = RecapScene.duration) throws -> CGImage {
        let renderer = ImageRenderer(content: RecapScene(recap: recap, time: time))
        renderer.scale = 2
        renderer.isOpaque = true
        guard let image = renderer.cgImage else { throw GooyaError("The recap could not be drawn.") }
        return image
    }

    static func savePicture(_ recap: Recap, to file: URL, time: Double = RecapScene.duration) throws {
        let bitmap = NSBitmapImageRep(cgImage: try image(recap, time: time))
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw GooyaError("The picture could not be saved.") }
        try data.write(to: file, options: .atomic)
    }

    static func saveVideo(_ recap: Recap, to file: URL, progress: (Double) -> Void = { _ in }) async throws {
        // Written elsewhere first, so a failure never leaves a broken file or loses the one being replaced.
        let draft = URL.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: draft) }
        let writer = try AVAssetWriter(outputURL: draft, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: pixels, AVVideoHeightKey: pixels,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: pixels, kCVPixelBufferHeightKey as String: pixels,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? GooyaError("The video could not be saved.") }
        writer.startSession(atSourceTime: .zero)
        let rate = 30, frames = Int(RecapScene.duration) * rate
        for frame in 0...frames {
            // Sleeping between frames keeps the talk key working during an export.
            repeat { try await Task.sleep(for: .milliseconds(1)) } while !input.isReadyForMoreMediaData && writer.status == .writing
            let drawn = try autoreleasepool {
                guard let pool = adaptor.pixelBufferPool else { return false }
                let buffer = try buffer(of: image(recap, time: Double(frame) / Double(rate)), from: pool)
                return adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(rate)))
            }
            guard drawn else {
                writer.cancelWriting()
                throw writer.error ?? GooyaError("The video could not be saved.")
            }
            progress(Double(frame) / Double(frames))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? GooyaError("The video could not be saved.") }
        if FileManager.default.fileExists(atPath: file.path) {
            _ = try FileManager.default.replaceItemAt(file, withItemAt: draft)
        } else {
            try FileManager.default.moveItem(at: draft, to: file)
        }
    }

    private static func buffer(of image: CGImage, from pool: CVPixelBufferPool) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
        guard let buffer = made else { throw GooyaError("The video could not be saved.") }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        // Not converted to the video color space, because most players show it lighter than the picture.
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: pixels, height: pixels, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { throw GooyaError("The video could not be saved.") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        return buffer
    }
}
