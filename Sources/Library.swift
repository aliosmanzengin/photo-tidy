import LocalAuthentication
import Photos
import SwiftUI

/// One photo or video on this iPhone, with what the PC knows about it.
struct Photo: Identifiable {
    let id: String
    let asset: PHAsset
    let date: Date
    let size: Int64
    let label: ListItem?
    let onPC: Bool
    let edited: Bool
    /// The edited version has a copy on the PC as well, not only the original.
    let editOnPC: Bool

    /// Why this photo can't be deleted here, or nil if it can. A burst counts as
    /// protected, because its other shots can't be compared with the PC.
    var whyNot: String? {
        asset.isFavorite ? "favourite" : edited && !editOnPC ? "edited" : asset.representsBurst ? "burst" : onPC ? nil : "not on PC"
    }
    var canDelete: Bool { whyNot == nil }
    var isPrivate: Bool { label?.secret == true }
}

/// What an album screen shows.
enum Source: Hashable {
    case all, secret
    case tidy(String)
    case phone(id: String)
}

struct AlbumRow: Identifiable {
    let source: Source
    let title: String
    let count: Int
    var id: Source { source }
}

extension Collection where Element == Photo {
    var bytes: Int64 { reduce(0) { $0 + $1.size } }
}

func fileSize(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

@MainActor
final class Library: ObservableObject {
    @Published var status = "Load the list from your PC to start."
    @Published var busy = false
    @Published var photos: [Photo] = []
    /// Kept photos of "Not needed", and photos that were swiped to keep.
    @Published private(set) var kept: Set<String>
    /// Photos that the person marked for deletion. Nothing is deleted until Delete is tapped.
    @Published private(set) var marked: Set<String>
    @Published private(set) var freed: Int64
    /// The Private part is open. It closes when the app goes to the background or back to the first screen.
    @Published var unlocked = false
    @Published private(set) var lockNote = "Use Face ID or your passcode to open it."

    private let store = UserDefaults.standard
    private var copies = Copies([])

    init() {
        kept = Set(store.stringArray(forKey: "keptPhotos") ?? [])
        marked = Set(store.stringArray(forKey: "markedPhotos") ?? [])
        freed = Int64(store.integer(forKey: "freedBytes"))
    }

    /// Every screen except Private uses this, so private photos never show up elsewhere.
    var visible: [Photo] { photos.filter { !$0.isPrivate } }
    var labelled: [Photo] { photos.filter { $0.label != nil } }
    var notNeeded: [Photo] { visible.filter { $0.label.map(Albums.isJunk) ?? false } }
    var junkToDelete: [Photo] { notNeeded.filter { !kept.contains($0.id) && $0.canDelete } }
    func markedToDelete(secret: Bool = false) -> [Photo] {
        photos.filter { $0.isPrivate == secret && marked.contains($0.id) && $0.canDelete }
    }
    var toSwipe: [Photo] {
        visible.filter { $0.label?.importance == .unsure && !kept.contains($0.id) && !marked.contains($0.id) }
    }
    var freeSpace: Int64 {
        let values = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    private func save() {
        store.set(Array(kept), forKey: "keptPhotos")
        store.set(Array(marked), forKey: "markedPhotos")
        store.set(Int(freed), forKey: "freedBytes")
    }

    func toggleKeep(_ id: String) {
        if kept.remove(id) == nil {
            kept.insert(id)
            marked.remove(id)
        }
        save()
    }

    func setMark(_ photo: Photo, _ on: Bool) {
        if on && photo.canDelete { marked.insert(photo.id) } else { marked.remove(photo.id) }
        save()
    }

    func swipe(_ photo: Photo, keep: Bool) {
        if keep || !photo.canDelete {
            kept.insert(photo.id)
            marked.remove(photo.id)
        } else {
            marked.insert(photo.id)
            kept.remove(photo.id)
        }
        save()
    }

    func isDecided(_ photo: Photo) -> Bool { kept.contains(photo.id) || marked.contains(photo.id) }

    /// Puts a photo back to how it was before the swipe.
    func undoSwipe(_ photo: Photo, wasKept: Bool, wasMarked: Bool) {
        if wasKept { kept.insert(photo.id) } else { kept.remove(photo.id) }
        if wasMarked { marked.insert(photo.id) } else { marked.remove(photo.id) }
        save()
    }

    // MARK: Albums inside the app

    func photos(in source: Source) -> [Photo] {
        switch source {
        case .all: return visible
        case .secret: return photos.filter(\.isPrivate)
        case .tidy(let name):
            return visible.filter { photo in
                photo.label.map { Albums.names(for: $0, kept: kept.contains(photo.id)).contains(name) } ?? false
            }
        case .phone(let id):
            guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject else { return [] }
            let inside = Self.ids(in: album)
            return visible.filter { inside.contains($0.id) }
        }
    }

    /// The albums that come from the PC's list.
    func tidyAlbums() -> [AlbumRow] {
        var counts: [String: Int] = [:]
        for photo in visible {
            guard let label = photo.label else { continue }
            for name in Albums.names(for: label, kept: kept.contains(photo.id)) { counts[name, default: 0] += 1 }
        }
        return counts.sorted { Albums.order($0.key, $1.key) }.map { AlbumRow(source: .tidy($0.key), title: $0.key, count: $0.value) }
    }

    /// The person's own albums, such as WhatsApp. Albums that this app made are left out.
    func phoneAlbums() -> [AlbumRow] {
        let here = Set(visible.map(\.id))
        var ours = Set<String>(), rows: [AlbumRow] = []
        if let folder = findFolder() {
            PHCollection.fetchCollections(in: folder, options: nil).enumerateObjects { c, _, _ in ours.insert(c.localIdentifier) }
        }
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: nil).enumerateObjects { album, _, _ in
            guard !ours.contains(album.localIdentifier) else { return }
            let count = Self.ids(in: album).intersection(here).count
            if count > 0 { rows.append(AlbumRow(source: .phone(id: album.localIdentifier), title: album.localizedTitle ?? "Album", count: count)) }
        }
        return rows.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    // MARK: Load the list and read the library

    /// The last list is kept inside the app, readable only while the iPhone is unlocked.
    private static let saved = URL.applicationSupportDirectory.appendingPathComponent("list.json")

    /// Opens the last list again when the app starts.
    func restore() async {
        guard photos.isEmpty, !busy, PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized,
              FileManager.default.fileExists(atPath: Self.saved.path) else { return }
        await load(Self.saved)
    }

    func load(_ url: URL) async {
        busy = true
        defer { busy = false }
        guard await PHPhotoLibrary.requestAuthorization(for: .readWrite) == .authorized else {
            status = "Photo Tidy needs Full Access: Settings → Apps → Photo Tidy → Photos → Full Access."
            return
        }
        do {
            let opened = url.startAccessingSecurityScopedResource()
            defer { if opened { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            let list = try JSONDecoder().decode(PhotoList.self, from: data)
            guard (2...3).contains(list.version) else {
                status = "This list is for another version of the app."
                return
            }
            if url != Self.saved {
                try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
                try? data.write(to: Self.saved, options: [.atomic, .completeFileProtection])
            }
            copies = Copies(list.copied)
            status = "Reading your photos… this can take a minute."
            photos = await Task.detached(priority: .userInitiated) { Self.scan(list) }.value
            let onPC = photos.filter(\.onPC).count
            let unread = photos.filter { $0.size == 0 }.count
            status = "\(photos.count) photos and videos. \(onPC) have a copy on the PC. "
                + "Found \(labelled.count) of the \(list.items.count) sorted ones."
                + (unread > 0 ? " The size of \(unread) could not be read." : "")
        } catch {
            status = "The list could not be read: \(error.localizedDescription)"
        }
    }

    nonisolated private static func scan(_ list: PhotoList) -> [Photo] {
        let matcher = Matcher(list.items), copies = Copies(list.copied)
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.includeAssetSourceTypes = .typeUserLibrary
        var result: [Photo] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            autoreleasepool {
                let resources = PHAssetResource.assetResources(for: asset)
                guard let original = resources.first(where: { $0.type == .photo || $0.type == .video }) else { return }
                let size = Self.size(of: original)
                let names = Self.names(of: asset, original)
                // A Live Photo's clip and a RAW file must have a copy too.
                let partsCopied = resources.filter { $0.type == .pairedVideo || $0.type == .alternatePhoto }.allSatisfy { part in
                    let ending = (part.originalFilename as NSString).pathExtension
                    let partNames = [part.originalFilename] + names.map { ($0 as NSString).deletingPathExtension + "." + ending }
                    let partSize = Self.size(of: part)
                    return partNames.contains { copies.has(name: $0, size: partSize) }
                }
                result.append(Photo(
                    id: asset.localIdentifier, asset: asset, date: asset.creationDate ?? .distantPast, size: size,
                    label: Matcher.careful(names.compactMap { matcher.match(name: $0, size: size) }),
                    onPC: partsCopied && names.contains { copies.has(name: $0, size: size) },
                    edited: resources.contains { $0.type == .adjustmentData },
                    editOnPC: Self.editIsCopied(resources, names, copies)))
            }
        }
        return result
    }

    /// True if every edited part (picture, video, or the clip of a Live Photo) has an exact copy.
    nonisolated private static func editIsCopied(_ resources: [PHAssetResource], _ names: [String], _ copies: Copies) -> Bool {
        let parts = resources.filter { [.fullSizePhoto, .fullSizeVideo, .fullSizePairedVideo].contains($0.type) }
        return !parts.isEmpty && parts.allSatisfy { part in
            let size = Self.size(of: part)
            return names.contains { copies.hasEdit(of: $0, size: size) }
        }
    }

    nonisolated private static func names(of asset: PHAsset, _ original: PHAssetResource) -> [String] {
        // The name in the camera folder is the one that the PC sees over the cable.
        let folderName = asset.responds(to: Selector(("filename"))) ? asset.value(forKey: "filename") as? String : nil
        return [folderName, original.originalFilename].compactMap { $0 }
    }

    nonisolated static func size(of resource: PHAssetResource) -> Int64 {
        guard resource.responds(to: Selector(("fileSize"))) else { return 0 }
        return (resource.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
    }

    // MARK: Albums

    /// Fills the albums inside the "Photo Tidy" folder. Albums elsewhere are never changed.
    func makeAlbums() async {
        busy = true
        defer { busy = false }
        do {
            let folder = try await tidyFolder()
            var wanted: [String: [PHAsset]] = [:]
            for photo in visible {
                guard let label = photo.label else { continue }
                for name in Albums.names(for: label, kept: kept.contains(photo.id)) { wanted[name, default: []].append(photo.asset) }
            }
            for (name, assets) in wanted.sorted(by: { $0.key < $1.key }) {
                status = "Filling “\(name)”…"
                let album = try await self.album(name, in: folder)
                let already = Self.ids(in: album)
                let new = assets.filter { !already.contains($0.localIdentifier) }
                if new.isEmpty { continue }
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCollectionChangeRequest(for: album)?.addAssets(new as NSArray)
                }
            }
            // A photo marked Keep leaves these two albums. It stays in the library.
            for name in [Albums.notNeeded, Albums.unsure] {
                let album = try await self.album(name, in: folder)
                let inside = Self.ids(in: album)
                let moved = photos.filter { kept.contains($0.id) && inside.contains($0.id) }.map(\.asset)
                if moved.isEmpty { continue }
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCollectionChangeRequest(for: album)?.removeAssets(moved as NSArray)
                }
            }
            // Private photos are in none of these albums, also if an older list put them there.
            let secret = photos.filter(\.isPrivate)
            if !secret.isEmpty {
                var albums: [PHAssetCollection] = []
                PHCollection.fetchCollections(in: folder, options: nil).enumerateObjects { c, _, _ in
                    if let a = c as? PHAssetCollection { albums.append(a) }
                }
                for album in albums {
                    let inside = Self.ids(in: album)
                    let moved = secret.filter { inside.contains($0.id) }.map(\.asset)
                    if moved.isEmpty { continue }
                    try await PHPhotoLibrary.shared().performChanges {
                        PHAssetCollectionChangeRequest(for: album)?.removeAssets(moved as NSArray)
                    }
                }
            }
            status = "Albums are ready. In Photos, open the folder “\(Albums.folder)”."
        } catch {
            status = "The albums were not finished: \(error.localizedDescription). You can tap again."
        }
    }

    static func ids(in album: PHAssetCollection) -> Set<String> {
        var ids = Set<String>()
        PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { a, _, _ in ids.insert(a.localIdentifier) }
        return ids
    }

    private func findFolder() -> PHCollectionList? {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", Albums.folder)
        return PHCollectionList.fetchCollectionLists(with: .folder, subtype: .regularFolder, options: options).firstObject
    }

    private func tidyFolder() async throws -> PHCollectionList {
        if let folder = findFolder() { return folder }
        var id = ""
        try await PHPhotoLibrary.shared().performChanges {
            id = PHCollectionListChangeRequest.creationRequestForCollectionList(withTitle: Albums.folder)
                .placeholderForCreatedCollectionList.localIdentifier
        }
        guard let folder = PHCollectionList.fetchCollectionLists(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw CocoaError(.featureUnsupported)
        }
        return folder
    }

    private func album(_ name: String, in folder: PHCollectionList) async throws -> PHAssetCollection {
        var match: PHAssetCollection?
        PHCollection.fetchCollections(in: folder, options: nil).enumerateObjects { c, _, stop in
            if c.localizedTitle == name, let a = c as? PHAssetCollection { match = a; stop.pointee = true }
        }
        if let match { return match }
        var id = ""
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
            let placeholder = request.placeholderForCreatedAssetCollection
            id = placeholder.localIdentifier
            PHCollectionListChangeRequest(for: folder)?.addChildCollections([placeholder] as NSArray)
        }
        guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw CocoaError(.featureUnsupported)
        }
        return album
    }

    // MARK: Private

    /// Asks for Face ID, or for the passcode if Face ID fails.
    func unlock() async {
        let context = LAContext()
        do {
            unlocked = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Open the Private photos")
            lockNote = "Use Face ID or your passcode to open it."
        } catch {
            unlocked = false
            lockNote = "It stayed closed: \(error.localizedDescription)"
        }
    }

    /// Moves photos to the iPhone's own Hidden album. Nothing is deleted, and it can be undone in Photos.
    func hide(_ chosen: [Photo]) async {
        busy = true
        defer { busy = false }
        do {
            let assets = chosen.map(\.asset)
            try await PHPhotoLibrary.shared().performChanges {
                for asset in assets { PHAssetChangeRequest(for: asset).isHidden = true }
            }
            let gone = Set(chosen.map(\.id))
            photos.removeAll { gone.contains($0.id) }
            marked.subtract(gone)
            save()
            status = "Moved \(gone.count) items to the Hidden album in Photos."
        } catch {
            status = "Nothing was hidden: \(error.localizedDescription)"
        }
    }

    // MARK: Delete

    /// Looks at each photo again, because it may have been edited or made a favourite since the scan.
    private static func stillDeletable(_ approved: [Photo], _ copies: Copies) -> [Photo] {
        let candidates = approved.filter(\.canDelete)
        var safe = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: candidates.map(\.id), options: nil).enumerateObjects { asset, _, _ in
            let resources = PHAssetResource.assetResources(for: asset)
            guard let original = resources.first(where: { $0.type == .photo || $0.type == .video }) else { return }
            let edited = resources.contains { $0.type == .adjustmentData }
            let covered = !edited || editIsCopied(resources, names(of: asset, original), copies)
            if !asset.isFavorite && !asset.representsBurst && covered { safe.insert(asset.localIdentifier) }
        }
        return candidates.filter { safe.contains($0.id) }
    }

    /// The only place that deletes. It is called from a Delete button, iOS asks
    /// again, and the photos go to Recently Deleted.
    func delete(_ approved: [Photo]) async {
        let chosen = Self.stillDeletable(approved, copies)
        guard !chosen.isEmpty else {
            status = "Nothing was deleted. These photos changed since the list was loaded, so load it again."
            return
        }
        busy = true
        defer { busy = false }
        do {
            let assets = chosen.map(\.asset)
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(assets as NSArray) }
            let gone = Set(chosen.map(\.id))
            photos.removeAll { gone.contains($0.id) }
            marked.subtract(gone)
            freed += chosen.bytes
            save()
            status = "Moved \(gone.count) items (\(fileSize(chosen.bytes))) to Recently Deleted. The space comes back when you empty it."
        } catch {
            status = "Nothing was deleted."
        }
    }
}
