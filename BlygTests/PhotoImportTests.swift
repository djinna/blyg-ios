import Foundation
import Testing
import UIKit
@testable import Blyg

/// Preparing picked and shared photos away from the main thread: the same uploads as before, in the order picked,
/// one at a time, and stopped when the composer closes.
@MainActor
struct PhotoImportTests {
    /// How many turns the main actor gets while something else is awaited.
    @MainActor private final class Turns {
        private(set) var count = 0
        private var task: Task<Void, Never>?

        init() async {
            task = Task { [weak self] in
                while !Task.isCancelled {
                    self?.count += 1
                    await Task.yield()
                }
            }
            while count == 0 { await Task.yield() }
        }

        func stop() { task?.cancel() }
    }

    private func picture(_ width: Int) throws -> Data {
        try #require(StampTests.black(width, 40).jpegData(compressionQuality: 0.9))
    }

    private func width(_ photo: PickedPhoto) -> CGFloat? { UIImage(data: photo.upload.data)?.size.width }

    /// Made on the main actor, the call wouldn't pause, and nothing else could have a turn during it.
    @Test func theScreenKeepsItsTurnsWhileAPhotoIsPrepared() async throws {
        let data = try StampTests.photo()
        let turns = await Turns()
        defer { turns.stop() }
        let before = turns.count
        _ = try await PickedPhoto.made(from: data, stamp: PhotoStamp(isOn: true))
        #expect(turns.count > before)
    }

    @Test(arguments: [false, true])
    func thePhotoIsTheOneMadeOnTheMainThread(stamped: Bool) async throws {
        let data = try StampTests.photo(), stamp = PhotoStamp(isOn: stamped, corner: .topLeft)
        let made = try await PickedPhoto.made(from: data, stamp: stamp), before = try PickedPhoto(data: data, stamp: stamp)
        #expect(made.upload.data == before.upload.data)
        #expect(made.upload.alt == before.upload.alt)
        #expect(made.stamp.isOn == stamped)
        #expect(made.taken == nil, "only a photo from the camera goes to Photos")
    }

    @Test func photosKeepTheirOrderAndOneThatCannotBeUsedIsReported() async throws {
        let files = [try picture(300), Data("not a picture".utf8), nil, try picture(100), try picture(200)]
        let turns = await Turns()
        defer { turns.stop() }
        let before = turns.count
        let (photos, failed) = await ComposerView.prepare(files) { $0 }
        #expect(photos.map(width) == [300, 100, 200])
        #expect(failed)
        #expect(turns.count > before, "the composer prepares them off the main actor")

        let (all, anyFailed) = await ComposerView.prepare([try picture(50)]) { $0 }
        #expect(all.count == 1)
        #expect(!anyFailed)
    }

    @Test func closingTheComposerStopsBeforeTheNextPhoto() async throws {
        let data = try picture(100)
        let gate = Gate()
        var read = 0
        let importing = Task {
            await ComposerView.prepare(Array(0..<4)) { _ in
                read += 1
                if read == 2 { await gate.wait() }
                return data
            }
        }
        await until { read == 2 }
        importing.cancel()
        gate.release()
        _ = await importing.value
        #expect(read == 2, "the third and fourth are never read")
    }
}
