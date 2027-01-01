import CollageCore
import Foundation
import Testing

@Suite struct PhotosFailureTests {
    @Test func usageErrorsExitWithTwo() {
        let failure = PhotosFailure(UsageError("Give a photo ID with --id, as printed by photos search."))
        #expect(failure.exitCode == 2)
        #expect(failure.message == "Give a photo ID with --id, as printed by photos search.")
    }

    @Test(arguments: [PhotosAccess.authorized, .limited])
    func grantedAccessIsNoFailure(access: PhotosAccess) {
        #expect(PhotosFailure(access: access) == nil)
    }

    @Test func deniedAccessPointsToSystemSettings() {
        let failure = PhotosFailure(access: .denied)
        #expect(failure?.exitCode == 3)
        #expect(
            failure?.message
                == "Photos access is not allowed. Allow Photo Collage in System Settings → Privacy & Security → Photos, then try again."
        )
    }

    @Test func undecidedAccessAsksTheUserToAnswerThePrompt() {
        let failure = PhotosFailure(access: .notDetermined)
        #expect(failure?.exitCode == 3)
        #expect(
            failure?.message
                == "Photos access was not granted. Run the command again and choose Allow when macOS asks about Photo Collage."
        )
    }

    @Test func restrictedAccessNamesWhoCanLiftIt() {
        let failure = PhotosFailure(access: .restricted)
        #expect(failure?.exitCode == 3)
        #expect(
            failure?.message
                == "Photos access is restricted on this Mac by Screen Time or a device management profile. Ask the Mac's administrator to allow it."
        )
    }

    @Test func partialExportsExitWithFourAndPointToTheJSON() {
        let ok = PhotoResult(id: "A", outcome: .saved(URL(fileURLWithPath: "/tmp/a.jpg")))
        let bad = PhotoResult(id: "B", outcome: .failed(.unavailable()))
        #expect(PhotoReport.export([ok, ok]).failure == nil)
        #expect(
            PhotoReport.export([ok, bad, bad]).failure
                == PhotosFailure(
                    "2 of 3 photos could not be exported; see the error for each in the JSON output.", exitCode: 4))
    }

    @Test func thumbnailBatchesWithNoPreviewExitWithFour() {
        let slow = PhotoResult(id: "B", outcome: .failed(.timedOut(.preview)))
        #expect(
            PhotoReport.thumbnails([PhotoResult(id: "A", outcome: .failed(.timedOut(.preview))), slow])
                .failure?.exitCode == 4)
        #expect(
            PhotoReport.thumbnails([PhotoResult(id: "A", outcome: .saved(URL(fileURLWithPath: "/tmp/A.jpg"))), slow])
                .failure == nil)
    }

    @Test func otherFailuresExitWithOne() {
        #expect(PhotosFailure("Could not format the album list as JSON.").exitCode == 1)
    }
}

@Suite struct DownloadTimeoutTests {
    @Test func previewsGiveUpSoonerThanOriginals() {
        #expect(PhotoDownload.preview.idleTimeout == .seconds(30))
        #expect(PhotoDownload.original.idleTimeout == .seconds(60))
    }
}
