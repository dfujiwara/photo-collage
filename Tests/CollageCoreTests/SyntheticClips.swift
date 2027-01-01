import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import Testing
import VideoToolbox
import Vision

/// A colour as 0-255 sRGB components.
struct RGB: Equatable {
    var red: Int, green: Int, blue: Int

    static let red = RGB(red: 230, green: 20, blue: 20)
    static let green = RGB(red: 20, green: 200, blue: 20)
    static let blue = RGB(red: 20, green: 20, blue: 230)
    static let white = RGB(red: 255, green: 255, blue: 255)

    /// Whether `other` is this colour, give or take what video compression does to it.
    func matches(_ other: RGB, tolerance: Int = 60) -> Bool {
        abs(red - other.red) <= tolerance && abs(green - other.green) <= tolerance
            && abs(blue - other.blue) <= tolerance
    }

    /// The brightest of the channels: how bright a frame of one colour is drawn.
    var brightness: Int { max(red, green, blue) }

    /// Whether this is black, give or take what video compression does to it.
    var isAboutBlack: Bool { brightness < 16 }
}

/// The colour at the middle of a frame.
func middleColor(of frame: CGImage) -> RGB {
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(
        data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
    context?.draw(
        frame,
        in: CGRect(
            x: -CGFloat(frame.width) / 2, y: -CGFloat(frame.height) / 2,
            width: CGFloat(frame.width), height: CGFloat(frame.height)))
    return RGB(red: Int(pixel[0]), green: Int(pixel[1]), blue: Int(pixel[2]))
}

/// The HDR transfer function of a synthetic HDR clip: HLG, as an iPhone records, or PQ.
enum HDRTransfer {
    case hlg, pq

    /// The transfer function as AVFoundation and Core Video name it.
    var name: String {
        self == .hlg ? AVVideoTransferFunction_ITU_R_2100_HLG : AVVideoTransferFunction_SMPTE_ST_2084_PQ
    }
}

/// How a clip's video track says its stored frames are turned to play upright: the preferred transform
/// a camera records when held sideways or upside down, in the track's top-left coordinates.
enum Rotation {
    case none, quarter, half, threeQuarters

    /// The transform for stored frames `width` by `height` pixels, turning them clockwise by 90°,
    /// 180° or 270°.
    func transform(width: Int, height: Int) -> CGAffineTransform {
        let (w, h) = (CGFloat(width), CGFloat(height))
        switch self {
        case .none: return .identity
        case .quarter: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)
        case .half: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case .threeQuarters: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)
        }
    }
}

