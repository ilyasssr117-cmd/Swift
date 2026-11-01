import XCTest
@testable import VXTUBE

final class AppModelTests: XCTestCase {
    func testSafeURLAcceptsHTTPS() {
        XCTAssertNotNil(Video.safeURL("https://media.example.org/video.mp4"))
    }

    func testSafeURLRejectsCredentialAndUnsupportedSchemes() {
        XCTAssertNil(Video.safeURL("javascript:alert(1)"))
        XCTAssertNil(Video.safeURL("http://media.example.org/video.mp4"))
        XCTAssertNil(Video.safeURL("https://user:pass@example.org/video.mp4"))
        XCTAssertNil(Video.safeURL("file:///private/video.mp4"))
    }

    func testWithoutStreamPreservesMetadataButRemovesPlayableSource() {
        let video = Video(id: "42", title: "Sample", streamURL: "https://media.example.org/a.mp4",
                          thumbnailURL: "https://media.example.org/thumb.jpg", description: "Description")
        let saved = video.withoutStream()
        XCTAssertNil(saved.streamURL)
        XCTAssertEqual(saved.title, video.title)
        XCTAssertEqual(saved.thumbnailURL, video.thumbnailURL)
    }

    func testQualitySelectionPrefersClosestQualityAtOrBelowPreference() {
        let video = Video(id: "1", title: "Sample", streamURL: "https://media.example.org/original.mp4",
                          qualities: [
                            StreamQuality(height: 1080, url: "https://media.example.org/1080.mp4"),
                            StreamQuality(height: 720, url: "https://media.example.org/720.mp4"),
                            StreamQuality(height: 480, url: "https://media.example.org/480.mp4")
                          ])
        XCTAssertEqual(video.stream(for: 900), "https://media.example.org/720.mp4")
        XCTAssertEqual(video.stream(for: 1080), "https://media.example.org/1080.mp4")
    }
}
