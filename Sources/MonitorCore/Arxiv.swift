import Foundation

public enum MonitorError: LocalizedError {
    case http(Int, String)
    case invalid(String)
    case noRecord
    case emptyTitle

    public var errorDescription: String? {
        switch self {
        case let .http(code, host): "\(host) returned HTTP \(code)."
        case .invalid(let message): message
        case .noRecord: "INSPIRE has no record for this paper yet."
        case .emptyTitle: "Enter an arXiv identifier or a search term."
        }
    }
}

public struct Listing: Sendable {
    public let date: String
    public let total: Int
    public let papers: [Paper]
}

public enum ArxivListing {
    private static let entities = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",
        "ndash": "–", "mdash": "—", "rsquo": "’", "lsquo": "‘", "ldquo": "“", "rdquo": "”",
        "hellip": "…", "minus": "−", "alpha": "α", "beta": "β", "gamma": "γ"
    ]

    public static func plainText(_ html: String) -> String {
        collapse(decodedText(html))
    }

    private static func decodedText(_ html: String) -> String {
        let withLines = html.replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
        let stripped = withLines.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
        let regex = try! NSRegularExpression(pattern: #"&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);"#)
        let decoded = NSMutableString(string: stripped)
        for match in regex.matches(in: stripped, range: NSRange(location: 0, length: decoded.length)).reversed() {
            let code = (stripped as NSString).substring(with: match.range(at: 1))
            var value = entities[code]
            if code.hasPrefix("#") {
                let hex = code.hasPrefix("#x")
                value = UInt32(code.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10)
                    .flatMap(UnicodeScalar.init).map(String.init)
            }
            if let value { decoded.replaceCharacters(in: match.range, with: value) }
        }
        return decoded as String
    }

    public static func parse(_ html: String, recent: Bool = false) throws -> Listing {
        guard let total = groups(#"(?i)Total of\s+([0-9,]+)\s+entries"#, html).first
            .flatMap({ Int($0[1].replacingOccurrences(of: ",", with: "")) })
        else { throw MonitorError.invalid("arXiv returned an unrecognized listing.") }

        let header = groups(#"(?i)Showing new listings for\s+([^<]+)"#, html).first?[1]
        let mainDate = header.flatMap(dayKey)
        var date = mainDate
        var latest = mainDate
        var kind = recent ? EntryKind.catchUp : .new
        var papers: [Paper] = []

        let blocks = groups(#"(?is)<dl\s+id=['"]articles['"][^>]*>(.*?)</dl>"#, html)
        let entries = blocks.map { $0[1] }.joined(separator: "\n")
        for match in groups(#"(?is)<h3[^>]*>(.*?)</h3>|<dt[^>]*>(.*?)</dt>\s*<dd[^>]*>(.*?)</dd>"#, entries) {
            if !match[1].isEmpty {
                let heading = plainText(match[1])
                if recent {
                    date = dayKey(heading)
                    if let date { latest = max(latest ?? date, date) }
                } else if heading.hasPrefix("Cross") {
                    kind = .crossList
                } else if heading.hasPrefix("Replacement") {
                    kind = .revision
                } else if heading.hasPrefix("New submissions") {
                    kind = .new
                }
                continue
            }
            guard let date,
                  let path = groups(#"(?i)href\s*=\s*['"]/abs/([^'"?#]+)"#, match[2]).first?[1],
                  let id = ArxivID(path) else { continue }
            let body = match[3]
            func field(_ field: String) -> String {
                groups(#"(?is)<div\s+class=['"]list-"# + field + #"\b[^'"]*['"][^>]*>(.*?)</div>"#, body)
                    .first?[1] ?? ""
            }
            func withoutLabel(_ text: String) -> String {
                plainText(text.replacingOccurrences(of: #"(?is)<span\s+class=['"]descriptor['"][^>]*>.*?</span>"#,
                                                      with: "", options: .regularExpression))
            }
            let title = withoutLabel(field("title"))
            guard !title.isEmpty else { continue }
            let authors = groups(#"(?is)<a\b[^>]*>(.*?)</a>"#, field("authors")).map { plainText($0[1]) }
            let categories = groups(#"\(([a-z][a-z-]*(?:\.[A-Za-z][A-Za-z-]*)?)\)"#, withoutLabel(field("subjects"))).map { $0[1] }
            let abstract = groups(#"(?is)<p\b[^>]*>(.*?)</p>"#, body).map { formattedAbstract(decodedText($0[1])) }.joined(separator: "\n\n")
            let htmlVersion = groups(#"(?i)/html/([^"'?#\s]+)"#, match[2]).first
                .flatMap { ArxivID($0[1])?.version }
            papers.append(Paper(id: id.base, version: id.version ?? htmlVersion ?? (kind == .new ? 1 : nil),
                                title: title, authors: authors, abstract: abstract, categories: categories,
                                comments: withoutLabel(field("comments")), announcement: date, kind: kind))
        }
        guard let latest, total == 0 || !papers.isEmpty else {
            throw MonitorError.invalid("arXiv listing dates or paper entries could not be read.")
        }
        return Listing(date: latest, total: total, papers: papers)
    }

    static func dayKey(_ text: String) -> String? {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        guard let match = groups(#"\b(\d{1,2})\s+([A-Z][a-z]{2})[a-z]*\s+(\d{4})\b"#, text).first,
              let month = months.firstIndex(of: match[2]), let day = Int(match[1]) else { return nil }
        return String(format: "%@-%02d-%02d", match[3], month + 1, day)
    }
}

public struct AtomResults: Sendable {
    public let papers: [Paper]
    public let total: Int

    public static func parse(_ data: Data) throws -> AtomResults {
        let handler = AtomParser()
        let parser = XMLParser(data: data)
        parser.delegate = handler
        guard parser.parse(), let total = handler.total else {
            throw MonitorError.invalid("arXiv returned an unrecognized search response.")
        }
        return AtomResults(papers: handler.papers, total: total)
    }
}

private final class AtomParser: NSObject, XMLParserDelegate {
    var papers: [Paper] = []
    var total: Int?
    private var stack: [String] = []
    private var value = ""
    private var fields: [String: String] = [:]
    private var authors: [String] = []
    private var categories: [String] = []

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String]) {
        stack.append(name)
        value = ""
        if name == "entry" { fields = [:]; authors = []; categories = [] }
        if stack.contains("entry"), let term = attributes["term"] {
            if name == "category" { categories.append(term) }
            if name == "arxiv:primary_category" { fields[name] = term }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { value += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let content = name == "summary" ? formattedAbstract(value) : collapse(value)
        if name == "entry", let id = fields["id"].flatMap(ArxivID.init), let title = fields["title"] {
            let primary = fields["arxiv:primary_category"]
            if let primary { categories = [primary] + categories.filter { $0 != primary } }
            papers.append(Paper(id: id.base, version: id.version, title: title, authors: authors,
                                abstract: fields["summary"] ?? "", categories: categories,
                                comments: fields["arxiv:comment"] ?? "", published: fields["published"].map { String($0.prefix(10)) }))
        } else if name == "opensearch:totalResults" { total = Int(content) }
        else if name == "name", stack.suffix(2).first == "author" { authors.append(content) }
        else if stack.suffix(2).first == "entry", !content.isEmpty { fields[name] = content }
        _ = stack.popLast()
        value = ""
    }
}

public struct CategoryScan: Sendable {
    public let category: String
    public let latest: String?
    public let papers: [Paper]
    public let recentDays: Set<String>?
    public let problem: String?
    public let historyNote: String?
}

public actor ArxivClient {
    private let session: URLSession
    private var nextRequest = Date.distantPast
    public init(session: URLSession = .shared) { self.session = session }

    public func search(_ input: String, field: ArxivSearchField = .all, start: Int = 0, limit: Int = 50) async throws -> AtomResults {
        try await atom(field.parameters(for: input), start: start, limit: limit)
    }

    public func details(_ ids: [String]) async throws -> [Paper] {
        let verified = ids.compactMap(ArxivID.init).map(\.value)
        guard !verified.isEmpty else { return [] }
        return try await atom([URLQueryItem(name: "id_list", value: verified.joined(separator: ","))],
                              start: 0, limit: verified.count).papers
    }

    private func atom(_ terms: [URLQueryItem], start: Int, limit: Int) async throws -> AtomResults {
        let now = Date()
        let slot = max(nextRequest, now)
        nextRequest = slot.addingTimeInterval(3.1)
        if slot > now { try await Task.sleep(nanoseconds: UInt64(slot.timeIntervalSince(now) * 1_000_000_000)) }
        var url = URLComponents(string: "https://export.arxiv.org/api/query")!
        url.queryItems = terms + [URLQueryItem(name: "start", value: String(start)),
                                 URLQueryItem(name: "max_results", value: String(limit))]
        return try AtomResults.parse(await download(url.url!, session: session))
    }

    public func scan(_ category: String, since: String?, recentAnchor: String?, includeRecent: Bool) async -> CategoryScan {
        let latest: Listing
        do {
            latest = try await listing(category: category, path: "new")
        } catch {
            return CategoryScan(category: category, latest: nil, papers: [], recentDays: nil,
                                problem: error.localizedDescription, historyNote: nil)
        }
        guard includeRecent || recentAnchor != latest.date else {
            return CategoryScan(category: category, latest: latest.date, papers: latest.papers, recentDays: nil,
                                problem: nil, historyNote: nil)
        }
        do {
            let recent = try await listing(category: category, path: "recent")
            let recentDays = Set(recent.papers.compactMap(\.announcement)).union([latest.date])
            let newIDs = Set(latest.papers.map(\.id))
            let earlier = recent.papers.filter { entry in
                entry.announcement != latest.date || !newIDs.contains(entry.id)
            }
            let historyNote = since.flatMap { previous in
                recentDays.min().flatMap { oldest in
                    previous < oldest ? "arXiv's recent window starts after the last cached release. Use Search arXiv for earlier papers." : nil
                }
            }
            return CategoryScan(category: category, latest: latest.date, papers: earlier + latest.papers,
                                recentDays: recentDays, problem: nil, historyNote: historyNote)
        } catch {
            return CategoryScan(category: category, latest: latest.date, papers: latest.papers, recentDays: nil,
                                problem: "Latest loaded. Recent listings: \(error.localizedDescription)", historyNote: nil)
        }
    }

    private func listing(category: String, path: String) async throws -> Listing {
        guard ArxivCategory.isValid(category) else { throw MonitorError.invalid("Unknown category.") }
        var all: [Paper] = []
        var current: Listing
        repeat {
            let url = URL(string: "https://arxiv.org/list/\(category)/\(path)?skip=\(all.count)&show=2000")!
            let data = try await download(url, session: session)
            current = try ArxivListing.parse(String(decoding: data, as: UTF8.self), recent: path == "recent")
            guard !current.papers.isEmpty || current.total == 0,
                  all.isEmpty || all.last?.id != current.papers.last?.id else {
                throw MonitorError.invalid("arXiv returned incomplete pagination.")
            }
            all += current.papers
        } while all.count < current.total
        return Listing(date: all.compactMap(\.announcement).max() ?? current.date, total: current.total, papers: all)
    }
}

public func download(_ url: URL, session: URLSession = .shared, timeout: TimeInterval = 35) async throws -> Data {
    var request = URLRequest(url: url, timeoutInterval: timeout)
    request.setValue("PreprintMonitor/1.6 (desktop preprint reader)", forHTTPHeaderField: "User-Agent")
    let (data, response) = try await session.data(for: request)
    guard let result = response as? HTTPURLResponse else { throw MonitorError.invalid("No HTTP response.") }
    guard (200..<300).contains(result.statusCode) else {
        throw MonitorError.http(result.statusCode, url.host ?? "Server")
    }
    return data
}

func formattedAbstract(_ raw: String) -> String {
    let source = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    var lines = source.components(separatedBy: "\n")
    while let first = lines.first, first.allSatisfy(\.isWhitespace) { lines.removeFirst() }
    while let last = lines.last, last.allSatisfy(\.isWhitespace) { lines.removeLast() }
    let indent = lines.filter { !$0.allSatisfy(\.isWhitespace) }
        .map { $0.prefix { $0 == " " || $0 == "\t" }.count }.min() ?? 0
    return lines.map { line in
        if line.allSatisfy(\.isWhitespace) { return "" }
        return String(line.dropFirst(indent))
    }.joined(separator: "\n")
}
