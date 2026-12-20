import Foundation

struct UsenetConnection: Codable, Equatable, Sendable {
    var url = ""
    var apiKey = ""

    func endpoint(spotweb: Bool, parameters: [String: String]) throws -> URL {
        guard var parts = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil,
              !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw UsenetError.configuration
        }
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        if spotweb {
            if !parts.path.hasSuffix(".php") && !parts.path.hasSuffix("/api") {
                parts.path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                parts.path = "/" + (parts.path.isEmpty ? "" : parts.path + "/") + "index.php"
            }
        } else if !parts.path.hasSuffix("/api") {
            parts.path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            parts.path = "/" + (parts.path.isEmpty ? "" : parts.path + "/") + "api"
        }
        var values = parameters
        values["apikey"] = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if spotweb && parts.path.hasSuffix(".php") { values["page"] = "newznabapi" }
        let names = Set(values.keys)
        parts.queryItems = (parts.queryItems ?? []).filter { !names.contains($0.name) }
            + values.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // PHP and SABnzbd parse query strings as forms, where a literal + means a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let result = parts.url else { throw UsenetError.configuration }
        return result
    }
}

enum UsenetError: LocalizedError {
    case configuration, transport, response, rejected, storage

    var errorDescription: String? {
        switch self {
        case .configuration: String(localized: "Enter a valid server URL and API key.")
        case .transport: String(localized: "Could not reach the server. Check the address and network connection.")
        case .response: String(localized: "The server returned an unexpected response.")
        case .rejected: String(localized: "The server rejected the request. Check the API key and permissions.")
        case .storage: String(localized: "Could not access the saved connection in Keychain.")
        }
    }
}

struct SABJob: Decodable, Identifiable, Sendable {
    let nzo_id: String
    let filename: String? // Queue
    let name: String? // History
    let status: String
    let percentage: String?
    let size: String?
    let fail_message: String?

    var id: String { nzo_id }
    var title: String { filename ?? name ?? nzo_id }
    var progress: Double { min(100, max(0, Double(percentage ?? "") ?? 0)) / 100 }
}

struct SABQueue: Decodable, Sendable {
    let paused: Bool
    let status: String
    let speed: String?
    let slots: [SABJob]
}

struct UsenetAPI {
    private static let liveSession = URLSession(configuration: .ephemeral)
    var session: URLSession = UsenetAPI.liveSession

    func data(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        do {
            let (data, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw UsenetError.response }
            guard (200..<300).contains(response.statusCode) else { throw UsenetError.rejected }
            return data
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as UsenetError {
            throw error
        } catch {
            // URLSession errors can contain URLs with API keys. Never show or log them.
            throw UsenetError.transport
        }
    }

    func sab(_ connection: UsenetConnection, _ parameters: [String: String]) async throws -> Data {
        var parameters = parameters
        parameters["output"] = "json"
        let payload = try await data(connection.endpoint(spotweb: false, parameters: parameters))
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] else {
            throw UsenetError.response
        }
        if object["error"] != nil || object["status"] as? Bool == false { throw UsenetError.rejected }
        return payload
    }

    func queue(_ connection: UsenetConnection) async throws -> SABQueue {
        struct Envelope: Decodable { let queue: SABQueue }
        let payload = try await sab(connection, ["mode": "queue"])
        guard let result = try? JSONDecoder().decode(Envelope.self, from: payload) else { throw UsenetError.response }
        return result.queue
    }

    func history(_ connection: UsenetConnection, offset: Int) async throws -> [SABJob] {
        struct History: Decodable { let slots: [SABJob] }
        struct Envelope: Decodable { let history: History }
        let payload = try await sab(connection, ["mode": "history", "start": String(offset), "limit": "50"])
        guard let result = try? JSONDecoder().decode(Envelope.self, from: payload) else { throw UsenetError.response }
        return result.history.slots
    }

    func command(_ connection: UsenetConnection, _ parameters: [String: String]) async throws {
        struct Result: Decodable { let status: Bool }
        let payload = try await sab(connection, parameters)
        guard let result = try? JSONDecoder().decode(Result.self, from: payload), result.status else {
            throw UsenetError.rejected
        }
    }

    func search(_ connection: UsenetConnection, query: String, offset: Int) async throws -> [SpotwebSpot] {
        let url = try connection.endpoint(spotweb: true, parameters: [
            "t": "search", "q": query, "limit": "50", "offset": String(offset), "o": "xml"
        ])
        return try SpotwebFeed.decode(await data(url))
    }

    func download(_ spot: SpotwebSpot, from source: UsenetConnection, to target: UsenetConnection, category: String) async throws {
        let url = try source.endpoint(spotweb: true, parameters: ["t": "get", "id": spot.id])
        try await command(target, ["mode": "addurl", "name": url.absoluteString, "nzbname": spot.title, "cat": category])
    }
}

struct SpotwebSpot: Identifiable, Equatable, Sendable {
    var id = ""
    var title = ""
    var category = ""
    var date = ""
    var bytes: Int64 = 0
}

final class SpotwebFeed: NSObject, XMLParserDelegate {
    private var spots: [SpotwebSpot] = []
    private var current: SpotwebSpot?
    private var text = ""
    private var isRSS = false
    private var rejected = false

    static func decode(_ data: Data) throws -> [SpotwebSpot] {
        let delegate = SpotwebFeed()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        let parsed = parser.parse()
        if delegate.rejected { throw UsenetError.rejected }
        guard parsed, delegate.isRSS else { throw UsenetError.response }
        return delegate.spots
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes: [String: String]) {
        text = ""
        if elementName == "rss" { isRSS = true }
        if elementName == "error" { rejected = true }
        if elementName == "item" { current = SpotwebSpot() }
        if elementName == "enclosure" { current?.bytes = Int64(attributes["length"] ?? "") ?? 0 }
        if elementName == "newznab:attr", attributes["name"] == "size" {
            current?.bytes = Int64(attributes["value"] ?? "") ?? 0
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        text += String(decoding: CDATABlock, as: UTF8.self)
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "guid": current?.id = value
        case "title": current?.title = value
        case "category": current?.category = value
        case "pubDate": current?.date = value
        case "item":
            if let current, !current.id.isEmpty { spots.append(current) }
            current = nil
        default: break
        }
        text = ""
    }
}
