import ImageIO
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Blyg

/// Shrinking a photo to upload size without unpacking the whole of it. Pictures are drawn here, each with a mark in one
/// corner, so a wrong turn or a mirror image shows. Only the long side decides, so they're narrow, and made one at a time:
/// encoding several large HEICs at once holds up tests that wait on a clock.
@Suite(.serialized) struct PhotoPrepTests {
    static let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!

    static func file(_ width: Int, _ height: Int, _ type: UTType, orientation: Int = 1) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: displayP3, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let (w, h) = (CGFloat(width), CGFloat(height))
        for step in 0..<20 {
            context.setFillColor(red: CGFloat(step) / 20, green: 0.6, blue: 1 - CGFloat(step) / 20, alpha: 1)
            context.fill(CGRect(x: w * CGFloat(step) / 20, y: 0, width: w / 20 + 1, height: h))
        }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: h * 0.7, width: w * 0.2, height: h * 0.3))
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), [
            kCGImagePropertyOrientation: orientation,
            kCGImageDestinationEmbedThumbnail: true,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:06 16:31:00"],
            // The public pier in StampTests.
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 34.0083, kCGImagePropertyGPSLatitudeRef: "N",
                kCGImagePropertyGPSLongitude: 118.4987, kCGImagePropertyGPSLongitudeRef: "W",
            ],
        ] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// How photos were resized before: the whole picture unpacked by UIKit, then drawn.
    static func unpackedWhole(_ data: Data) throws -> UIImage {
        PhotoPrep.fitted(try #require(UIImage(data: data)), within: PhotoPrep.maxDimension)
    }

    static func pixels(_ image: UIImage) throws -> [UInt8] {
        let picture = try #require(image.cgImage)
        var pixels = [UInt8](repeating: 0, count: picture.width * picture.height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(data: buffer.baseAddress, width: picture.width, height: picture.height,
                                                 bitsPerComponent: 8, bytesPerRow: picture.width * 4,
                                                 space: displayP3,
                                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        }
        return pixels
    }

    /// What is unpacked, for each size of file: never less than the upload needs, so nothing is scaled up.
    @Test(arguments: [(4200, 600, 2100), (4096, 300, 2048), (8400, 300, 2100)])
    func aLargeHEICIsUnpackedAtAFractionOfItsSize(width: Int, height: Int, unpacked: Int) throws {
        let data = try Self.file(width, height, .heic)
        let whole = try #require(UIImage(data: data))
        let half = try #require(PhotoPrep.halved(whole, from: data)?.cgImage)
        #expect(half.width == unpacked)
        #expect(abs(half.height - height * unpacked / width) <= 1)
    }

    @Test func aPhotoTooSmallToHalveAndAJPEGAreLeftToUIKit() throws {
        for data in [try Self.file(4094, 600, .heic), try Self.file(4200, 600, .jpeg)] {
            let whole = try #require(UIImage(data: data))
            #expect(PhotoPrep.halved(whole, from: data) == nil)
            #expect(try PhotoPrep.jpeg(PhotoPrep.resized(from: data)) == PhotoPrep.jpeg(Self.unpackedWhole(data)))
        }
    }

    @Test(arguments: 1...8)
    func aHalvedPhotoLooksAsItDidUnpackedWhole(orientation: Int) throws {
        // 601 doesn't halve evenly; the upload still takes its size from the whole photo.
        let data = try Self.file(4200, 601, .heic, orientation: orientation)
        let now = try PhotoPrep.resized(from: data), before = try Self.unpackedWhole(data)
        #expect(now.size == before.size)
        #expect(now.size == (orientation < 5 ? CGSize(width: 2048, height: 293) : CGSize(width: 293, height: 2048)))
        #expect(now.cgImage?.colorSpace == before.cgImage?.colorSpace)
        #expect(now.cgImage?.bitsPerComponent == before.cgImage?.bitsPerComponent)
        let (new, old) = (try Self.pixels(now), try Self.pixels(before))
        // Every seventh value: enough to see any shift, turn or change of color, and quick in a debug build.
        let differences = stride(from: 0, to: new.count, by: 7).map { abs(Int(new[$0]) - Int(old[$0])) }
        #expect(Double(differences.reduce(0, +)) / Double(differences.count) < 0.5)
        // Only where two flat colors meet.
        #expect(Double(differences.count { $0 > 8 }) / Double(differences.count) < 0.01)
    }

    @Test func aHalvedPhotoUploadsWithNoLocationStampedOrNot() throws {
        let data = try Self.file(4200, 600, .heic, orientation: 6)
        for isOn in [false, true] {
            let photo = try PickedPhoto(data: data, stamp: PhotoStamp(isOn: isOn))
            #expect(photo.stamp.metadata.coordinate != nil, "the file has one")
            #expect(photo.stamp.isOn == isOn)
            let source = try #require(CGImageSourceCreateWithData(photo.upload.data as CFData, nil))
            let tags = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
            #expect(tags[kCGImagePropertyGPSDictionary as String] == nil)
            #expect((tags[kCGImagePropertyExifDictionary as String] as? [String: Any])?["DateTimeOriginal"] == nil)
            #expect(tags[kCGImagePropertyPixelWidth as String] as? Int == 293)
            #expect(tags[kCGImagePropertyPixelHeight as String] as? Int == 2048)
        }
    }

    @Test func aFileThatIsNoPictureIsRefusedAndATinyOneKeepsItsSize() throws {
        #expect(throws: PhotoPrep.Failure.self) { try PhotoPrep.resized(from: Data("not a picture".utf8)) }
        #expect(throws: PhotoPrep.Failure.self) { try PhotoPrep.resized(from: Data()) }
        #expect(try PhotoPrep.resized(from: Self.file(16, 16, .heic)).size == CGSize(width: 16, height: 16))
    }
}
