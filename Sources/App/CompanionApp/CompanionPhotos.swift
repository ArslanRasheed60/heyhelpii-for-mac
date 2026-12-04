import CoreGraphics
import Foundation
import ImageIO
import AppCore
import Security
import Vision

/// One search result. `thumbnail` is the small copy, when the service has one.
public struct CompanionPhotoHit: Sendable, Equatable {
    public var thumbnail: URL?
    public var full: URL
    public init(thumbnail: URL? = nil, full: URL) {
        self.thumbnail = thumbnail
        self.full = full
    }
}

/// `photo()` needs an image provider. The person supplies a search key; with none, `photo` leaves the prompt.
public protocol CompanionPhotoSearching: Sendable {
    /// Image addresses for a query, best first.
    func search(query: String) async throws -> [URL]
    /// The same with small copies, for a service that has them.
    func hits(query: String) async throws -> [CompanionPhotoHit]
}

extension CompanionPhotoSearching {
    public func hits(query: String) async throws -> [CompanionPhotoHit] {
        try await search(query: query).map { CompanionPhotoHit(full: $0) }
    }
}

/// Downloads go through this. Live: `BoundedPhotoLoader`. Injected so a test opens no connection.
public protocol CompanionPhotoLoading: Sendable {
    func data(from url: URL) async throws -> Data
    /// At most `limit` bytes within `timeout` seconds, or it throws.
    func data(from url: URL, limit: Int, timeout: Double) async throws -> Data
}

extension CompanionPhotoLoading {
    public func data(from url: URL, limit: Int, timeout: Double) async throws -> Data { try await data(from: url) }
}

/// The photo query grammar, compared on a lowercased copy. Prefixes as `helpii-draw-pieces.js` and `CardPieces` emit
/// them.
public struct CompanionPhotoQuery: Sendable, Equatable {
    public var text: String
    public var noPeople = false
    public var isWeb = false
    public var page: URL?
    public var faviconHost: String?

    public init(_ raw: String) {
        var rest = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        func take(_ prefix: String) -> Bool {
            guard rest.lowercased().hasPrefix(prefix) else { return false }
            rest = String(rest.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            return true
        }
        noPeople = take("nopeople:")
        if take("favicon:") {
            faviconHost = rest.lowercased()
        } else if take("page:") {
            let parts = rest.components(separatedBy: " :: ")
            page = parts.first.flatMap { URL(string: $0.trimmingCharacters(in: .whitespaces)) }
            rest = parts.dropFirst().joined(separator: " :: ").trimmingCharacters(in: .whitespaces)
        } else {
            isWeb = take("web:")
        }
        text = rest
    }
}

public enum CompanionPhotoGuard {
    /// The refused names.
    static let refusedNames = ["localhost", "local", "internal", "intranet", "corp", "lan", "home", "arpa", "test", "invalid", "onion"]

    public static func isPublic(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https", url.user == nil, url.password == nil, let raw = url.host else { return false }
        let host = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        guard !host.isEmpty, let last = host.split(separator: ".").last, !refusedNames.contains(String(last)), host.contains(".") || host.contains(":") else { return false }
        return !isPrivateAddress(host)
    }

