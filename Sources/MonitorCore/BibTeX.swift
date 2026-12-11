import Foundation

public struct BibTeXEntry: Codable, Sendable {
    public enum Source: String, Codable, Sendable {
        case inspire = "INSPIRE"
        case arxiv = "arXiv"
        case local = "local metadata"
    }

    public let text: String
    public let source: Source
}

public enum BibTeX {
    public static func lookup(_ paper: Paper, session: URLSession = .shared) async -> BibTeXEntry {
        var inspire = URLComponents(string: "https://inspirehep.net/api/arxiv/\(paper.id)")!
        inspire.queryItems = [URLQueryItem(name: "format", value: "bibtex")]
        if let result = try? await download(inspire.url!, session: session, timeout: 7),
           let text = parse(result) {
            return BibTeXEntry(text: text, source: .inspire)
        }
        if !Task.isCancelled,
           let result = try? await download(URL(string: "https://arxiv.org/bibtex/\(paper.id)")!, session: session, timeout: 7),
           let text = parse(result) {
            return BibTeXEntry(text: text, source: .arxiv)
        }
        return local(paper)
    }

    static func parse(_ data: Data) -> String? {
        guard let entry = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              entry.range(of: #"(?m)^\s*@(?:article|misc|inproceedings|proceedings|book|incollection|phdthesis|mastersthesis|techreport|unpublished|inbook|conference|manual|booklet)\s*\{"#,
                          options: [.regularExpression, .caseInsensitive]) != nil,
              entry.hasSuffix("}") else { return nil }
        return entry
    }

    public static func local(_ paper: Paper) -> BibTeXEntry {
        let key = "arXiv:" + paper.id.replacingOccurrences(of: "/", with: "-")
        var fields = ["title = {{\(field(paper.title))}}"]
        if !paper.authors.isEmpty { fields.append("author = {\(paper.authors.map(field).joined(separator: " and "))}") }
        if let year = year(paper) { fields.append("year = {\(year)}") }
        fields.append(contentsOf: ["eprint = {\(paper.versionedID)}", "archivePrefix = {arXiv}"])
        if let category = paper.categories.first { fields.append("primaryClass = {\(field(category))}") }
        fields.append("url = {\(paper.abstractURL.absoluteString)}")
        return BibTeXEntry(text: "@misc{\(key),\n    " + fields.joined(separator: ",\n    ") + "\n}", source: .local)
    }

    private static func year(_ paper: Paper) -> String? {
        if let date = paper.published, date.count >= 4 { return String(date.prefix(4)) }
        let sequence = paper.id.split(separator: "/").last ?? ""
        guard let short = Int(sequence.prefix(2)) else { return nil }
        return String((paper.id.contains("/") && short >= 91 ? 1900 : 2000) + short)
    }

    private static func field(_ text: String) -> String {
        let text = collapse(text)
        var groups = 0
        var bracesAreBalanced = true
        var escaped = false
        for char in text {
            defer { escaped = !escaped && char == "\\" }
            if escaped { continue }
            if char == "{" { groups += 1 }
            if char == "}" {
                groups -= 1
                if groups < 0 { bracesAreBalanced = false }
            }
        }
        bracesAreBalanced = bracesAreBalanced && groups == 0
        var math = false
        escaped = false
        var output = ""
        for char in text {
            defer { escaped = !escaped && char == "\\" }
            if !escaped {
                if char == "$" { math.toggle() }
                if (!math && "#%&_".contains(char)) || (!bracesAreBalanced && "{}".contains(char)) { output.append("\\") }
            }
            output.append(char)
        }
        if escaped { output.append("\\") }
        return output
    }
}
