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
        #expect(failure?.message ==
            "Photos access is not allowed. Allow Photo Collage in System Settings → Privacy & Security → Photos, then try again.")
    }

    @Test func undecidedAccessAsksTheUserToAnswerThePrompt() {
        let failure = PhotosFailure(access: .notDetermined)
        #expect(failure?.exitCode == 3)
        #expect(failure?.message ==
            "Photos access was not granted. Run the command again and choose Allow when macOS asks about Photo Collage.")
    }

    @Test func restrictedAccessNamesWhoCanLiftIt() {
        let failure = PhotosFailure(access: .restricted)
        #expect(failure?.exitCode == 3)
        #expect(failure?.message ==
            "Photos access is restricted on this Mac by Screen Time or a device management profile. Ask the Mac's administrator to allow it.")
    }

    @Test func partialExportsExitWithFourAndPointToTheJSON() {
        let ok = ExportResult(id: "A", outcome: .exported(URL(fileURLWithPath: "/tmp/a.jpg")))
        let bad = ExportResult(id: "B", outcome: .failed("Could not download."))
        #expect(ExportResult.failure([ok, ok]) == nil)
        #expect(ExportResult.failure([ok, bad, bad]) == PhotosFailure(
            "2 of 3 photos could not be exported; see the error for each in the JSON output.", exitCode: 4))
    }

    @Test func thumbnailBatchesWithNoPreviewExitWithFour() {
        let report = ThumbnailReport([("A", .failed(.timedOut)), ("B", .failed(.timedOut))])
        #expect(report.failure?.exitCode == 4)
        #expect(ThumbnailReport([("A", .saved(URL(fileURLWithPath: "/tmp/A.jpg"))), ("B", .failed(.timedOut))])
            .failure == nil)
    }

    @Test func otherFailuresExitWithOne() {
        #expect(PhotosFailure("Could not format the album list as JSON.").exitCode == 1)
    }
}

@Suite struct DownloadTimeoutTests {
    @Test func downloadsGiveUpAfterAMinuteWithoutProgress() {
        #expect(ExportRequest.downloadIdleTimeout == .seconds(60))
        #expect(ThumbnailsRequest.downloadIdleTimeout == .seconds(30))
    }

    @Test func aStalledExportSaysWhatToDo() {
        #expect(ExportRequest.timedOutMessage ==
            "The download from iCloud made no progress for 60 seconds, so it was stopped. "
            + "Check the network and iCloud Photos, then try again or choose another photo.")
    }

    @Test func aStalledPreviewIsReportedAsTimedOut() throws {
        let json = try ThumbnailReport([("A", .failed(.timedOut))]).json()
        #expect(json == """
            [{"error":"timed_out","id":"A","message":"The photo did not load from iCloud within 30 seconds. \
            Check the network and iCloud Photos, then try again or skip this photo."}]
            """)
    }
}