    /// Whether a name resolves only to public addresses. Blocking lookup off the main actor. Compiled only: a test opens no network.
    public static func resolvesPublic(_ url: URL) async -> Bool {
        guard let raw = url.host else { return false }
        let host = raw.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return await Task.detached { () -> Bool in
            var info: UnsafeMutablePointer<addrinfo>?
            guard getaddrinfo(host, nil, nil, &info) == 0 else { return false }
            defer { freeaddrinfo(info) }
            var node = info
            while let current = node {
                var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(current.pointee.ai_addr, current.pointee.ai_addrlen, &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0,
                    isPrivateAddress(String(cString: buffer)) { return false }
                node = current.pointee.ai_next
            }
            return true
        }.value
    }

    /// A literal address in a private range.
    public static func isPrivateAddress(_ host: String) -> Bool {
        var v4 = in_addr()
        if inet_pton(AF_INET, host, &v4) == 1 {
            let bytes = withUnsafeBytes(of: v4.s_addr) { Array($0) }
            switch (bytes[0], bytes[1]) {
            case (0, _), (10, _), (127, _), (169, 254), (192, 168), (172, 16...31), (100, 64...127), (224..., _): return true
            default: return false
            }
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, host, &v6) == 1 {
            let bytes = withUnsafeBytes(of: v6) { Array($0) }
            if bytes.allSatisfy({ $0 == 0 }) || (bytes[..<15].allSatisfy { $0 == 0 } && bytes[15] == 1) { return true }  // :: and ::1
            if bytes[0] & 0xFE == 0xFC || (bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80) { return true }  // fc00::/7, fe80::/10
            if bytes[..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
                return isPrivateAddress("\(bytes[12]).\(bytes[13]).\(bytes[14]).\(bytes[15])")
            }
        }
        return false
    }
}

/// Provider for the painter. Searches once more after an empty answer, races the hits, honours the query's prefixes.
@MainActor public final class CompanionPhotoProvider {
    nonisolated static let smallTimeout = 2.5, smallLimit = 1_500_000
    nonisolated static let fullTimeout = 6.0, fullLimit = 15_000_000
    nonisolated static let smallGrace = 1.2
    nonisolated static let headStart = 1.5
    nonisolated static let emptyRetryDelay = 0.3
    nonisolated static let faviconMinimumSide = 16

    private let search: any CompanionPhotoSearching
    /// `web:` queries look here first, for recent or web-only things.
    private let webSearch: (any CompanionPhotoSearching)?
    private let loader: any CompanionPhotoLoading

    /// The search's own hits, for the typed answer's picture row (no download here: the row loads its thumbnails).
    public func hits(query: String) async throws -> [CompanionPhotoHit] { try await search.hits(query: query) }
    private let peopleTest: @Sendable (CGImage) async -> Bool
    private let sleep: @Sendable (Double) async -> Void
    private let note: @Sendable (String) -> Void
    private var cache: [String: CGImage] = [:]
    private var loads: [String: Task<CGImage?, Never>] = [:]

    public init(
        search: any CompanionPhotoSearching, webSearch: (any CompanionPhotoSearching)? = nil, loader: any CompanionPhotoLoading,
        peopleTest: @escaping @Sendable (CGImage) async -> Bool = CompanionPeopleTest.showsPeople,
        sleep: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) },
        note: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.search = search
        self.webSearch = webSearch
        self.loader = loader
        self.peopleTest = peopleTest
        self.sleep = sleep
        self.note = note
    }

    public func image(for query: String, completion: @escaping (CGImage?) -> Void) {
        if let hit = cache[query] {
            completion(hit)
            return
        }
        // Two marks with one query share one load: `loads`.
        let load: Task<CGImage?, Never>
        if let running = loads[query] {
            load = running
        } else {
            let parsed = CompanionPhotoQuery(query)
            let search = search, webSearch = webSearch, loader = loader, peopleTest = peopleTest, sleep = sleep, note = note
            load = Task.detached {
                // A `page:` photo is that article's own picture when the page names one; else the name is searched.
                if let page = parsed.page, let found = await CompanionArticleImage.find(page: page, loader: loader, note: note),
                   let image = await Self.load(raw: query, parsed, search: CompanionFixedPhotoSearch(urls: [found]), loader: loader, peopleTest: peopleTest, sleep: sleep, note: note) {
                    return image
                }
                // A `web:` photo tries the web source first; nothing there falls back to the stock search.
                if parsed.isWeb, let webSearch,
                   let image = await Self.load(raw: query, parsed, search: webSearch, loader: loader, peopleTest: peopleTest, sleep: sleep, note: note) {
                    return image
                }
                return await Self.load(raw: query, parsed, search: search, loader: loader, peopleTest: peopleTest, sleep: sleep, note: note)
            }
            loads[query] = load
        }
        Task {
            let image = await load.value
            self.loads[query] = nil
            if let image { self.cache[query] = image }
            completion(image)
        }
    }

