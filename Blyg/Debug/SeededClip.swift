#if DEBUG
import AVFoundation

/// A generated video for tests and screenshots, shaped like an iPhone's: a QuickTime file with sound, a made-up date and
/// a public pier's location, in its header and in a track of timed notes.
nonisolated enum SeededClip {
    enum Failure: Error { case writing }

    /// Without `dated`, only its track of timed notes says where it was filmed, and nothing says when. `noisy` fills every frame with noise, which hardly compresses, so a small limit is hard to meet.
    @concurrent static func make(seconds: Double, width: Int = 640, height: Int = 360, sound: Bool = true, noisy: Bool = false,
                     upright: Bool = false, dated: Bool = true, fps: Int = 30) async throws -> TemporaryFile {
        let file = TemporaryFile(extension: "mov")
        let writer = try AVAssetWriter(outputURL: file.url, fileType: .mov)
        writer.metadata = [item(.quickTimeMetadataMake, "Apple")]
        if dated { writer.metadata += [item(.quickTimeMetadataLocationISO6709, place), item(.quickTimeMetadataCreationDate, "2026-12-06T16:31:00-0800")] }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
                                                                           AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000]])
        if upright { video.transform = CGAffineTransform(rotationAngle: .pi / 2) }
        let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        writer.add(video)

        var format: CMFormatDescription?
        CMMetadataFormatDescriptionCreateWithMetadataSpecifications(allocator: nil, metadataType: kCMMetadataFormatType_Boxed, metadataSpecifications: [[
            kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: AVMetadataIdentifier.quickTimeMetadataLocationISO6709.rawValue,
            kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709 as String,
        ]] as CFArray, formatDescriptionOut: &format)
        let notes = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: format)
        let timed = AVAssetWriterInputMetadataAdaptor(assetWriterInput: notes)
        writer.add(notes)
        let camera = cameraNotes(beside: video)
        for track in camera where writer.canAdd(track.input) { writer.add(track.input) }

        let tone = sound ? AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
                                                                                  AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 96_000]) : nil
        if let tone { writer.add(tone) }
        guard writer.startWriting() else { throw writer.error ?? Failure.writing }
        writer.startSession(atSourceTime: .zero)

        let note = item(.quickTimeMetadataLocationISO6709, place)
        note.dataType = kCMMetadataDataType_QuickTimeMetadataLocation_ISO6709 as String
        timed.append(AVTimedMetadataGroup(items: [note], timeRange: CMTimeRange(start: .zero, duration: CMTime(seconds: seconds, preferredTimescale: 600))))
        notes.markAsFinished()
        for track in camera {
            track.adaptor.append(AVTimedMetadataGroup(items: [track.item], timeRange: CMTimeRange(start: .zero, duration: CMTime(seconds: seconds, preferredTimescale: 600))))
            track.input.markAsFinished()
        }

        let frames = Int(seconds * Double(fps))
        var next = 0, second = 0
        while next < frames {
            // Sound and picture go in side by side: the writer holds one back until the other catches up.
            if let tone, second < Int(seconds.rounded(.up)), tone.isReadyForMoreMediaData {
                guard let buffer = hum(second: second), tone.append(buffer) else { throw writer.error ?? Failure.writing }
                second += 1
                if second == Int(seconds.rounded(.up)) { tone.markAsFinished() }
            }
            guard video.isReadyForMoreMediaData, let pool = pixels.pixelBufferPool else { try await Task.sleep(for: .milliseconds(2)); continue }
            var made: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made)
            guard let frame = made else { throw Failure.writing }
            draw(next, of: frames, noisy: noisy, in: frame)
            guard pixels.append(frame, withPresentationTime: CMTime(value: Int64(next), timescale: Int32(fps))) else { throw writer.error ?? Failure.writing }
            next += 1
        }
        video.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.writing }
        return file
    }

    private struct CameraNotes {
        let input: AVAssetWriterInput
        let adaptor: AVAssetWriterInputMetadataAdaptor
        let item: AVMetadataItem
    }

    /// The tracks of timed notes an iPhone's camera writes beside the picture, none of which says where: which way up the
    /// phone was, and bytes only Apple reads. Each is tied to the picture's track, as the camera's are.
    private static func cameraNotes(beside video: AVAssetWriterInput) -> [CameraNotes] {
        let kinds: [(String, CFString, any NSCopying & NSObjectProtocol)] = [
            ("mdta/com.apple.quicktime.video-orientation", kCMMetadataBaseDataType_SInt16, NSNumber(value: 1)),
            ("mdta/com.apple.quicktime.smartstyle-info", kCMMetadataBaseDataType_RawData, NSData(data: Data([1, 2, 3, 4]))),
        ]
        return kinds.compactMap { name, type, value in
            var format: CMFormatDescription?
            CMMetadataFormatDescriptionCreateWithMetadataSpecifications(allocator: nil, metadataType: kCMMetadataFormatType_Boxed, metadataSpecifications: [[
                kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier as String: name,
                kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType as String: type as String,
            ]] as CFArray, formatDescriptionOut: &format)
            guard let format else { return nil }
            let input = AVAssetWriterInput(mediaType: .metadata, outputSettings: nil, sourceFormatHint: format)
            input.addTrackAssociation(withTrackOf: video, type: AVAssetTrack.AssociationType.metadataReferent.rawValue)
            let item = AVMutableMetadataItem()
            item.identifier = AVMetadataIdentifier(rawValue: name)
            item.dataType = type as String
            item.value = value
            return CameraNotes(input: input, adaptor: AVAssetWriterInputMetadataAdaptor(assetWriterInput: input), item: item)
        }
    }

    private static let place = "+34.0083-118.4987/"

    private static func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMutableMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value as NSString
        return item
    }

    /// A sun crossing a teal sky, or noise.
    private static func draw(_ index: Int, of count: Int, noisy: Bool, in buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer), stride = CVPixelBufferGetBytesPerRow(buffer)
        if noisy {
            arc4random_buf(base, stride * height)
            return
        }
        let context = CGContext(data: base, width: width, height: height, bitsPerComponent: 8, bytesPerRow: stride, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        context?.setFillColor(CGColor(red: 0.16, green: 0.45, blue: 0.5, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context?.setFillColor(CGColor(red: 0.97, green: 0.78, blue: 0.35, alpha: 1))
        let side = Double(height) / 3
        context?.fillEllipse(in: CGRect(x: Double(width) * Double(index) / Double(count), y: Double(height) / 2, width: side, height: side))
    }

    /// One second of a quiet tone.
    private static func hum(second: Int) -> CMSampleBuffer? {
        let rate = 44_100
        let samples = (0..<rate).map { Int16(3000 * sin(Double($0) * 2 * .pi * 220 / Double(rate))) }
        var layout = AudioStreamBasicDescription(mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                                 mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?, block: CMBlockBuffer?, sample: CMSampleBuffer?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &layout, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        let size = rate * 2
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil,
                                           offsetToData: 0, dataLength: size, flags: 0, blockBufferOut: &block)
        guard let block, let format else { return nil }
        _ = samples.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) }
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: rate,
                                                             presentationTimeStamp: CMTime(value: Int64(second * rate), timescale: Int32(rate)),
                                                             packetDescriptions: nil, sampleBufferOut: &sample)
        return sample
    }
}
#endif