/// Writes small H.264 clips for tests: solid colours (or vertical bands of colour, left to right),
/// optionally with a steady sine tone as AAC audio. `scenes` changes the colours from each one's
/// time in seconds on. `top` paints the top quarter of the stored frame over the bands, as a marker
/// of which way up it is; `rotation` is the preferred transform the clip plays upright by.
enum SyntheticClip {
    static func write(
        to url: URL, width: Int, height: Int, seconds: Double, bands: [RGB],
        scenes: [(from: Double, bands: [RGB])] = [], top: RGB? = nil, rotation: Rotation = .none,
        tone: Bool = true, fps: Int32 = 30
    ) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            ])
        video.expectsMediaDataInRealTime = false
        video.transform = rotation.transform(width: width, height: height)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: video,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            ])
        writer.add(video)
        let sampleRate = 44_100.0
        var audio: AVAssetWriterInput?
        if tone {
            let input = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
                    AVEncoderBitRateKey: 64_000,
                ])
            input.expectsMediaDataInRealTime = false
            writer.add(input)
            audio = input
        }
        guard writer.startWriting() else { throw writer.error ?? CancellationError() }
        writer.startSession(atSourceTime: .zero)

        // Feed each input from its own queue whenever it is ready, so neither stalls the other.
        let frames = Int((seconds * Double(fps)).rounded())
        let pixels = try frame(width: width, height: height, bands: bands, top: top)
        let scenePixels = try scenes.map {
            (from: $0.from, pixels: try frame(width: width, height: height, bands: $0.bands, top: top))
        }
        let totalSamples = Int(seconds * sampleRate)
        let group = DispatchGroup()
        nonisolated(unsafe) var failed = false

        group.enter()
        nonisolated(unsafe) var index = 0
        video.requestMediaDataWhenReady(on: DispatchQueue(label: "synthetic.video")) {
            while video.isReadyForMoreMediaData && index < frames {
                let time = Double(index) / Double(fps)
                let current = scenePixels.last { $0.from <= time + 1e-9 }?.pixels ?? pixels
                if !adaptor.append(current, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: fps)) {
                    failed = true
                    index = frames
                }
                index += 1
            }
            if index >= frames {
                video.markAsFinished()
                group.leave()
            }
        }
        if let audio {
            group.enter()
            nonisolated(unsafe) var written = 0
            audio.requestMediaDataWhenReady(on: DispatchQueue(label: "synthetic.audio")) {
                while audio.isReadyForMoreMediaData && written < totalSamples {
                    let count = min(4096, totalSamples - written)
                    guard let buffer = try? toneBuffer(start: written, count: count, sampleRate: sampleRate),
                        audio.append(buffer)
                    else {
                        failed = true
                        written = totalSamples
                        break
                    }
                    written += count
                }
                if written >= totalSamples {
                    audio.markAsFinished()
                    group.leave()
                }
            }
        }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            group.notify(queue: .global()) { done.resume() }
        }
        if failed { throw writer.error ?? CancellationError() }
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CancellationError() }
    }

    /// Writes a silent HDR clip as an iPhone (HLG) or other HDR camera (PQ) records one: 10-bit HEVC in
    /// BT.2020 with the given transfer function. Each band holds its SDR colour placed at reference
    /// white the way BT.2408 maps SDR into HDR (SDR white at 203 nits), so a correct conversion back to
    /// SDR gives the same colours.
    static func writeHDR(
        to url: URL, transfer: HDRTransfer, width: Int, height: Int, seconds: Double,
        bands: [RGB], fps: Int32 = 30
    ) async throws {
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let video = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: width, AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel],
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                    AVVideoTransferFunctionKey: transfer.name,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
                ],
            ])
        video.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: video,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
                kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            ])
        writer.add(video)
        guard writer.startWriting() else { throw writer.error ?? CancellationError() }
        writer.startSession(atSourceTime: .zero)
        let pixels = try hdrFrame(width: width, height: height, bands: bands, transfer: transfer)
        for index in 0..<Int((seconds * Double(fps)).rounded()) {
            while !video.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            guard adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(index), timescale: fps)) else {
                throw writer.error ?? CancellationError()
            }
        }
        video.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? CancellationError() }
    }

    /// The SDR Rec. 709 colour's display light in BT.2020 primaries (BT.2087), in nits with SDR white
    /// at BT.2408's 203.
    private static func displayNits(_ color: RGB) -> [Double] {
        // SDR display light, 1 at SDR white (BT.1886, gamma 2.4).
        let sdr = [color.red, color.green, color.blue].map { pow(Double($0) / 255, 2.4) }
        return [
            0.6274 * sdr[0] + 0.3293 * sdr[1] + 0.0433 * sdr[2],
            0.0691 * sdr[0] + 0.9195 * sdr[1] + 0.0114 * sdr[2],
            0.0164 * sdr[0] + 0.0880 * sdr[1] + 0.8956 * sdr[2],
        ].map { $0 * 203 }
    }

    /// The PQ signal, as BT.2020 R'G'B', of an SDR Rec. 709 colour by BT.2408's display-light mapping:
    /// PQ's inverse EOTF (SMPTE ST 2084) of its light out of PQ's 10,000 nits.
    static func pqSignal(_ color: RGB) -> (r: Double, g: Double, b: Double) {
        let (m1, m2) = (0.1593017578125, 78.84375)
        let (c1, c2, c3) = (0.8359375, 18.8515625, 18.6875)
        let signal = displayNits(color).map { nits -> Double in
            let y = pow(nits / 10_000, m1)
            return pow((c1 + c2 * y) / (1 + c3 * y), m2)
        }
        return (signal[0], signal[1], signal[2])
    }

    /// The HLG signal, as BT.2020 R'G'B', of an SDR Rec. 709 colour by BT.2408's display-light mapping.
    static func hlgSignal(_ color: RGB) -> (r: Double, g: Double, b: Double) {
        // Out of HLG's nominal 1000 nits.
        let display = displayNits(color).map { $0 / 1000 }
        // The inverse of HLG's OOTF (system gamma 1.2), then its OETF.
        let luminance = 0.2627 * display[0] + 0.6780 * display[1] + 0.0593 * display[2]
        let gain = luminance > 0 ? pow(luminance, (1 - 1.2) / 1.2) : 0
        let (a, b, c) = (0.17883277, 0.28466892, 0.55991073)
        let signal = display.map { light -> Double in
            let scene = light * gain
            return scene <= 1.0 / 12 ? (3 * scene).squareRoot() : a * log(12 * scene - b) + c
        }
        return (signal[0], signal[1], signal[2])
    }

    /// A 10-bit video-range BT.2020 Y'CbCr 4:2:0 frame of vertical bands of HDR colour.
    private static func hdrFrame(width: Int, height: Int, bands: [RGB], transfer: HDRTransfer) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, nil, &buffer)
        guard let buffer else { throw CancellationError() }
        CVBufferSetAttachment(
            buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020,
            .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, transfer.name as CFString, .shouldPropagate)
        CVBufferSetAttachment(
            buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020,
            .shouldPropagate)
        let codes = bands.map { color -> (y: UInt16, cb: UInt16, cr: UInt16) in
            let (r, g, b) = transfer == .hlg ? hlgSignal(color) : pqSignal(color)
            let luma = 0.2627 * r + 0.6780 * g + 0.0593 * b
            func code(_ value: Double) -> UInt16 { UInt16(max(0, min(1023, value.rounded()))) << 6 }
            return (code(64 + 876 * luma), code(512 + 896 * (b - luma) / 1.8814), code(512 + 896 * (r - luma) / 1.4746))
        }
        func band(_ x: Int) -> Int { min(bands.count - 1, x * bands.count / width) }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let lumaBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!
        let lumaRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        for y in 0..<height {
            let row = (lumaBase + y * lumaRow).assumingMemoryBound(to: UInt16.self)
            for x in 0..<width { row[x] = codes[band(x)].y }
        }
        let chromaBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!
        let chromaRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        for y in 0..<(height / 2) {
            let row = (chromaBase + y * chromaRow).assumingMemoryBound(to: UInt16.self)
            for x in 0..<(width / 2) {
                row[2 * x] = codes[band(2 * x)].cb
                row[2 * x + 1] = codes[band(2 * x)].cr
            }
        }
        return buffer
    }

    private static func frame(width: Int, height: Int, bands: [RGB], top: RGB?) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let buffer else { throw CancellationError() }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            for x in 0..<width {
                let color =
                    top.flatMap { y < height / 4 ? $0 : nil }
                    ?? bands[min(bands.count - 1, x * bands.count / width)]
                let pixel = base + y * row + x * 4
                pixel[0] = UInt8(color.blue)
                pixel[1] = UInt8(color.green)
                pixel[2] = UInt8(color.red)
                pixel[3] = 255
            }
        }
        return buffer
    }

    /// A 440 Hz tone at half of full scale, as 16-bit mono PCM.
    private static func toneBuffer(start: Int, count: Int, sampleRate: Double) throws -> CMSampleBuffer {
        var samples = [Int16](repeating: 0, count: count)
        for index in 0..<count {
            let t = Double(start + index) / sampleRate
            samples[index] = Int16(sin(2 * .pi * 440 * t) * 16_000)
        }
        var description = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16,
            mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: nil, asbd: &description, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil,
            formatDescriptionOut: &format)
        var block: CMBlockBuffer?
        let bytes = count * 2
        CMBlockBufferCreateWithMemoryBlock(
            allocator: nil, memoryBlock: nil, blockLength: bytes,
            blockAllocator: nil, customBlockSource: nil, offsetToData: 0,
            dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block)
        guard let block, let format else { throw CancellationError() }
        samples.withUnsafeBytes { raw in
            _ = CMBlockBufferReplaceDataBytes(
                with: raw.baseAddress!, blockBuffer: block, offsetIntoDestination: 0,
                dataLength: bytes)
        }
        var buffer: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: count,
            presentationTimeStamp: CMTime(value: CMTimeValue(start), timescale: CMTimeScale(sampleRate)),
            packetDescriptions: nil, sampleBufferOut: &buffer)
        guard let buffer else { throw CancellationError() }
        return buffer
    }
}

