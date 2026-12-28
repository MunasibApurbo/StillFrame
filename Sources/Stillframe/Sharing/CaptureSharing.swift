import AppKit

/// Prepares and writes multi-representation PNG/TIFF payloads to the macOS pasteboard.
enum CaptureClipboard {
    struct Payload: Sendable {
        let png: Data
        let tiff: Data?
    }

    @concurrent static func prepare(_ image: CGImage) async throws -> Payload {
        try encode(image)
    }

    private static func encode(_ image: CGImage) throws -> Payload {
        try autoreleasepool {
            let png = try ImageFile.data(image, as: .png)
            let tiff = ImageFile.tiffData(image)
            return Payload(png: png, tiff: tiff)
        }
    }

    static func write(_ image: CGImage, to pasteboard: NSPasteboard = .general) throws {
        try write(encode(image), to: pasteboard)
    }

    static func write(_ payload: Payload, to pasteboard: NSPasteboard = .general) throws {
        let item = NSPasteboardItem()
        item.setData(payload.png, forType: .png)
        if let tiff = payload.tiff { item.setData(tiff, forType: .tiff) }
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else { throw CaptureFailure.clipboard }
    }

    static func writeText(_ text: String, to pasteboard: NSPasteboard = .general) throws {
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else { throw CaptureFailure.clipboard }
    }
}

/// Uploads captures for temporary sharing (Litterbox or custom endpoint) and builds visual search URLs.
enum TemporaryLink {
    @concurrent static func upload(
        _ image: CGImage,
        expiration: LinkExpiration = .oneHour,
        customEndpoint: URL? = nil,
        session: URLSession = .shared
    ) async throws -> URL {
        let data = try ImageFile.data(image, as: .png)
        let boundary = "Stillframe-" + UUID().uuidString
        var body = Data()
        body.reserveCapacity(data.count + 512)
        func line(_ text: String) {
            body.append(contentsOf: text.utf8)
            body.append(contentsOf: [13, 10])
        }

        if customEndpoint == nil {
            for (key, value) in [("reqtype", "fileupload"), ("time", expiration.rawValue)] {
                line("--" + boundary)
                line("Content-Disposition: form-data; name=\"\(key)\"")
                line(""); line(value)
            }
        }
        line("--" + boundary)
        line("Content-Disposition: form-data; name=\"fileToUpload\"; filename=\"capture.png\"")
        line("Content-Type: image/png"); line("")
        body.append(data); line(""); line("--" + boundary + "--")

        let targetURL = customEndpoint ?? URL(string: "https://litterbox.catbox.moe/resources/internals/api.php")!
        var request = URLRequest(url: targetURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
        let (reply, response) = try await session.upload(for: request, from: body)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw CaptureFailure.upload("Upload failed.")
        }

        if customEndpoint != nil {
            guard let url = extractUploadedURL(from: reply),
                  let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
                  let host = url.host, !host.isEmpty else {
                throw CaptureFailure.upload("Upload endpoint did not return a valid link.")
            }
            return url
        }

        let value = String(data: reply, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let url = URL(string: value), url.scheme == "https", url.host == "litter.catbox.moe",
              !url.lastPathComponent.isEmpty else {
            throw CaptureFailure.upload("Upload failed.")
        }
        return url
    }

    static func extractUploadedURL(from data: Data) -> URL? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let direct = json["url"] as? String, let url = URL(string: direct) { return url }
            if let nested = json["data"] as? [String: Any], let link = nested["url"] as? String, let url = URL(string: link) {
                return url
            }
        }
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return URL(string: text)
    }

    static func validatedCustomEndpoint(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return url
    }

    static func searchURL(for link: URL) -> URL {
        var parts = URLComponents(string: "https://lens.google.com/uploadbyurl")!
        parts.queryItems = [URLQueryItem(name: "url", value: link.absoluteString)]
        return parts.url!
    }
}
