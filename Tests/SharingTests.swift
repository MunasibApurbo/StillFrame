import AppKit
import XCTest
@testable import StillFrame

private final class UploadStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let mode = request.value(forHTTPHeaderField: "X-Test-Response")
        let correct = request.httpMethod == "POST" && request.url?.path == "/resources/internals/api.php" &&
            request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary=Stillframe-") == true
        let status = correct && mode != "error" ? 200 : 503
        let body = mode == "wrong-host" ? "https://example.org/fake.png" : "https://litter.catbox.moe/test.png\n"
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class SharingTests: XCTestCase {
    private func session(response: String) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [UploadStub.self]
        config.httpAdditionalHeaders = ["X-Test-Response": response]
        return URLSession(configuration: config)
    }
    func testTemporaryLinkAndImageSearchURL() async throws {
        let stub = session(response: "ok")
        defer { stub.invalidateAndCancel() }
        let url = try await TemporaryLink.upload(fixture(), session: stub)
        XCTAssertEqual(url.absoluteString, "https://litter.catbox.moe/test.png")
        let parts = URLComponents(url: TemporaryLink.searchURL(for: url), resolvingAgainstBaseURL: false)
        XCTAssertEqual(parts?.host, "lens.google.com")
        XCTAssertEqual(parts?.queryItems?.first?.value, url.absoluteString)
    }
    func testServerErrorsAndUnexpectedLinkHostsAreRejected() async {
        for response in ["error", "wrong-host"] {
            let stub = session(response: response)
            defer { stub.invalidateAndCancel() }
            do { _ = try await TemporaryLink.upload(fixture(), session: stub); XCTFail("Invalid upload response was accepted") }
            catch { XCTAssertTrue(error is CaptureFailure) }
        }
    }

    func testCustomEndpointValidationExtractionAndExpirationUpload() async throws {
        XCTAssertNotNil(TemporaryLink.validatedCustomEndpoint("https://uploads.example.com/hook"))
        XCTAssertNotNil(TemporaryLink.validatedCustomEndpoint("http://localhost:8080/upload"))
        XCTAssertNil(TemporaryLink.validatedCustomEndpoint(""))
        XCTAssertNil(TemporaryLink.validatedCustomEndpoint("ftp://files.example.com/a"))
        XCTAssertNil(TemporaryLink.validatedCustomEndpoint("not a url"))

        let jsonURL = TemporaryLink.extractUploadedURL(from: Data("{\"url\":\"https://cdn.example.com/shot.png\"}".utf8))
        XCTAssertEqual(jsonURL?.absoluteString, "https://cdn.example.com/shot.png")

        let nestedURL = TemporaryLink.extractUploadedURL(from: Data("{\"data\":{\"url\":\"https://cdn.example.com/nested.png\"}}".utf8))
        XCTAssertEqual(nestedURL?.absoluteString, "https://cdn.example.com/nested.png")

        let textURL = TemporaryLink.extractUploadedURL(from: Data("  https://cdn.example.com/plain.png \n".utf8))
        XCTAssertEqual(textURL?.absoluteString, "https://cdn.example.com/plain.png")

        let stub = session(response: "ok")
        defer { stub.invalidateAndCancel() }
        let uploaded = try await TemporaryLink.upload(fixture(), expiration: .threeDays, session: stub)
        XCTAssertEqual(uploaded.absoluteString, "https://litter.catbox.moe/test.png")
    }
}