/// Reads a rendered reel back the way someone watching it would.
struct ReelReader {
    let asset: AVURLAsset

    init(_ url: URL) { asset = AVURLAsset(url: url) }

    var duration: Double {
        get async throws { try await asset.load(.duration).seconds }
    }

    func videoTrack() async throws -> AVAssetTrack {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CancellationError() }
        return track
    }

    func size() async throws -> CGSize { try await videoTrack().load(.naturalSize) }

    func frameRate() async throws -> Float { try await videoTrack().load(.nominalFrameRate) }

    func codec() async throws -> FourCharCode? {
        try await videoTrack().load(.formatDescriptions).first.map(CMFormatDescriptionGetMediaSubType)
    }

    /// The video's colour primaries, transfer function and Y'CbCr matrix, as AVFoundation names them.
    func colorProperties() async throws -> (primaries: String?, transfer: String?, matrix: String?) {
        guard let format = try await videoTrack().load(.formatDescriptions).first else { return (nil, nil, nil) }
        func value(_ key: CFString) -> String? {
            CMFormatDescriptionGetExtension(format, extensionKey: key) as? String
        }
        return (
            value(kCMFormatDescriptionExtension_ColorPrimaries),
            value(kCMFormatDescriptionExtension_TransferFunction),
            value(kCMFormatDescriptionExtension_YCbCrMatrix)
        )
    }

    func hasAudio() async throws -> Bool { !(try await asset.loadTracks(withMediaType: .audio)).isEmpty }

    /// The colour at a fraction of the frame's width and height (from the top left) at `seconds`.
    func color(at seconds: Double, x: Double = 0.5, y: Double = 0.5) async throws -> RGB {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        var pixel = [UInt8](repeating: 0, count: 4)
        pixel.withUnsafeMutableBytes { raw in
            let context = CGContext(
                data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            // Draw the image shifted so the sampled pixel lands on the 1x1 context.
            let px = Double(image.width) * x
            let py = Double(image.height) * (1 - y)
            context.draw(
                image,
                in: CGRect(
                    x: -px.rounded(.down), y: -py.rounded(.down),
                    width: Double(image.width), height: Double(image.height)))
        }
        return RGB(red: Int(pixel[0]), green: Int(pixel[1]), blue: Int(pixel[2]))
    }

    /// Where near-white pixels (lettering) are in the frame at `seconds`: how many there are, and
    /// the fractions of the frame's height (from the top) between which they lie. `rows` and `columns`
    /// limit the count to a stretch of the frame's height and width, as fractions from the top left.
    func lettering(at seconds: Double, rows: ClosedRange<Double> = 0...1, columns: ClosedRange<Double> = 0...1)
        async throws -> (count: Int, top: Double, bottom: Double)
    {
        try await pixels(at: seconds, rows: rows, columns: columns) { $0 > 215 && $1 > 215 && $2 > 215 }
    }

    /// How many pixels in a stretch of the frame at `seconds` are shaded: below 200 in every channel,
    /// and where they lie, as `lettering` gives it.
    func shade(at seconds: Double, rows: ClosedRange<Double> = 0...1, columns: ClosedRange<Double> = 0...1)
        async throws -> (count: Int, top: Double, bottom: Double)
    {
        try await pixels(at: seconds, rows: rows, columns: columns) { $0 < 200 && $1 < 200 && $2 < 200 }
    }

    /// How many pixels in a stretch of the frame at `seconds` match `matching`, given their red, green
    /// and blue, and where they lie, as `lettering` gives it.
    func pixels(
        at seconds: Double, rows: ClosedRange<Double>, columns: ClosedRange<Double>,
        matching: (UInt8, UInt8, UInt8) -> Bool
    ) async throws
        -> (count: Int, top: Double, bottom: Double)
    {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
        let (width, height) = (image.width, image.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { raw in
            let context = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var count = 0
        var top = height
        var bottom = -1
        let first = Int(rows.lowerBound * Double(height))
        let last = Int(rows.upperBound * Double(height))
        let left = Int(columns.lowerBound * Double(width))
        let right = Int(columns.upperBound * Double(width))
        for y in max(0, first)..<min(height, last) {
            for x in max(0, left)..<min(width, right) {
                let pixel = (y * width + x) * 4
                guard matching(pixels[pixel], pixels[pixel + 1], pixels[pixel + 2]) else { continue }
                count += 1
                top = min(top, y)
                bottom = max(bottom, y)
            }
        }
        return (count, Double(top) / Double(height), Double(bottom + 1) / Double(height))
    }

    /// The loudest sample, as a fraction of full scale, in each window of `window` seconds from the start.
    func loudness(window: Double) async throws -> [Double] {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let rate = 44_100.0
        let output = AVAssetReaderTrackOutput(
            track: track,
            outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: rate,
            ])
        reader.add(output)
        reader.startReading()
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / 4)
            chunk.withUnsafeMutableBytes { raw in
                _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: raw.baseAddress!)
            }
            samples += chunk
        }
        let size = Int(window * rate)
        return stride(from: 0, to: samples.count, by: size).map { start in
            Double(samples[start..<min(samples.count, start + size)].map(abs).max() ?? 0)
        }
    }
}

