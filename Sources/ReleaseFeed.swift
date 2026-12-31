import CryptoKit
import Foundation

struct MiniVersion: Comparable, CustomStringConvertible, Sendable {
    let description: String
    private let parts: (Int, Int, Int)

    init?(_ text: String) {
        let fields = text.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(fields.count),
            fields.allSatisfy({
                !$0.isEmpty && ($0.count == 1 || $0.first != "0") && $0.utf8.allSatisfy { (48...57).contains($0) }
            })
        else { return nil }
        let values = fields.compactMap { Int($0) }
        guard values.count == fields.count else { return nil }
        description = text
        parts = (values[0], values[1], values.count == 3 ? values[2] : 0)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.parts == rhs.parts }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.parts < rhs.parts }
}

struct MiniRelease: Sendable {
    let version: MiniVersion
    let url: URL
    let digest: String  // Lowercase SHA-256 hex, without the GitHub algorithm prefix.
    let size: Int
}

enum MiniFeed {
    private static let repository = "Jerming/guBopomofo"
    // Earlier releases used the old repository and DMG name.
    private static let minimum = MiniVersion("4.0.2")!
    private static let maxImageSize = 64 * 1024 * 1024
    private static let pageSize = 100

    private enum Failure: LocalizedError {
        case offline, connection, invalidFeed, invalidAsset, untrusted, tooLarge, mismatch, save
        case http(Int), missing(MiniVersion)

        var errorDescription: String? {
            switch self {
            case .offline: return "目前沒有網路連線，請連上網路後再試。"
            case .connection: return "無法連線至 GitHub，請稍後再試。"
            case .http(403), .http(429): return "GitHub 暫時限制了請求，請稍後再試。"
            case .http(let code): return "GitHub 回應錯誤（HTTP \(code)），請稍後再試。"
            case .invalidFeed: return "無法讀取 GitHub 的版本資訊。"
            case .missing(let version): return "已發布 \(version) 版，但公證版 DMG 尚未就緒，請稍後再試。"
            case .invalidAsset: return "GitHub 的安裝檔資訊不完整或格式錯誤。"
            case .untrusted: return "更新網址與官方下載位置不符，已停止下載。"
            case .tooLarge: return "下載內容超過預期大小，已停止下載。"
            case .mismatch: return "下載檔的大小或 SHA-256 與 GitHub 記錄不符，請重新下載。"
            case .save: return "無法儲存更新檔，請檢查磁碟空間及寫入權限。"
            }
        }
    }

