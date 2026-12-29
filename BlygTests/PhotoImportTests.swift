import Foundation
import Testing
import UIKit
@testable import Blyg

/// Preparing picked and shared photos away from the main thread: the same uploads as before, in the order picked,
/// one at a time, and stopped when the composer closes.
@MainActor
struct PhotoImportTests {
    /// Whether the main thread was free while `work` was awaited. The block is in the main thread's queue before the work
    /// starts, so it runs before the work can come back, unless the work never leaves the main thread. (Counting
    /// `Task.yield` turns could miss: a yield waits in the background pool that all of Swift's work shares, so on a busy
    /// Mac the photo could be ready first.)
    private func mainThreadWasFree(during work: () async throws -> Void) async rethrows -> Bool {
        var wasFree = false
        DispatchQueue.main.async { wasFree = true }
        try await work()
        return wasFree
    }

    private func picture(_ width: Int) throws -> Data {
        try #require(StampTests.black(width, 40).jpegData(compressionQuality: 0.9))
    }

    private func width(_ photo: PickedPhoto) -> CGFloat? { UIImage(data: photo.upload.data)?.size.width }

    /// Made on the main actor, the call wouldn't pause, and nothing else could have a turn during it.
    @Test func theScreenKeepsItsTurnsWhileAPhotoIsPrepared() async throws {
        let data = try StampTests.photo()
        let wasFree = try await mainThreadWasFree { _ = try await PickedPhoto.made(from: data, stamp: PhotoStamp(isOn: true)) }
        #expect(wasFree)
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
        var photos: [PickedPhoto] = [], failed = false
        let wasFree = await mainThreadWasFree { (photos, failed) = await ComposerView.prepare(files) { $0 } }
        #expect(photos.map(width) == [300, 100, 200])
        #expect(failed)
        #expect(wasFree, "the composer prepares them off the main actor")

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
