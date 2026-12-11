import Foundation

public enum ArxivSearchField: String, CaseIterable, Sendable {
    case all = "All fields"
    case title = "Title"
    case author = "Author"
    case abstract = "Abstract"
    case identifier = "arXiv ID"
    case category = "Category"

    private var prefix: String {
        switch self {
        case .all, .identifier: "all"
        case .title: "ti"
        case .author: "au"
        case .abstract: "abs"
        case .category: "cat"
        }
    }

    public var prompt: String {
        switch self {
        case .all: "Title, author, abstract or arXiv ID"
        case .title: "Words from a paper title"
        case .author: "Full name or surname"
        case .abstract: "Words from the abstract"
        case .identifier: "Paste an arXiv identifier or link"
        case .category: "e.g. hep-ph"
        }
    }

    func parameters(for input: String) throws -> [URLQueryItem] {
        let query = collapse(input)
        guard !query.isEmpty else { throw MonitorError.emptyTitle }
        if self == .all || self == .identifier {
            if let id = ArxivID(query) { return [URLQueryItem(name: "id_list", value: id.value)] }
            if self == .identifier { throw MonitorError.invalid("Enter a valid arXiv identifier or abstract or PDF link.") }
        }
        let delimiters = #"["\\:()\[\]{}+]"#
        let quotedOrWord = groups(#""([^"]+)"|([^\s"]+)"#, query)
        func clean(_ text: String) -> String {
            collapse(text.replacingOccurrences(of: delimiters, with: " ", options: .regularExpression))
        }

        let expression: String
        switch self {
        case .author:
            var name = clean(query)
            let comma = name.split(separator: ",", maxSplits: 1).map { collapse(String($0)) }
            if comma.count == 2 { name = comma.reversed().joined(separator: " ") }
            guard !name.isEmpty else { throw MonitorError.emptyTitle }
            let nameWords = name.split(separator: " ")
            let fullName = "au:\"\(name)\""
            if let given = nameWords.first, let family = nameWords.last, nameWords.count == 2, given.count > 1 {
                expression = "(\(fullName) OR au:\"\(given.prefix(1)) \(family)\")"
            } else {
                expression = fullName
            }
        case .category:
            guard ArxivCategory.isValid(query) else {
                throw MonitorError.invalid("Enter one arXiv category, such as astro-ph.CO.")
            }
            expression = "cat:\(query)"
        default:
            let terms = quotedOrWord.compactMap { match -> String? in
                let term = clean(match[1].isEmpty ? match[2] : match[1])
                return term.isEmpty ? nil : "\(prefix):\"\(term)\""
            }
            guard !terms.isEmpty else { throw MonitorError.emptyTitle }
            expression = terms.joined(separator: " AND ")
        }
        return [URLQueryItem(name: "search_query", value: expression),
                URLQueryItem(name: "sortBy", value: "relevance")]
    }
}
