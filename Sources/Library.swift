import Photos
import SwiftUI

struct Found: Identifiable {
    let asset: PHAsset
    let item: ListItem
    var id: String { asset.localIdentifier }
}

@MainActor
final class Library: ObservableObject {
    @Published var status = "Load the list from your PC to start."
    @Published var busy = false
    @Published var found: [Found] = []
    @Published private(set) var kept: Set<String>

    private let keptKey = "keptPhotos"

    init() { kept = Set(UserDefaults.standard.stringArray(forKey: keptKey) ?? []) }

    var notNeeded: [Found] { found.filter { $0.item.importance == .notNeeded } }
    var toDelete: [Found] { notNeeded.filter { !kept.contains($0.id) && !$0.asset.isFavorite } }

    func toggleKeep(_ id: String) {
        if kept.remove(id) == nil { kept.insert(id) }
        UserDefaults.standard.set(Array(kept), forKey: keptKey)
    }

    // MARK: Load the list and find its photos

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
            guard list.version == 1 else {
                status = "This list is for another version of the app."
                return
            }
            status = "Looking for \(list.items.count) photos…"
            found = await Task.detached(priority: .userInitiated) { Self.find(list.items) }.value
            status = "Found \(found.count) of \(list.items.count) photos on this iPhone. "
                + "The others were deleted or changed, and are left alone."
        } catch {
            status = "The list could not be read: \(error.localizedDescription)"
        }
    }

    nonisolated private static func find(_ items: [ListItem]) -> [Found] {
        let matcher = Matcher(items)
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.includeAssetSourceTypes = .typeUserLibrary
        var result: [Found] = []
        PHAsset.fetchAssets(with: .image, options: options).enumerateObjects { asset, _, _ in
            guard let item = label(for: asset, matcher) else { return }
            result.append(Found(asset: asset, item: item))
        }
        return result
    }

    /// The label, only if name and exact size equal the copy on the PC and the photo was not edited.
    nonisolated private static func label(for asset: PHAsset, _ matcher: Matcher) -> ListItem? {
        // The name in the camera folder, which is the name that the PC sees over the cable.
        let folderName = asset.responds(to: Selector(("filename"))) ? asset.value(forKey: "filename") as? String : nil
        if let folderName, !matcher.knows(name: folderName) { return nil }
        let resources = PHAssetResource.assetResources(for: asset)
        guard !resources.contains(where: { $0.type == .adjustmentData }),
              let original = resources.first(where: { $0.type == .photo }),
              original.responds(to: Selector(("fileSize"))),
              let size = original.value(forKey: "fileSize") as? NSNumber else { return nil }
        return matcher.match(name: folderName ?? original.originalFilename, size: size.int64Value)
    }

    // MARK: Albums

    /// Fills the albums inside the "Photo Tidy" folder. Albums elsewhere are never changed.
    func makeAlbums() async {
        busy = true
        defer { busy = false }
        do {
            let folder = try await tidyFolder()
            var wanted: [String: [PHAsset]] = [:]
            for f in found {
                for name in Albums.names(for: f.item, kept: kept.contains(f.id)) { wanted[name, default: []].append(f.asset) }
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
            // A photo marked Keep leaves the "Not needed" album. It stays in the library.
            let junk = try await album(Albums.notNeeded, in: folder)
            let moved = found.filter { kept.contains($0.id) && $0.item.importance == .notNeeded }.map(\.asset)
            if !moved.isEmpty {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCollectionChangeRequest(for: junk)?.removeAssets(moved as NSArray)
                }
            }
            status = "Albums are ready. In Photos, open the folder “\(Albums.folder)”."
        } catch {
            status = "The albums were not finished: \(error.localizedDescription). You can tap again."
        }
    }

    private static func ids(in album: PHAssetCollection) -> Set<String> {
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

    /// Called only from the Delete button. iOS shows its own confirmation, and
    /// the photos go to Recently Deleted.
    func delete(_ approved: [Found]) async {
        busy = true
        defer { busy = false }
        let allowed = Set(toDelete.map(\.id))
        let assets = approved.filter { allowed.contains($0.id) }.map(\.asset)
        guard !assets.isEmpty else { return }
        do {
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.deleteAssets(assets as NSArray) }
            let gone = Set(assets.map(\.localIdentifier))
            found.removeAll { gone.contains($0.id) }
            status = "Moved \(gone.count) photos to Recently Deleted. Space comes back when you empty it."
        } catch {
            status = "Nothing was deleted."
        }
    }
}
