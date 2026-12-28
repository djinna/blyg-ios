import CoreLocation
import ImageIO
import Synchronization
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Blyg

/// Each change on its own, as the controls make them.
extension PickedPhoto {
    mutating func setStamp(_ on: Bool) { restamp { $0.setOn(on) } }
    mutating func setCorner(_ corner: StampCorner) { restamp { $0.setCorner(corner) } }
    mutating func placeAnswered(_ answer: DateStamp.Place) { restamp { $0.placeAnswered(answer) } }
    /// Whether the name now needs looking up.
    mutating func setPlace(_ on: Bool) -> Bool {
        var asks = false
        restamp { asks = $0.setPlace(on) }
        return asks
    }
}

/// The date stamp: "Date stamp Blyglet photos with their date, time and place, in the corner you pick; uploads
/// still carry no location data." Fixtures are drawn here; the only location is a public pier.
@MainActor
struct StampTests {
    static let taken: [String: Any] = [
        kCGImagePropertyExifDateTimeOriginal as String: "2026:12:06 16:31:00",
        kCGImagePropertyExifOffsetTimeOriginal as String: "-08:00",
    ]
    static let pier: [String: Any] = [
        kCGImagePropertyGPSLatitude as String: 34.0083, kCGImagePropertyGPSLatitudeRef as String: "N",
        kCGImagePropertyGPSLongitude as String: 118.4987, kCGImagePropertyGPSLongitudeRef as String: "W",
    ]