    nonisolated private static func load(
        raw: String, _ query: CompanionPhotoQuery, search: any CompanionPhotoSearching, loader: any CompanionPhotoLoading, peopleTest: @escaping @Sendable (CGImage) async -> Bool,
        sleep: @escaping @Sendable (Double) async -> Void, note: @escaping @Sendable (String) -> Void
    ) async -> CGImage? {
        if let host = query.faviconHost { return await favicon(host: host, loader: loader, note: note) }
        // `page:` and `web:` are tried on their own sources before this; what reaches here searches the words.
        var hits = (try? await search.hits(query: query.text)) ?? []
        if hits.isEmpty {
            note("photo \"\(raw)\": no results, trying the search once more")
            await sleep(emptyRetryDelay)
            hits = (try? await search.hits(query: query.text)) ?? []
        }
        if hits.isEmpty {
            note("photo \"\(raw)\": no photo found (the search gave back nothing)")
            return nil
        }
        let allowed = hits.filter { hit in
            let ok = CompanionPhotoGuard.isPublic(hit.full)
            if !ok { note("photo refused (not a public host): \(hit.full.host ?? "")") }
            return ok
        }
        // Each later hit starts when the head start of the one before is over. 1.5 s is exact.
        let winner: CGImage? = await withTaskGroup(of: (Int, CGImage?).self) { group in
            for (index, hit) in allowed.enumerated() {
                group.addTask {
                    if index > 0 { await sleep(headStart * Double(index)) }
                    guard !Task.isCancelled, let image = await download(hit, loader: loader) else { return (index, nil) }
                    if query.noPeople, await peopleTest(image) {
                        note("photo hit #\(index + 1) passed over: it shows people")
                        return (index, nil)
                    }
                    return (index, image)
                }
            }
            for await (_, image) in group {
                if let image {
                    group.cancelAll()
                    return image
                }
            }
            return nil
        }
        if winner == nil { note("photo \"\(raw)\": nothing found (none of \(hits.count) photos downloaded)") }
        return winner
    }

    /// After a small copy it gets 1.2 s more.
    nonisolated static func download(_ hit: CompanionPhotoHit, loader: any CompanionPhotoLoading, graceSleep: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) async -> CGImage? {
        let small = hit.thumbnail.flatMap { CompanionPhotoGuard.isPublic($0) ? $0 : nil }
        return await withTaskGroup(of: (kind: Int, image: CGImage?).self) { group in
            group.addTask { (0, decode(try? await loader.data(from: hit.full, limit: fullLimit, timeout: fullTimeout))) }
            if let small { group.addTask { (1, decode(try? await loader.data(from: small, limit: smallLimit, timeout: smallTimeout))) } }
            var kept: CGImage?
            for await arrival in group {
                switch arrival.kind {
                case 0:
                    if let image = arrival.image {
                        group.cancelAll()
                        return image
                    }
                    if let kept {
                        group.cancelAll()
                        return kept
                    }
                case 1:
                    kept = arrival.image
                    if kept != nil { group.addTask { await graceSleep(smallGrace); return (2, nil) } }
                default:
                    group.cancelAll()
                    return kept
                }
            }
            return kept
        }
    }

    nonisolated static func decode(_ data: Data?) -> CGImage? {
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// A site's icon, turned grey, dropped when none comes back.
    nonisolated static func faviconURL(host: String) -> URL? { URL(string: "https://icons.duckduckgo.com/ip3/\(host).ico") }

    nonisolated private static func favicon(host: String, loader: any CompanionPhotoLoading, note: @Sendable (String) -> Void) async -> CGImage? {
        guard let url = faviconURL(host: host), CompanionPhotoGuard.isPublic(url),
            let image = decode(try? await loader.data(from: url, limit: smallLimit, timeout: smallTimeout)), min(image.width, image.height) >= faviconMinimumSide
        else {
            note("source icon \"\(host)\": none")
            return nil
        }
        guard let grey = desaturated(image) else {
            note("source icon \"\(host)\": could not be turned grey")
            return nil
        }
        return grey
    }

    nonisolated static func desaturated(_ image: CGImage) -> CGImage? {
        let width = image.width, height = image.height
        // Grey with alpha is no CGBitmapContext format: draw in colour, then take luminance.
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let pixels = data.bindMemory(to: UInt8.self, capacity: width * height * 4)
        for i in 0..<(width * height) {
            let r = Double(pixels[i * 4]), g = Double(pixels[i * 4 + 1]), b = Double(pixels[i * 4 + 2])
            let y = UInt8(min(255, max(0, 0.2126 * r + 0.7152 * g + 0.0722 * b)))
            pixels[i * 4] = y
            pixels[i * 4 + 1] = y
            pixels[i * 4 + 2] = y
        }
        return context.makeImage()
    }
}

/// `nopeople`: a face taller than 0.06, or a person over 0.5 confidence covering over 0.05.
public enum CompanionPeopleTest {
    public static func counts(faceHeight: Double) -> Bool { faceHeight > 0.06 }
    public static func counts(humanConfidence: Double, area: Double) -> Bool { humanConfidence > 0.5 && area > 0.05 }