    private struct Listing: Decodable {
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]?
    }

    private struct Asset: Decodable {
        let name: String
        let state: String?
        let browser_download_url: String?
        let digest: String?
        let size: Int?
    }

    private static func imageName(_ version: MiniVersion) -> String {
        "guBopomofo-\(version)-Notarized.dmg"
    }

    private static func imageURL(_ version: MiniVersion) -> String {
        "https://github.com/\(repository)/releases/download/v\(version)/\(imageName(version))"
    }

    // Recheck at the download boundary even if a caller constructs a MiniRelease directly.
    private static func validate(_ release: MiniRelease) throws {
        guard release.version >= minimum, release.url.absoluteString == imageURL(release.version) else {
            throw Failure.untrusted
        }
        guard release.size > 0, release.digest.utf8.count == 64,
            release.digest.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw Failure.invalidAsset }
        guard release.size <= maxImageSize else { throw Failure.tooLarge }
    }

    static func latest() async throws -> MiniRelease? {
        try await latest(using: session)
    }

    static func latest(using session: URLSession) async throws -> MiniRelease? {
        var page = 1
        var newest: (MiniVersion, Listing)?
        while true {
            // Build pages locally. Never follow Link headers or assume publication order is version order.
            let endpoint = "https://api.github.com/repos/\(repository)/releases?per_page=\(pageSize)&page=\(page)"
            let data = try await read(URL(string: endpoint)!, image: false, limit: 16 * 1024 * 1024, using: session)
            guard let entries = try? JSONDecoder().decode([Listing].self, from: data),
                entries.count <= pageSize
            else { throw Failure.invalidFeed }
            for entry in entries where !entry.draft && !entry.prerelease && entry.tag_name.hasPrefix("v") {
                guard let version = MiniVersion(String(entry.tag_name.dropFirst())), version >= minimum else {
                    continue
                }
                if let previous = newest, version <= previous.0 { continue }
                newest = (version, entry)
            }
            if entries.count < pageSize { break }
            guard page < 50 else { throw Failure.invalidFeed }
            page += 1
        }
        guard let (version, listing) = newest else { return nil }
        let matches = (listing.assets ?? []).filter { $0.name == imageName(version) }
        guard let asset = matches.first, asset.state == "uploaded" else { throw Failure.missing(version) }
        guard matches.count == 1, let size = asset.size, let digest = asset.digest, digest.hasPrefix("sha256:")
        else { throw Failure.invalidAsset }
        guard let text = asset.browser_download_url, text == imageURL(version), let url = URL(string: text)
        else { throw Failure.untrusted }
        let release = MiniRelease(version: version, url: url, digest: String(digest.dropFirst(7)), size: size)
        try validate(release)
        return release
    }

    static func download(_ release: MiniRelease, to destination: URL) async throws {
        try await download(release, to: destination, using: session)
    }

    static func download(_ release: MiniRelease, to destination: URL, using session: URLSession) async throws {
        try validate(release)
        guard destination.isFileURL, (destination.host ?? "").isEmpty else { throw Failure.save }
        let data = try await read(release.url, image: true, limit: release.size, using: session)
        guard data.count == release.size,
            SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == release.digest
        else { throw Failure.mismatch }
        try Task.checkCancellation()
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        do {
            try data.write(to: temporary, options: .withoutOverwriting)
            defer { try? FileManager.default.removeItem(at: temporary) }
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            throw Failure.save
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 180
        return URLSession(configuration: config)
    }()

    private static func request(_ url: URL, image: Bool) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpShouldHandleCookies = false
        request.setValue("guBopomofo-Updater", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        request.setValue(image ? "application/octet-stream" : "application/vnd.github+json", forHTTPHeaderField: "Accept")
        return request
    }

    static func allowsCDN(_ url: URL) -> Bool {
        guard let host = url.host, ["release-assets.githubusercontent.com", "objects.githubusercontent.com"].contains(host)
        else { return false }
        return url.absoluteString.hasPrefix("https://\(host)/") && url.user == nil && url.password == nil
            && url.port == nil && url.fragment == nil
    }

    private final class Redirects: NSObject, URLSessionTaskDelegate {
        let image: Bool
        init(image: Bool) { self.image = image }

        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest proposed: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
        ) {
            guard image, let url = proposed.url, MiniFeed.allowsCDN(url) else {
                completionHandler(nil)
                return
            }
            completionHandler(MiniFeed.request(url, image: true))
        }
    }

    private static func read(_ url: URL, image: Bool, limit: Int, using session: URLSession) async throws -> Data {
        do {
            let (bytes, response) = try await session.bytes(for: request(url, image: image), delegate: Redirects(image: image))
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse, let final = http.url,
                final == url || (image && allowsCDN(final)), !(300..<400).contains(http.statusCode)
            else { throw Failure.untrusted }
            guard http.statusCode == 200 else { throw Failure.http(http.statusCode) }
            guard http.expectedContentLength <= limit else { throw Failure.tooLarge }
            var data = Data()
            if http.expectedContentLength > 0 { data.reserveCapacity(Int(http.expectedContentLength)) }
            for try await byte in bytes {
                guard data.count < limit else { throw Failure.tooLarge }
                data.append(byte)
            }
            return data
        } catch let failure as Failure {
            throw failure
        } catch URLError.notConnectedToInternet {
            throw Failure.offline
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw Failure.connection
        }
    }
}