    static func black(_ width: Int, _ height: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image {
            UIColor.black.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    static func photo(exif: [String: Any]? = taken, gps: [String: Any]? = pier) throws -> Data {
        var properties: [String: Any] = [:]
        properties[kCGImagePropertyExifDictionary as String] = exif
        properties[kCGImagePropertyGPSDictionary as String] = gps
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(black(1200, 900).cgImage), properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// The box around the stamp's white pixels, in pixels from the top left.
    nonisolated static func whiteBox(_ image: UIImage) throws -> CGRect {
        let picture = try #require(image.cgImage)
        let width = picture.width, height = picture.height
        var pixels = [UInt8](repeating: 0, count: width * height)
        // Drawn inside the closure: the context writes through this pointer, which Swift lends only that long.
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                                 bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                                 bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var box = CGRect.null
        for y in 0..<height {
            for x in 0..<width where pixels[y * width + x] > 180 {
                box = box.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return box
    }

    // MARK: Reading the photo

    @Test func readsTheDateInThePhotosOwnOffsetAndThePlaceWithItsHemispheres() throws {
        let read = PhotoMetadata.read(from: try Self.photo())
        #expect(read.date == ISO8601DateFormatter().date(from: "2026-12-07T00:31:00Z"))
        #expect(read.timeZone == TimeZone(secondsFromGMT: -8 * 3600))
        #expect(read.coordinate?.latitude == 34.0083)
        #expect(read.coordinate?.longitude == -118.4987)
        let south = PhotoMetadata.read(from: try Self.photo(gps: [
            kCGImagePropertyGPSLatitude as String: 33.8568, kCGImagePropertyGPSLatitudeRef as String: "S",
            kCGImagePropertyGPSLongitude as String: 151.2153, kCGImagePropertyGPSLongitudeRef as String: "E",
        ]))
        #expect(south.coordinate?.latitude == -33.8568)
        #expect(south.coordinate?.longitude == 151.2153)
    }

    @Test func aDateWithNoOffsetIsThePhonesClock() throws {
        let read = PhotoMetadata.read(from: try Self.photo(exif: [kCGImagePropertyExifDateTimeOriginal as String: "2026:12:06 16:31:00"]))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        #expect(read.date == calendar.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 16, minute: 31)))
        #expect(read.timeZone == nil)
    }

    @Test func zeroZeroAndBareImagesCarryNothing() throws {
        let zero = PhotoMetadata.read(from: try Self.photo(gps: [
            kCGImagePropertyGPSLatitude as String: 0.0, kCGImagePropertyGPSLongitude as String: 0.0,
        ]))
        #expect(zero.coordinate == nil)
        let bare = PhotoMetadata.read(from: try #require(Self.black(10, 10).jpegData(compressionQuality: 1)))
        #expect(bare.date == nil)
        #expect(bare.coordinate == nil)
    }

    @Test func aCameraPhotoIsStampedWithTheDateOfItsFile() throws {
        let file = try #require(CameraPhoto.data(from: Self.black(400, 300),
                                                 metadata: [kCGImagePropertyExifDictionary as String: Self.taken]))
        let plain = try PickedPhoto(takenFile: file)
        let photo = try PickedPhoto(takenFile: file, stamp: PhotoStamp(isOn: true))
        #expect(photo.stamp.metadata.date == ISO8601DateFormatter().date(from: "2026-12-07T00:31:00Z"))
        #expect(photo.stamp.canShowPlace, "the phone's own location stands in for the missing GPS")
        #expect(photo.stamp.isOn)
        #expect(photo.upload.data != plain.upload.data, "the stamp is drawn into the bytes that post")
        let instant = try #require(ISO8601DateFormatter().date(from: "2026-12-07T00:31:00Z"))
        let words = PhotoStamp.dateAndTime(instant, timeZone: TimeZone(secondsFromGMT: -8 * 3600))
        #expect(photo.upload.alt.contains(words.date), "and its words, in the phone's language, end the description")
        #expect(photo.taken?.original == file, "the original goes to Photos untouched")
    }

    @Test func aRecordedDigitizedDateBeatsTheMomentOfCapture() throws {
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-16T00:00:00Z"))
        let metadata: [String: Any] = [kCGImagePropertyExifDictionary as String: [
            kCGImagePropertyExifDateTimeDigitized as String: "2026:12:06 16:31:00",
        ]]
        let file = try #require(CameraPhoto.data(from: Self.black(40, 30), metadata: metadata, now: now))
        #expect(PhotoMetadata.read(from: file).date != nil)
        let source = try #require(CGImageSourceCreateWithData(file as CFData, nil))
        let kept = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        #expect((kept["{Exif}"] as? [String: Any])?["DateTimeOriginal"] == nil, "no invented date over a recorded one")
    }

    /// "Treat invalid offsets as absent": no crash, and the date is still the photo's.
    @Test(arguments: ["+99999999999999999:00", "+05:99", "-15:00", "+05:xx", "+-5:00", "+05::30", "+05:30:00", ":+05:30", "+05"])
    func aMalformedOffsetIsNoOffset(offset: String) {
        let read = PhotoMetadata.read(properties: [kCGImagePropertyExifDictionary as String: [
            kCGImagePropertyExifDateTimeOriginal as String: "2026:12:06 16:31:00",
            kCGImagePropertyExifOffsetTimeOriginal as String: offset,
        ]])
        #expect(read.timeZone == nil)
        #expect(read.date != nil)
    }

    // MARK: The words and where they go

    @Test func dateAndTimeFollowThePhonesLanguageAndClock() throws {
        let date = try #require(ISO8601DateFormatter().date(from: "2026-12-07T00:31:00Z"))
        let zone = TimeZone(secondsFromGMT: -8 * 3600)
        let us = PhotoStamp.dateAndTime(date, timeZone: zone, locale: Locale(identifier: "en_US"))
        #expect(us.date == "Dec 6, 2026")
        #expect(us.time == "4:31\u{202F}PM")
        let german = PhotoStamp.dateAndTime(date, timeZone: zone, locale: Locale(identifier: "de_DE"))
        #expect(german.date == "6. Dez. 2026")
        #expect(german.time == "16:31")
    }

    @Test(arguments: StampCorner.allCases, [(2048, 1536), (1536, 2048)])
    func theStampStaysInItsCornerInsideTheFivePercentMargins(corner: StampCorner, size: (Int, Int)) throws {
        let (width, height) = (CGFloat(size.0), CGFloat(size.1))
        let box = try Self.whiteBox(PhotoStamp.draw(["Dec 6, 2026 · 4:31 PM", "Santa Monica, CA"], in: corner,
                                                    on: Self.black(size.0, size.1)))
        #expect(box.minX >= width * 0.05 && box.maxX <= width * 0.95)
        #expect(box.minY >= height * 0.05 && box.maxY <= height * 0.95)
        // Against the margin on its own two sides, within a line's padding.
        #expect(corner.isLeft ? box.minX < width * 0.06 : box.maxX > width * 0.94)
        #expect(corner.isTop ? box.minY < height * 0.07 : box.maxY > height * 0.93)
    }

    @Test func aPlaceTooLongForThePhotoShrinksToFit() throws {
        let box = try Self.whiteBox(PhotoStamp.draw(["Llanfairpwllgwyngyllgogerychwyrndrobwllllantysiliogogogoch, GB"],
                                                    in: .bottomRight, on: Self.black(600, 800)))
        #expect(box.minX >= 30 && box.maxX <= 570)
    }

    // MARK: What is uploaded

    @Test func aStampedUploadCarriesNoLocationOrCameraDataAndAnUnstampedOneIsAsBefore() throws {
        let data = try Self.photo()
        var photo = try PickedPhoto(data: data)
        let plain = photo.upload.data
        // What a photo uploaded as before the stamp existed: redrawn at its own size, JPEG at 0.85.
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let source = try #require(UIImage(data: data))
        let before = UIGraphicsImageRenderer(size: source.size, format: format).image { _ in
            source.draw(in: CGRect(origin: .zero, size: source.size))
        }
        #expect(plain == before.jpegData(compressionQuality: 0.85))
        photo.setStamp(true)
        #expect(photo.upload.data != plain)
        #expect(try !Self.whiteBox(#require(UIImage(data: photo.upload.data))).isNull, "the stamp is in the uploaded picture")
        let emitted = try #require(CGImageSourceCreateWithData(photo.upload.data as CFData, nil))
        let tags = try #require(CGImageSourceCopyPropertiesAtIndex(emitted, 0, nil) as? [String: Any])
        #expect(tags[kCGImagePropertyGPSDictionary as String] == nil)
        let exif = tags[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let sizeAndColor = [kCGImagePropertyExifPixelXDimension, kCGImagePropertyExifPixelYDimension, kCGImagePropertyExifColorSpace]
        #expect(Set(exif.keys).subtracting(sizeAndColor.map { $0 as String }).isEmpty, "\(exif)")
        let tiff = tags[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        #expect(tiff[kCGImagePropertyTIFFMake as String] == nil && tiff[kCGImagePropertyTIFFModel as String] == nil)
        #expect(tiff[kCGImagePropertyTIFFDateTime as String] == nil)
        photo.setStamp(false)
        #expect(photo.upload.data == plain)
    }

    @Test func aPhotoWithNoDateCannotBeStamped() throws {
        var photo = try PickedPhoto(data: Self.photo(exif: nil), stamp: PhotoStamp(isOn: true))
        #expect(!photo.stamp.isOn)
        photo.setStamp(true)
        #expect(!photo.stamp.isOn)
        #expect(photo.stamp.drawing == nil)
        #expect(photo.upload.alt == "")
    }

    @Test func theDescriptionEndsWithTheStampsWordsAndThePlaceOnlyWithPlaceOn() throws {
        var photo = try PickedPhoto(data: Self.photo(), alt: "Sunset from the pier")
        #expect(photo.upload.alt == "Sunset from the pier")
        photo.setStamp(true)
        let parts = PhotoStamp.dateAndTime(try #require(photo.stamp.metadata.date), timeZone: photo.stamp.metadata.timeZone)
        #expect(photo.upload.alt == "Sunset from the pier. Stamped \(parts.date), \(parts.time).")
        let asked = photo.setPlace(true)
        #expect(asked)
        photo.placeAnswered(.found("Santa Monica, CA"))
        #expect(photo.upload.alt == "Sunset from the pier. Stamped \(parts.date), \(parts.time), Santa Monica, CA.")
        let again = photo.setPlace(false)
        #expect(!again)
        #expect(photo.upload.alt == "Sunset from the pier. Stamped \(parts.date), \(parts.time).")
    }

    // MARK: Place

    @Test func thePlaceIsLookedUpOnlyWhenTurnedOnAndOnlyOnce() async throws {
        var photos = [try PickedPhoto(data: Self.photo())]
        var lookups = 0
        var editor = StampEditor { _, change in photos[0].restamp(change) }
        editor.findPlace = { _ in
            lookups += 1
            return (.found("Santa Monica, CA"), nil)
        }
        let kept = PhotoStamp.remembered
        defer { PhotoStamp.remembered = kept }
        let id = photos[0].id
        editor.setStamp(true, id)
        editor.setCorner(.topLeft, id)
        #expect(lookups == 0)
        editor.setPlace(true, id)
        while photos[0].stamp.isFindingPlace { await Task.yield() }
        #expect(photos[0].stamp.drawing?.lines.last == "Santa Monica, CA")
        editor.setPlace(false, id)
        // Asked of the photo, not counted: a second lookup would only start after this test stopped looking.
        let askedAgain = photos[0].setPlace(true)
        #expect(!askedAgain)
        #expect(photos[0].stamp.placeName == "Santa Monica, CA")
        #expect(lookups == 1)
    }

    @Test func aFailedLookupTurnsPlaceOff() throws {
        var photo = try PickedPhoto(data: Self.photo())
        photo.setStamp(true)
        let asked = photo.setPlace(true)
        #expect(asked)
        photo.placeAnswered(.failed(PlaceLookup.noName))
        #expect(!photo.stamp.showsPlace)
        #expect(photo.stamp.drawing?.lines.count == 1)
    }

    /// "Nothing new leaves the phone with Place off": a lookup still waiting is dropped and its answer ignored.
    @Test(arguments: [true, false])
    func aLookupWithdrawnBeforeItsAnswerChangesNothing(byPlace: Bool) async throws {
        var photos = [try PickedPhoto(data: Self.photo())]
        var editor = StampEditor { _, change in photos[0].restamp(change) }
        var asked = 0
        editor.findPlace = { _ in
            asked += 1
            return (.found("Santa Monica, CA"), nil)
        }
        let kept = PhotoStamp.remembered
        defer { PhotoStamp.remembered = kept }
        let id = photos[0].id
        editor.setStamp(true, id)
        editor.setPlace(true, id)
        let lookup = try #require(photos[0].stamp.lookup)
        if byPlace { editor.setPlace(false, id) } else { editor.setStamp(false, id) }
        await lookup.value
        #expect(asked == 0, "no location fix and no lookup once withdrawn")
        #expect(photos[0].stamp.place == .notLookedUp)
        #expect(!photos[0].stamp.showsPlace)
    }

    /// "The preview matches what posts": a stamp that can't be drawn never leaves the earlier one's bytes.
    @Test func aChangeThatCannotBeDrawnTurnsTheStampOff() throws {
        var photo = try PickedPhoto(data: Self.photo())
        let plain = photo.upload.data
        photo.setStamp(true)
        let asked = photo.setPlace(true)
        #expect(asked)
        photo.placeAnswered(.found("Santa Monica, CA"))
        let calls = Mutex(0)
        photo.encode = { image in
            if calls.withLock({ $0 += 1; return $0 }) == 1 { throw PhotoPrep.Failure.tooLarge }
            return try PhotoPrep.jpeg(image)
        }
        _ = photo.setPlace(false)
        #expect(!photo.stamp.isOn)
        #expect(photo.upload.data == plain)
        #expect(photo.upload.alt == "")
    }

    /// "The preview matches what posts": with no bytes at all, nothing can be posted.
    @Test func aPhotoThatCannotBeEncodedBlocksThePost() throws {
        // Added with the stamp on, so there are no unstamped bytes to keep.
        var photo = try PickedPhoto(data: Self.photo(), stamp: PhotoStamp(isOn: true))
        #expect(!photo.blocksPosting)
        photo.encode = { _ in throw PhotoPrep.Failure.tooLarge }
        photo.setCorner(.topLeft)
        #expect(!photo.isPrepared)
        #expect(photo.blocksPosting)
    }

    @Test func aPickedPhotoWithNoLocationOffersNoPlace() throws {
        var photo = try PickedPhoto(data: Self.photo(gps: nil))
        #expect(!photo.stamp.canShowPlace)
        let asked = photo.setPlace(true)
        #expect(!asked)
        #expect(!photo.stamp.showsPlace)
    }

    @Test func theCornerAndSwitchAreRememberedAndPlaceStartsOff() {
        let kept = PhotoStamp.remembered
        defer { PhotoStamp.remembered = kept }
        PhotoStamp.forget()
        #expect(PhotoStamp.remembered == PhotoStamp(isOn: false, corner: .bottomRight, showsPlace: false))
        PhotoStamp.remembered = PhotoStamp(isOn: true, corner: .topLeft, showsPlace: true)
        #expect(PhotoStamp.remembered == PhotoStamp(isOn: true, corner: .topLeft, showsPlace: false))
    }

    @Test func theOlderGeocodersNamesAreCityAndStateOrCountry() {
        #expect(PlaceLookup.name(locality: "Santa Monica", area: "CA", countryCode: "US") == "Santa Monica, CA")
        #expect(PlaceLookup.name(locality: "Bristol", area: "England", countryCode: "GB") == "Bristol, GB")
        #expect(PlaceLookup.name(locality: nil, area: "CA", countryCode: "US") == nil)
    }
}