    @Sendable public static func showsPeople(_ image: CGImage) async -> Bool {
        let faces = VNDetectFaceRectanglesRequest()
        let humans = VNDetectHumanRectanglesRequest()
        humans.upperBodyOnly = false
        do { try VNImageRequestHandler(cgImage: image).perform([faces, humans]) } catch { return false }
        if (faces.results ?? []).contains(where: { counts(faceHeight: Double($0.boundingBox.height)) }) { return true }
        return (humans.results ?? []).contains { counts(humanConfidence: Double($0.confidence), area: Double($0.boundingBox.width * $0.boundingBox.height)) }
    }
}

/// A search with the person's own Pexels key. The key is read at use.
public struct KeyOrWebPhotoSearch: CompanionPhotoSearching {
    let hasKey: @Sendable () -> Bool
    let keyed: any CompanionPhotoSearching
    let web: any CompanionPhotoSearching

    public init(hasKey: @escaping @Sendable () -> Bool, keyed: any CompanionPhotoSearching, web: any CompanionPhotoSearching) {
        self.hasKey = hasKey
        self.keyed = keyed
        self.web = web
    }

    public func search(query: String) async throws -> [URL] { try await hits(query: query).map(\.full) }

    public func hits(query: String) async throws -> [CompanionPhotoHit] {
        let found = (try? await web.hits(query: query)) ?? []
        guard found.isEmpty, hasKey() else { return found }
        return try await keyed.hits(query: query)
    }
}

public struct KeyedPhotoSearch: CompanionPhotoSearching {
    let key: @Sendable () -> String?
    public init(key: @escaping @Sendable () -> String?) { self.key = key }

    public func search(query: String) async throws -> [URL] { try await hits(query: query).map(\.full) }

    public func hits(query: String) async throws -> [CompanionPhotoHit] {
        guard !query.isEmpty, let key = key(), var parts = URLComponents(string: "https://api.pexels.com/v1/search") else { return [] }
        parts.queryItems = [URLQueryItem(name: "query", value: query), URLQueryItem(name: "per_page", value: "5")]
        guard let url = parts.url else { return [] }
        var request = URLRequest(url: url)
        request.setValue(key, forHTTPHeaderField: "Authorization")
        // 15 s and 30 s, no URL cache, no cookies.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let (data, _) = try await session.data(for: request)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let photos = object?["photos"] as? [[String: Any]] ?? []
        return photos.compactMap { photo -> CompanionPhotoHit? in
            let sources = photo["src"] as? [String: Any]
            guard let full = (sources?["large"] as? String).flatMap(URL.init(string:)) else { return nil }
            return CompanionPhotoHit(thumbnail: (sources?["tiny"] as? String).flatMap(URL.init(string:)), full: full)
        }
    }
}

/// Here the page itself is read through the same public-host loader (at most 768 KB in 10 s) and its own lead picture
/// taken: `og:image`, `og:image:url`, `og:image:secure_url`, `twitter:image`, then `<link rel="image_src">`, resolved
/// against the page.
public enum CompanionArticleImage {
    public static let pageLimit = 786_432
    public static let pageTimeout = 10.0
    static let metaKeys = ["og:image", "og:image:url", "og:image:secure_url", "twitter:image", "twitter:image:src"]

    public static func find(page: URL, loader: any CompanionPhotoLoading, note: @Sendable (String) -> Void) async -> URL? {
        guard let data = try? await loader.data(from: page, limit: pageLimit, timeout: pageTimeout) else {
            note("photo page could not be read: \(page.host ?? "")")
            return nil
        }
        let html = String(decoding: data, as: UTF8.self)
        guard let url = imageURL(inHTML: html, page: page) else {
            note("photo page names no picture: \(page.host ?? "")")
            return nil
        }
        return url
    }

