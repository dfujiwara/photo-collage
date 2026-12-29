import CollageCore
import CoreGraphics
import Foundation
import ImageIO
import Testing

/// Writes a 200x100 JPEG whose stored left half is red and right half is blue, tagged with the
/// given EXIF orientation and identifying metadata.
private func fixturePhoto(in folder: URL, orientation: Int = 1) throws -> CollagePhoto {
    let context = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
    context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
    context.fill(CGRect(x: 100, y: 0, width: 100, height: 100))
    let url = folder.appendingPathComponent("photo-\(UUID().uuidString).jpg")
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
    let properties: [CFString: Any] = [
        kCGImagePropertyOrientation: orientation,
        kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "FixtureCam"],
        kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.6, kCGImagePropertyGPSLatitudeRef: "N"],
    ]
    CGImageDestinationAddImage(destination, context.makeImage()!, properties as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
    return CollagePhoto(file: url.path)
}

private func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("collage-pdf-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

private func onlyPage(of pdf: Data) throws -> CGPDFPage {
    let document = try #require(CGPDFDocument(CGDataProvider(data: pdf as CFData)!))
    #expect(document.numberOfPages == 1)
    return try #require(document.page(at: 1))
}

/// Draws a PDF page into an sRGB raster at 300 dpi; returns RGBA bytes top-down as viewed.
private func rasterize(_ page: CGPDFPage) -> (width: Int, height: Int, bytes: [UInt8]) {
    let box = page.getBoxRect(.mediaBox)
    let width = Int(box.width * 300 / 72), height = Int(box.height * 300 / 72)
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    bytes.withUnsafeMutableBytes { raw in
        let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.scaleBy(x: 300 / 72, y: 300 / 72)
        context.drawPDFPage(page)
    }
    return (width, height, bytes)
}

private func raster(ofJPEG jpeg: Data) throws -> (width: Int, height: Int, bytes: [UInt8]) {
    let source = try #require(CGImageSourceCreateWithData(jpeg as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    bytes.withUnsafeMutableBytes { raw in
        let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return (image.width, image.height, bytes)
}

/// Pixel sizes of the images drawn on a page, read from its XObject resources.
private func imageSizes(on page: CGPDFPage) -> [CGSize] {
    var sizes: [CGSize] = []
    guard let pageDictionary = page.dictionary else { return sizes }
    var resources: CGPDFDictionaryRef?
    var objects: CGPDFDictionaryRef?
    guard CGPDFDictionaryGetDictionary(pageDictionary, "Resources", &resources), let resources,
          CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else { return sizes }
    withUnsafeMutablePointer(to: &sizes) { pointer in
        CGPDFDictionaryApplyFunction(objects, { _, object, info in
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let dictionary = CGPDFStreamGetDictionary(stream) else { return }
            var width: CGPDFInteger = 0, height: CGPDFInteger = 0
            guard CGPDFDictionaryGetInteger(dictionary, "Width", &width),
                  CGPDFDictionaryGetInteger(dictionary, "Height", &height) else { return }
            info!.assumingMemoryBound(to: [CGSize].self).pointee.append(CGSize(width: width, height: height))
        }, pointer)
    }
    return sizes
}

@Suite struct CollagePDFTests {
    @Test(arguments: [
        (CollageCanvas.landscape, PrintSize.size12x8, CGSize(width: 864, height: 576)),
        (CollageCanvas.portrait, PrintSize.size6x4, CGSize(width: 288, height: 432)),
        (CollageCanvas.square, PrintSize.size18x12, CGSize(width: 864, height: 864)),
    ])
    func pageSizeInPointsMatchesThePrintSize(canvas: CollageCanvas, printSize: PrintSize, points: CGSize) throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = CollageSettings(layout: .grid, canvas: canvas, printSize: printSize, background: .white)

        let render = try Collage.render([try fixturePhoto(in: folder)], settings: settings, format: .pdf)

        #expect(render.format == .pdf)
        #expect(try onlyPage(of: render.data).getBoxRect(.mediaBox).size == points)
    }

    @Test func layoutAndOrientationMatchTheJPEG() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let photos = try [6, 1, 3, 8, 1].map { try fixturePhoto(in: folder, orientation: $0) }
        let settings = CollageSettings(layout: .hero, canvas: .landscape, printSize: .size6x4, background: .charcoal)

        let jpeg = try raster(ofJPEG: Collage.render(photos, settings: settings).data)
        let pdf = rasterize(try onlyPage(of: Collage.render(photos, settings: settings, format: .pdf).data))

        #expect(pdf.width == jpeg.width && pdf.height == jpeg.height)
        // Compare on a coarse lattice; every sample must agree within JPEG round-off.
        var mismatches = 0
        for y in stride(from: 5, to: jpeg.height, by: 25) {
            for x in stride(from: 5, to: jpeg.width, by: 25) {
                let i = (y * jpeg.width + x) * 4
                if (0..<3).contains(where: { abs(Int(jpeg.bytes[i + $0]) - Int(pdf.bytes[i + $0])) > 24 }) {
                    mismatches += 1
                }
            }
        }
        #expect(mismatches == 0)
        // The first (hero) photo has orientation 6: upright, its red half is on top.
        let tile = Collage.tiles(count: 5, settings: settings)[0]
        let top = ((jpeg.height - Int(tile.midY + tile.height / 4)) * jpeg.width + Int(tile.midX)) * 4
        #expect(pdf.bytes[top] > 200 && pdf.bytes[top + 2] < 60)
    }

    @Test func pageHoldsTheCollageAtPrintResolution() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = CollageSettings(layout: .grid, canvas: .portrait, printSize: .size6x4, background: .white)

        let pdf = try Collage.render([try fixturePhoto(in: folder)], settings: settings, format: .pdf).data

        #expect(imageSizes(on: try onlyPage(of: pdf)) == [CGSize(width: 1200, height: 1800)])
    }

    @Test func pdfCarriesNoSourceMetadata() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = CollageSettings(layout: .grid, canvas: .landscape, printSize: .size6x4, background: .white)

        let pdf = try Collage.render([try fixturePhoto(in: folder, orientation: 6)], settings: settings, format: .pdf).data

        let text = String(decoding: pdf, as: UTF8.self)
        #expect(!text.contains("FixtureCam"))
        #expect(!text.contains("GPS"))
        #expect(!text.contains(folder.lastPathComponent))
    }

    @Test func manifestRecordsThatAPDFWasProduced() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let settings = CollageSettings(layout: .grid, canvas: .landscape, printSize: .size6x4, background: .white)
        let render = try Collage.render([try fixturePhoto(in: folder)], settings: settings, format: .pdf)
        let file = folder.appendingPathComponent("collage.manifest.json")

        try render.manifest(settings: settings).write(to: file)

        #expect(try CollageManifest.read(from: file).format == .pdf)
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(json["format"] as? String == "pdf")
    }

    @Test func manifestsWithoutAFormatDescribeAJPEG() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("old.manifest.json")
        try Data("""
            {"version": 1, "photos": [{"file": "/tmp/a.jpg"}],
             "settings": {"layout": "grid", "canvas": "square", "printSize": "6x4", "background": "white"}}
            """.utf8).write(to: file)

        #expect(try CollageManifest.read(from: file).format == .jpeg)
    }
}
