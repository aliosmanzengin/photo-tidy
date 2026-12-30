import Foundation

enum Importance: String, Codable {
    case important, unsure
    case notNeeded = "not_needed"

    /// Higher wins when two entries describe the same file.
    var caution: Int { self == .important ? 2 : self == .unsure ? 1 : 0 }
}

/// One file that was copied to the PC and labelled there.
struct ListItem: Codable, Equatable {
    let name: String
    let size: Int64
    let type: String
    let importance: Importance
}

struct PhotoList: Codable {
    let version: Int
    let items: [ListItem]
}

/// Finds the label for a photo. A photo matches only if both its file name and
/// its exact size in bytes equal those of the copy on the PC.
struct Matcher {
    private var byName: [String: [ListItem]] = [:]

    init(_ items: [ListItem]) {
        for item in items { byName[item.name.uppercased(), default: []].append(item) }
    }

    func knows(name: String) -> Bool { byName[name.uppercased()] != nil }

    func match(name: String, size: Int64) -> ListItem? {
        guard size > 0 else { return nil }
        return byName[name.uppercased()]?
            .filter { $0.size == size }
            .max { $0.importance.caution < $1.importance.caution }
    }
}

enum Albums {
    static let folder = "Photo Tidy"
    static let important = "Important"
    static let unsure = "Unsure"
    static let notNeeded = "Not needed"

    static let types: [String: String] = [
        "chat": "Chats", "ticket_or_booking": "Tickets and bookings",
        "receipt_or_payment": "Receipts and payments", "document_or_form": "Documents",
        "code_or_login": "Codes and logins", "map_or_address": "Maps and addresses",
        "shopping": "Shopping", "work_or_study": "Work and study",
        "news_or_article": "Articles", "social_media": "Social media",
        "meme_or_joke": "Memes and jokes", "crypto_or_finance": "Crypto and finance",
        "recipe_or_food": "Recipes", "fitness_or_health_stats": "Fitness",
        "language_learning": "Language learning",
    ]

    /// Memes have their own album and are never offered for deletion.
    static func isJunk(_ item: ListItem) -> Bool { item.importance == .notNeeded && item.type != "meme_or_joke" }

    /// Album names for one photo. Type albums hold only photos worth keeping.
    static func names(for item: ListItem, kept: Bool) -> [String] {
        if item.type == "meme_or_joke" && item.importance == .notNeeded { return [types[item.type]!] }
        if isJunk(item) && !kept { return [notNeeded] }
        let main = item.importance == .unsure && !kept ? unsure : important
        return [main] + (types[item.type].map { [$0] } ?? [])
    }
}