/// Reads a draft's storyboard back the way the agent looking at it would.
struct StoryboardReader {
    let image: CGImage

    init(_ url: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw CancellationError() }
        self.image = image
    }

    var width: Int { image.width }
    var height: Int { image.height }

    /// The frames' colours, row by row in playing order, each row left to right: the colour at each
    /// frame's centre.
    func rows() -> [[RGB]] {
        frames().map { row in row.map { color(in: $0, x: 0.5, y: 0.5) } }
    }

    /// The colour at a fraction of a frame's width and height (from its top left), for the frame at
    /// `frame` (0, 1 or 2) in row `row` (from 0, in playing order). A frame too dark or grey to be found
    /// fails the test and reads as black.
    func color(
        row: Int, frame: Int, x: Double, y: Double,
        sourceLocation: SourceLocation = #_sourceLocation
    ) -> RGB {
        let frames = frames()
        guard frames.indices.contains(row), frames[row].indices.contains(frame) else {
            let counts = frames.map(\.count)
            Issue.record(
                "The storyboard has no colourful frame \(frame) in row \(row); its rows' frames: \(counts)",
                sourceLocation: sourceLocation)
            return RGB(red: 0, green: 0, blue: 0)
        }
        return color(in: frames[row][frame], x: x, y: y)
    }

    /// The height in pixels of the first line of frames.
    var frameHeight: Int { lines().first?.band.count ?? 0 }

    /// Each frame's columns and rows of pixels (from the top), row by row in playing order. Each band of
    /// the image holding colourful pixels is a line of frames, and each colourful stretch across its
    /// middle a frame. A line of more than three frames holds a row from each column of rows; columns
    /// are read in turn, left to right, each from the top.
    private func frames() -> [[(x: Range<Int>, y: Range<Int>)]] {
        var columns: [[[(x: Range<Int>, y: Range<Int>)]]] = []
        for line in lines() {
            let line = line.frames.map { (x: $0, y: line.band) }
            for (column, start) in stride(from: 0, to: line.count, by: 3).enumerated() {
                if columns.count <= column { columns.append([]) }
                columns[column].append(Array(line[start..<min(start + 3, line.count)]))
            }
        }
        return columns.flatMap { $0 }
    }

    private var pixels: [UInt8] {
        let (width, height) = (image.width, image.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { raw in
            let context = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return pixels
    }

    private func color(_ pixels: [UInt8], _ x: Int, _ y: Int) -> RGB {
        let pixel = (y * image.width + x) * 4
        return RGB(red: Int(pixels[pixel]), green: Int(pixels[pixel + 1]), blue: Int(pixels[pixel + 2]))
    }

    private func color(in frame: (x: Range<Int>, y: Range<Int>), x: Double, y: Double) -> RGB {
        color(
            pixels, frame.x.lowerBound + Int(Double(frame.x.count) * x),
            frame.y.lowerBound + Int(Double(frame.y.count) * y))
    }

    /// The bands of rows holding colourful pixels, each with the colourful stretches across its middle.
    private func lines() -> [(band: Range<Int>, frames: [Range<Int>])] {
        let (width, height) = (image.width, image.height)
        let pixels = pixels
        func colourful(_ x: Int, _ y: Int) -> Bool {
            let c = color(pixels, x, y)
            return max(c.red, c.green, c.blue) - min(c.red, c.green, c.blue) > 80
        }
        /// Stretches of `true`, merging gaps of a few pixels.
        func stretches(_ marks: [Bool]) -> [Range<Int>] {
            var found: [Range<Int>] = []
            for (index, mark) in marks.enumerated() where mark {
                if let last = found.last, index - last.upperBound <= 3 {
                    found[found.count - 1] = last.lowerBound..<index + 1
                } else {
                    found.append(index..<index + 1)
                }
            }
            return found
        }
        let bands = stretches((0..<height).map { y in (0..<width).contains { colourful($0, y) } })
        return bands.map { band in
            let y = (band.lowerBound + band.upperBound) / 2
            return (band, stretches((0..<width).map { colourful($0, y) }))
        }
    }

    /// The text beside each row, in playing order: each piece of text read is given to the row whose
    /// band holds it and whose frames start nearest to its right.
    func labels() throws -> [String] {
        try labelLines().map { $0.joined(separator: " ") }
    }

    /// The text beside each row, in playing order, line by line from the top: pieces read side by side,
    /// their middles within half a line of each other, are one line, joined left to right. Text read
    /// inside a frame, such as the title, is no row's.
    func labelLines() throws -> [[String]] {
        let rows = frames()
        var found = Array(repeating: [(x: Double, y: Double, height: Double, text: String)](), count: rows.count)
        for (text, box) in try read() {
            let x = box.midX * Double(width)
            let y = (1 - box.midY) * Double(height)
            let inFrame = rows.joined().contains { $0.x.contains(Int(x)) && $0.y.contains(Int(y)) }
            guard !inFrame else { continue }
            let beside = rows.indices.filter {
                rows[$0].first.map {
                    Double($0.x.lowerBound) > x
                        && Double($0.y.lowerBound) <= y && y < Double($0.y.upperBound)
                } ?? false
            }
            guard let row = beside.min(by: { rows[$0][0].x.lowerBound < rows[$1][0].x.lowerBound }) else { continue }
            found[row].append((box.minX, y, box.height * Double(height), text))
        }
        return found.map { pieces in
            var lines: [[(x: Double, y: Double, height: Double, text: String)]] = []
            for piece in pieces.sorted(by: { $0.y < $1.y }) {
                if let last = lines.last?.last, abs(piece.y - last.y) < max(piece.height, last.height) / 2 {
                    lines[lines.count - 1].append(piece)
                } else {
                    lines.append([piece])
                }
            }
            return lines.map { $0.sorted { $0.x < $1.x }.map(\.text).joined(separator: " ") }
        }
    }

    func text() throws -> [String] { try read().map(\.text) }

    /// The text read, each piece with its box in fractions of the image, from the bottom left.
    private func read() throws -> [(text: String, box: CGRect)] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { result in
            result.topCandidates(1).first.map { ($0.string, result.boundingBox) }
        }
    }
}