    /// The first named picture, in the order of `metaKeys`, then `image_src`.
    public static func imageURL(inHTML html: String, page: URL) -> URL? {
        let tags = matches(#"<meta\b[^>]*>"#, in: html)
        for key in metaKeys {
            for tag in tags {
                let name = (attribute("property", in: tag) ?? attribute("name", in: tag))?.lowercased()
                guard name == key, let content = attribute("content", in: tag), let url = resolve(content, page: page) else { continue }
                return url
            }
        }
        for tag in matches(#"<link\b[^>]*>"#, in: html) where attribute("rel", in: tag)?.lowercased() == "image_src" {
            if let href = attribute("href", in: tag), let url = resolve(href, page: page) { return url }
        }
        return nil
    }

    static func resolve(_ raw: String, page: URL) -> URL? {
        let decoded = raw.replacingOccurrences(of: "&amp;", with: "&").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !decoded.isEmpty, let url = URL(string: decoded, relativeTo: page)?.absoluteURL, ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        let pattern = #"\b"# + name + #"\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
        for group in 1...3 { if let range = Range(match.range(at: group), in: tag) { return String(tag[range]) } }
        return nil
    }
}

/// One known address, for the article's own picture.
struct CompanionFixedPhotoSearch: CompanionPhotoSearching {
    let urls: [URL]
    func search(query: String) async throws -> [URL] { urls }
    func hits(query: String) async throws -> [CompanionPhotoHit] { urls.map { CompanionPhotoHit(full: $0) } }
}

/// Bitmap files only, largest side scaled to 1,280 for the full copy and 320 for the thumbnail. The request carries a
/// generic client name and nothing about the person.
public struct WebPhotoSearch: CompanionPhotoSearching {
    public static let endpoint = "https://commons.wikimedia.org/w/api.php"
    public static let userAgent = "HeyHelpii/1.0 (macOS assistant)"
    static let imageTypes: Set<String> = ["image/jpeg", "image/png", "image/webp", "image/gif"]
    let fetch: @Sendable (URLRequest) async throws -> Data

    public init(fetch: @escaping @Sendable (URLRequest) async throws -> Data = WebPhotoSearch.liveFetch) { self.fetch = fetch }

    public func search(query: String) async throws -> [URL] { try await hits(query: query).map(\.full) }

    public func hits(query: String) async throws -> [CompanionPhotoHit] {
        guard let request = Self.request(query: query) else { return [] }
        return Self.parse(try await fetch(request))
    }

    static func request(query: String) -> URLRequest? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var parts = URLComponents(string: endpoint) else { return nil }
        parts.queryItems = [
            .init(name: "action", value: "query"), .init(name: "format", value: "json"), .init(name: "generator", value: "search"),
            .init(name: "gsrsearch", value: trimmed + " filetype:bitmap"), .init(name: "gsrnamespace", value: "6"), .init(name: "gsrlimit", value: "6"),
            .init(name: "prop", value: "imageinfo"), .init(name: "iiprop", value: "url|mime"), .init(name: "iiurlwidth", value: "1280"),
        ]
        guard let url = parts.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    /// Pages in search order (`index`), bitmap types only.
    static func parse(_ data: Data) -> [CompanionPhotoHit] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pages = (object["query"] as? [String: Any])?["pages"] as? [String: [String: Any]] else { return [] }
        return pages.values
            .sorted { ($0["index"] as? Int ?? .max) < ($1["index"] as? Int ?? .max) }
            .compactMap { page -> CompanionPhotoHit? in
                guard let info = (page["imageinfo"] as? [[String: Any]])?.first, let mime = info["mime"] as? String, imageTypes.contains(mime),
                      let full = ((info["thumburl"] ?? info["url"]) as? String).flatMap(URL.init(string:)) else { return nil }
                let thumbnail = (info["thumburl"] as? String).flatMap { URL(string: $0.replacingOccurrences(of: "1280px-", with: "320px-")) }
                return CompanionPhotoHit(thumbnail: thumbnail, full: full)
            }
    }

