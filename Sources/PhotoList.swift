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

/// Every file that has a checked copy on the PC, labelled or not.
struct CopiedFile: Codable, Equatable {
    let name: String
    let size: Int64
}

struct PhotoList: Codable {
    let version: Int
    let items: [ListItem]
    let copied: [CopiedFile]
}

/// Answers whether the PC has a copy with the same name and exact size.
struct Copies {
    private var keys = Set<String>()
    init(_ files: [CopiedFile]) { for f in files { keys.insert(Self.key(f.name, f.size)) } }
    private static func key(_ name: String, _ size: Int64) -> String { "\(name.uppercased())|\(size)" }
    func has(name: String, size: Int64) -> Bool { size > 0 && keys.contains(Self.key(name, size)) }
}

/// Splits photos, given in order of time, into runs of look-alikes.
enum Similar {
    /// With `toFirst`, each photo must also be close to the first of its group. That
    /// stops a long series from joining shots that no longer look alike.
    static func groups<T>(_ sorted: [T], toFirst: Bool = false, close: (T, T) -> Bool) -> [[T]] {
        var result: [[T]] = [], run: [T] = []
        for x in sorted {
            if let first = run.first, let last = run.last, !close(last, x) || (toFirst && !close(first, x)) {
                if run.count > 1 { result.append(run) }
                run = []
            }
            run.append(x)
        }
        if run.count > 1 { result.append(run) }
        return result
    }
}

/// Finds the label for a photo. A photo matches only if both its file name and
/// its exact size in bytes equal those of the copy on the PC.
struct Matcher {
    private var byName: [String: [ListItem]] = [:]

    init(_ items: [ListItem]) {
        for item in items { byName[item.name.uppercased(), default: []].append(item) }
    }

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
        "people": "People", "pet_or_animal": "Pets and animals",
        "travel_or_place": "Travel and places", "nature": "Nature", "vehicle": "Cars and vehicles",
        "event_or_concert": "Events and concerts",
    ]

    /// These are never offered for deletion, whatever the list says.
    static let neverJunk: Set = ["meme_or_joke", "people", "document_or_form", "receipt_or_payment"]

    static func isJunk(_ item: ListItem) -> Bool { item.importance == .notNeeded && !neverJunk.contains(item.type) }

    /// Album names for one photo. Type albums hold only photos worth keeping.
    static func names(for item: ListItem, kept: Bool) -> [String] {
        if item.importance == .notNeeded, neverJunk.contains(item.type), let album = types[item.type] { return [album] }
        if isJunk(item) && !kept { return [notNeeded] }
        let main = item.importance == .unsure && !kept ? unsure : important
        return [main] + (types[item.type].map { [$0] } ?? [])
    }
}
