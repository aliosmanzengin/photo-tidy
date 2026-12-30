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

    /// Why this photo can't be deleted here, or nil if it can. A burst counts as
    /// protected, because its other shots can't be compared with the PC.
    var whyNot: String? {
        asset.isFavorite ? "favourite" : edited ? "edited" : asset.representsBurst ? "burst" : onPC ? nil : "not on PC"
    }
    var canDelete: Bool { whyNot == nil }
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

    private let store = UserDefaults.standard

    init() {
        kept = Set(store.stringArray(forKey: "keptPhotos") ?? [])
        marked = Set(store.stringArray(forKey: "markedPhotos") ?? [])
        freed = Int64(store.integer(forKey: "freedBytes"))
    }

    var labelled: [Photo] { photos.filter { $0.label != nil } }
    var notNeeded: [Photo] { photos.filter { $0.label.map(Albums.isJunk) ?? false } }
    var junkToDelete: [Photo] { notNeeded.filter { !kept.contains($0.id) && $0.canDelete } }
    var markedToDelete: [Photo] { photos.filter { marked.contains($0.id) && $0.canDelete } }
    var toSwipe: [Photo] {
        photos.filter { $0.label?.importance == .unsure && !kept.contains($0.id) && !marked.contains($0.id) }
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
        if kept.remove(id) == nil { kept.insert(id) }
        save()
    }

    func setMark(_ photo: Photo, _ on: Bool) {
        if on && photo.canDelete { marked.insert(photo.id) } else { marked.remove(photo.id) }
        save()
    }

    func swipe(_ photo: Photo, keep: Bool) {
        if keep || !photo.canDelete { kept.insert(photo.id) } else { marked.insert(photo.id) }
        save()
    }

    func undoSwipe(_ photo: Photo) {
        kept.remove(photo.id)
        marked.remove(photo.id)
        save()
    }

    // MARK: Load the list and read the library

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
            let list = try JSONDecoder().decode(PhotoList.self, from: Data(contentsOf: url))
            guard list.version == 2 else {
                status = "This list is for another version of the app."
                return
            }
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
                // The name in the camera folder is the one that the PC sees over the cable.
                let folderName = asset.responds(to: Selector(("filename"))) ? asset.value(forKey: "filename") as? String : nil
                let names = [folderName, original.originalFilename].compactMap { $0 }
                // A Live Photo's clip and a RAW file must have a copy too.
                let partsCopied = resources.filter { $0.type == .pairedVideo || $0.type == .alternatePhoto }.allSatisfy { part in
                    let ending = (part.originalFilename as NSString).pathExtension
                    let partNames = [part.originalFilename] + names.map { ($0 as NSString).deletingPathExtension + "." + ending }
                    let partSize = Self.size(of: part)
                    return partNames.contains { copies.has(name: $0, size: partSize) }
                }
                result.append(Photo(
                    id: asset.localIdentifier, asset: asset, date: asset.creationDate ?? .distantPast, size: size,
                    label: names.compactMap { matcher.match(name: $0, size: size) }
                        .max { $0.importance.caution < $1.importance.caution },
                    onPC: partsCopied && names.contains { copies.has(name: $0, size: size) },
                    edited: resources.contains { $0.type == .adjustmentData }))
            }
        }
        return result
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
            for photo in photos {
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

    private func tidyFolder() async throws -> PHCollectionList {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", Albums.folder)
        if let folder = PHCollectionList.fetchCollectionLists(with: .folder, subtype: .regularFolder, options: options).firstObject {
            return folder
        }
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

    // MARK: Delete

    /// Looks at each photo again, because it may have been edited or made a favourite since the scan.
    private static func stillDeletable(_ approved: [Photo]) -> [Photo] {
        let candidates = approved.filter(\.canDelete)
        var safe = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: candidates.map(\.id), options: nil).enumerateObjects { asset, _, _ in
            let edited = PHAssetResource.assetResources(for: asset).contains { $0.type == .adjustmentData }
            if !asset.isFavorite && !asset.representsBurst && !edited { safe.insert(asset.localIdentifier) }
        }
        return candidates.filter { safe.contains($0.id) }
    }

    /// The only place that deletes. It is called from a Delete button, iOS asks
    /// again, and the photos go to Recently Deleted.
    func delete(_ approved: [Photo]) async {
        let chosen = Self.stillDeletable(approved)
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