    public static let liveFetch: @Sendable (URLRequest) async throws -> Data = { request in
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(for: request).0
    }
}

public enum CompanionPhotoLoadError: Error, Equatable {
    case notPublic, tooLarge, badStatus
}

/// `RedirectGuard`: a redirect is followed only to a public host. Answers nil otherwise.
final class PhotoRedirectGuard: NSObject, URLSessionTaskDelegate {
    static func allows(_ target: URL?) -> Bool { target.map(CompanionPhotoGuard.isPublic) ?? false }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? {
        guard Self.allows(request.url), let url = request.url, await CompanionPhotoGuard.resolvesPublic(url) else { return nil }
        return request
    }
}

/// A site's own icon for link chips and source rows (`HelpiiSiteIconStore`).
public enum CompanionSiteIcons {
    public static let paths = ["/favicon.ico", "/apple-touch-icon.png"]
    public static let limit = 400_000
    public static let timeout = 3.0

    public static func urls(forHost host: String) -> [URL] {
        paths.compactMap { URL(string: "https://\(host)\($0)") }.filter(CompanionPhotoGuard.isPublic)
    }

    public static func data(forHost host: String, loader: any CompanionPhotoLoading) async -> Data? {
        for url in urls(forHost: host) {
            if let data = try? await loader.data(from: url, limit: limit, timeout: timeout), CompanionPhotoProvider.decode(data) != nil { return data }
        }
        return nil
    }
}

/// No cookies, no cache, a short timeout, a read that stops at the limit, a guard on redirects.
public struct BoundedPhotoLoader: CompanionPhotoLoading {
    public init() {}

    public func data(from url: URL) async throws -> Data {
        try await data(from: url, limit: CompanionPhotoProvider.fullLimit, timeout: CompanionPhotoProvider.fullTimeout)
    }

    public func data(from url: URL, limit: Int, timeout: Double) async throws -> Data {
        guard CompanionPhotoGuard.isPublic(url), await CompanionPhotoGuard.resolvesPublic(url) else { throw CompanionPhotoLoadError.notPublic }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        let session = URLSession(configuration: configuration, delegate: PhotoRedirectGuard(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (Macintosh) HeyHelpii", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await session.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw CompanionPhotoLoadError.badStatus }
        if response.expectedContentLength > Int64(limit) { throw CompanionPhotoLoadError.tooLarge }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count > limit { throw CompanionPhotoLoadError.tooLarge }
        }
        return data
    }
}

/// The person's photo search key. The secret lives in the Keychain and is read only when a search runs. The marker in
/// defaults says one was saved, so building a prompt never touches the Keychain. Nothing here logs the key. Settings
/// binds to `hasKey`, `save` and `remove`.
@MainActor public final class CompanionPhotoKeyStore {
    public static let presenceKey = "heyhelpii.photoSearchKey.saved"
    public static let settingsTitle = "Photo search key"

    private let storage: any APIKeySecretStorage
    private let defaults: UserDefaults

    public init(storage: any APIKeySecretStorage, defaults: UserDefaults) {
        self.storage = storage
        self.defaults = defaults
    }

    public var hasKey: Bool { defaults.bool(forKey: Self.presenceKey) }

    public func save(_ raw: String) throws {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return try remove() }
        try storage.write(trimmed)
        defaults.set(true, forKey: Self.presenceKey)
    }

    public func remove() throws {
        try storage.remove()
        defaults.removeObject(forKey: Self.presenceKey)
    }

    /// For the search itself, at use.
    nonisolated func keyReader() -> @Sendable () -> String? {
        let storage = storage
        return { try? storage.read() }
    }
}

/// A separate Keychain item from the model keys.
public struct KeychainPhotoKeyStorage: APIKeySecretStorage {
    public static let service = "com.heyhelpii.photo-search"
    public static let account = "search-key"

    private let itemService: String
    private let itemAccount: String

    public init(service: String = Self.service, account: String = Self.account) {
        itemService = service
        itemAccount = account
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: itemService, kSecAttrAccount as String: itemAccount]
    }

    public func read() throws -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw CompanionPhotoKeyError.keychain(status) }
        return String(data: data, encoding: .utf8)
    }

    public func write(_ value: String) throws {
        let data = Data(value.utf8)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw CompanionPhotoKeyError.keychain(status) }
    }

    public func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw CompanionPhotoKeyError.keychain(status) }
    }
}

public enum CompanionPhotoKeyError: Error, Equatable {
    case keychain(OSStatus)
}
