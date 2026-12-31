import Foundation

// The normal suite intercepts every request before it can reach the network.
// --live only lists public releases. It never downloads or installs an update.
if CommandLine.arguments.dropFirst().elementsEqual(["--live"]) {
    let latest = try await MiniFeed.latest()
    print("Latest compatible release:", latest?.version.description ?? "none")
    exit(0)
}

final class Fixture: URLProtocol {
    struct Reply {
        var body: Data
        var status = 200
        var finalURL: URL?
        var length: Int?
    }
    static var replies = [String: Reply]()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        precondition(request.httpMethod == "GET" && request.httpBody == nil && !request.httpShouldHandleCookies)
        precondition(request.value(forHTTPHeaderField: "User-Agent") == "guBopomofo-Updater")
        for key in ["Cookie", "Authorization", "Referer"] {
            precondition(request.value(forHTTPHeaderField: key) == nil)
        }
        let url = request.url!
        guard let reply = Self.replies[url.absoluteString] else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let fields = reply.length.map { ["Content-Length": String($0)] }
        let response = HTTPURLResponse(
            url: reply.finalURL ?? url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: fields
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

func expectError(_ fragment: String, _ action: () async throws -> Void) async {
    do {
        try await action()
        fatalError("Expected failure: \(fragment)")
    } catch {
        precondition(error.localizedDescription.contains(fragment), "Unexpected error: \(error.localizedDescription)")
    }
}

typealias Object = [String: Any]
let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"  // "abc"
let api = "https://api.github.com/repos/Jerming/guBopomofo/releases?per_page=100&page="
let cdn = URL(string: "https://release-assets.githubusercontent.com/github-production-release-asset/a?token=x")!
func listing(_ version: String, draft: Bool = false, pre: Bool = false, assets: [Object]? = nil) -> Object {
    let name = "guBopomofo-\(version)-Notarized.dmg"
    let url = "https://github.com/Jerming/guBopomofo/releases/download/v\(version)/\(name)"
    let asset: Object = [
        "name": name, "browser_download_url": url, "size": 3, "digest": "sha256:" + digest, "state": "uploaded",
    ]
    return ["tag_name": "v" + version, "draft": draft, "prerelease": pre, "assets": assets ?? [asset]]
}
func page(_ rows: [Object], index: Int = 1) throws {
    Fixture.replies[api + String(index)] = Fixture.Reply(body: try JSONSerialization.data(withJSONObject: rows))
}

for bad in ["", ".", "1", "-1.3", "01.3", "1.+3", "1.3.", "1.3\n", "１.３", "1.3.0.0", "1.3-beta", "v1.3"] {
    precondition(MiniVersion(bad) == nil)
}
precondition(MiniVersion("1.3") == MiniVersion("1.3.0"))
precondition(MiniVersion("1.10")! > MiniVersion("1.9.11")!)
precondition(MiniVersion("1.3.10")! > MiniVersion("1.3.9")!)
precondition(MiniVersion("1.3.0")?.description == "1.3.0")
precondition(MiniFeed.allowsCDN(cdn))
for bad in [
    "http://release-assets.githubusercontent.com/path", "https://release-assets.githubusercontent.com.evil.test/",
    "https://release-assets.githubusercontent.com@evil.test/", "https://evil.test@release-assets.githubusercontent.com/",
    "https://objects.githubusercontent.com:8080/", "https://github.com/other/repo", "https://api.github.com/",
] {
    precondition(!MiniFeed.allowsCDN(URL(string: bad)!))
}

let config = URLSessionConfiguration.ephemeral
config.protocolClasses = [Fixture.self]
let session = URLSession(configuration: config)
defer { session.invalidateAndCancel() }
func latest() async throws -> MiniRelease? { try await MiniFeed.latest(using: session) }

await expectError("沒有網路") { _ = try await latest() }
Fixture.replies[api + "1"] = Fixture.Reply(body: Data(), status: 429)
await expectError("限制") { _ = try await latest() }
Fixture.replies[api + "1"] = Fixture.Reply(body: Data(), status: 500)
await expectError("500") { _ = try await latest() }
Fixture.replies[api + "1"] = Fixture.Reply(body: Data("invalid".utf8))
await expectError("版本資訊") { _ = try await latest() }
Fixture.replies[api + "1"] = Fixture.Reply(body: Data("[]".utf8), status: 301)
await expectError("官方") { _ = try await latest() }

let skipped = [
    listing("1.4.9", assets: []), listing("4.0.1", assets: [["name": "KanaBopoA-4.0.1-Notarized.dmg"]]),
    listing("4.0.2-beta"), listing("5.0", draft: true), listing("5.1", pre: true),
    listing("6.0").merging(["tag_name": "mini-v6.0"]) { _, new in new },
]
try page(skipped)
let none = try await latest()
precondition(none == nil)
try page(skipped + [listing("4.0.2")])
let renamed = try await latest()
precondition(renamed?.version.description == "4.0.2")
let official = "https://github.com/Jerming/guBopomofo/releases/download/v4.0.2/guBopomofo-4.0.2-Notarized.dmg"
precondition(renamed?.url.absoluteString == official)
try page(Array(repeating: listing("4.9"), count: 100))
try page(skipped + [listing("4.10.1"), listing("4.10")], index: 2)
let secondPage = try await latest()
precondition(secondPage?.version.description == "4.10.1")

try page([listing("4.0.2"), listing("4.0.3", assets: [])])
await expectError("4.0.3") { _ = try await latest() }
let entry = listing("4.0.2")
let asset = (entry["assets"] as! [Object])[0]
@MainActor
func badAsset(_ patch: Object, _ diagnosis: String) async throws {
    try page([listing("4.0.2", assets: [asset.merging(patch) { _, new in new }])])
    await expectError(diagnosis) { _ = try await latest() }
}
try await badAsset(["name": "guBopomofo-4.0.2.dmg"], "尚未就緒")
try await badAsset(["name": "KanaBopoA-4.0.2-Notarized.dmg"], "尚未就緒")
try await badAsset(["state": "starter"], "尚未就緒")
let rejectedURLs = [
    official.replacingOccurrences(of: "/Jerming/guBopomofo/", with: "/Jerming/KanaBopoA/"),
    official.replacingOccurrences(of: "/Jerming/", with: "/Impostor/"),
    official.replacingOccurrences(of: "github.com", with: "github.com.evil.test"),
    official.replacingOccurrences(of: "https://", with: "http://"),
    official.replacingOccurrences(of: "/v4.0.2/", with: "/v4.0.1/"),
    official + "?x",
]
for bad in rejectedURLs {
    try await badAsset(["browser_download_url": bad], "官方")
}
try await badAsset(["digest": "sha256:abc"], "資訊")
try await badAsset(["digest": "sha256:" + String(repeating: "g", count: 64)], "資訊")
try await badAsset(["digest": NSNull()], "資訊")
try await badAsset(["size": 0], "資訊")
try await badAsset(["size": 64 * 1024 * 1024 + 1], "超過")
try page([listing("4.0.2", assets: [asset, asset])])
await expectError("資訊") { _ = try await latest() }

try page([entry])
let update = try await latest()!
precondition(update.version == MiniVersion("4.0.2") && update.size == 3 && update.digest == digest)
let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
defer { try? FileManager.default.removeItem(at: folder) }
let target = folder.appendingPathComponent("update.dmg")
let contents = Data("abc".utf8)
func fetch() async throws { try await MiniFeed.download(update, to: target, using: session) }
let key = update.url.absoluteString
for bad in rejectedURLs {
    let forged = MiniRelease(version: update.version, url: URL(string: bad)!, digest: digest, size: 3)
    await expectError("官方") { try await MiniFeed.download(forged, to: target, using: session) }
}
Fixture.replies[key] = Fixture.Reply(body: contents, status: 302)
await expectError("官方") { try await fetch() }
Fixture.replies[key] = Fixture.Reply(body: contents, finalURL: URL(string: "https://evil.test/"))
await expectError("官方") { try await fetch() }
Fixture.replies[key] = Fixture.Reply(body: contents, length: 400)
await expectError("超過") { try await fetch() }
Fixture.replies[key] = Fixture.Reply(body: Data("abcd".utf8))
await expectError("超過") { try await fetch() }
for bad in ["ab", "bad"] {
    Fixture.replies[key] = Fixture.Reply(body: Data(bad.utf8))
    await expectError("SHA-256") { try await fetch() }
}
precondition(!FileManager.default.fileExists(atPath: target.path))
Fixture.replies[key] = Fixture.Reply(body: contents, finalURL: cdn, length: 3)
try await fetch()
await expectError("儲存") { try await fetch() }
let installed = try Data(contentsOf: target)
let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
precondition(installed == contents && files == ["update.dmg"])
print("Release feed tests passed")
