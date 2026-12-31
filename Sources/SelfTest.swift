#if DEBUG
import Photos
import UIKit

/// Test code for the simulator. It is not part of the version for the iPhone.
/// It adds made-up pictures, writes a list as the PC would, and checks the results.
@MainActor
enum SelfTest {
    private struct Fake { let name: String; let type: String; let importance: Importance?; let onPC: Bool; let wrongSize: Bool; var secret = false }

    private static let fakes = [
        Fake(name: "FAKE_1.PNG", type: "document_or_form", importance: .important, onPC: true, wrongSize: false),
        Fake(name: "FAKE_2.PNG", type: "social_media", importance: .notNeeded, onPC: true, wrongSize: false),
        Fake(name: "FAKE_3.PNG", type: "shopping", importance: .notNeeded, onPC: true, wrongSize: false),
        Fake(name: "FAKE_4.PNG", type: "chat", importance: .unsure, onPC: true, wrongSize: false),
        Fake(name: "FAKE_5.PNG", type: "meme_or_joke", importance: .notNeeded, onPC: true, wrongSize: false),
        Fake(name: "FAKE_6.PNG", type: "social_media", importance: .notNeeded, onPC: true, wrongSize: true),
        Fake(name: "FAKE_7.PNG", type: "", importance: nil, onPC: false, wrongSize: false),
        Fake(name: "FAKE_8.PNG", type: "", importance: nil, onPC: true, wrongSize: false),
        Fake(name: "FAKE_9.PNG", type: "", importance: nil, onPC: true, wrongSize: false),
        Fake(name: "FAKE_10.PNG", type: "people", importance: .notNeeded, onPC: true, wrongSize: false),
        Fake(name: "FAKE_11.PNG", type: "shopping", importance: .notNeeded, onPC: true, wrongSize: false),
        Fake(name: "FAKE_12.PNG", type: "chat", importance: .unsure, onPC: true, wrongSize: false, secret: true),
    ]

    private static var started = false

    static func run(_ library: Library) async {
        // The home screen calls this again each time that it comes back.
        if started { return }
        started = true
        var failed: [String] = []
        var similar = "not run"
        func check(_ ok: Bool, _ what: String) {
            print("SELFTEST \(ok ? "ok" : "FAIL") \(what)")
            if !ok { failed.append(what) }
        }
        do {
            var ids: [String] = []
            for (i, fake) in fakes.enumerated() {
                var id = ""
                let data = picture(i).pngData()!
                // 8 and 9 are look-alikes, taken five seconds apart. The others are an hour apart.
                let time = i == 8 ? 7 * 3600.0 + 5 : Double(i) * 3600
                try await PHPhotoLibrary.shared().performChanges {
                    let request = PHAssetCreationRequest.forAsset()
                    let options = PHAssetResourceCreationOptions()
                    options.originalFilename = fake.name
                    request.addResource(with: .photo, data: data, options: options)
                    request.creationDate = Date(timeIntervalSince1970: 1_700_000_000 + time)
                    request.isFavorite = fake.name == "FAKE_11.PNG"
                    id = request.placeholderForCreatedAsset!.localIdentifier
                }
                ids.append(id)
            }

            var items: [ListItem] = [], copied: [CopiedFile] = []
            for (i, fake) in fakes.enumerated() {
                let asset = PHAsset.fetchAssets(withLocalIdentifiers: [ids[i]], options: nil).firstObject!
                let resource = PHAssetResource.assetResources(for: asset).first { $0.type == .photo }!
                let real = Library.size(of: resource)
                check(real == Int64(picture(i).pngData()!.count), "\(fake.name) size is read exactly (\(real))")
                let folderName = asset.responds(to: Selector(("filename"))) ? asset.value(forKey: "filename") as? String : nil
                check(folderName != nil, "\(fake.name) camera folder name is \(folderName ?? "missing")")
                // Even ones use the camera folder name, as the PC sees it. Odd ones use the original name.
                let name = i % 2 == 0 ? folderName ?? fake.name : fake.name
                let size = real + (fake.wrongSize ? 1 : 0)
                if fake.onPC { copied.append(CopiedFile(name: name, size: size)) }
                if let importance = fake.importance { items.append(ListItem(name: name, size: size, type: fake.type, importance: importance, about: fake.secret ? "private" : "Made-up picture number \(i + 1)", secret: fake.secret)) }
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("list.json")
            try JSONEncoder().encode(PhotoList(version: 3, items: items, copied: copied)).write(to: url)
            await library.load(url)
            print("SELFTEST status \(library.status)")

            func photo(_ n: Int) -> Photo? { library.photos.first { $0.id == ids[n - 1] } }
            check(library.photos.count >= fakes.count, "all photos are read")
            check(photo(1)?.label?.importance == .important, "the document is important")
            check(photo(6)?.label == nil && photo(6)?.canDelete == false, "another size has no label and is protected")
            check(photo(7)?.canDelete == false, "a photo without a copy is protected")
            check(photo(8)?.canDelete == true, "a copied photo can be deleted")
            check(photo(11)?.canDelete == false, "a favourite is protected")
            check(library.photos.filter { !ids.contains($0.id) }.allSatisfy { !$0.canDelete }, "other photos on the phone are protected")
            check(Set(library.junkToDelete.map(\.id)) == [ids[1], ids[2]], "only the two junk photos are offered for deletion")
            check(library.toSwipe.map(\.id) == [ids[3]], "one photo to swipe")

            check(photo(12)?.isPrivate == true && !library.visible.contains { $0.id == ids[11] }, "the private photo is left out")
            check(library.photos(in: .secret).map(\.id) == [ids[11]], "the private photo is in Private")
            check(library.photos(in: .tidy("Documents")).map(\.id) == [ids[0]] && library.photos(in: .tidy("Chats")).map(\.id) == [ids[3]], "albums in the app")
            check(library.tidyAlbums().prefix(3).map(\.title) == ["Important", "Unsure", "Not needed"], "albums in the app are in order")
            check(photo(4)?.label?.about == "Made-up picture number 4", "the description is there")
            check(!library.unlocked, "Private starts locked")

            await library.makeAlbums()
            check(library.status.hasPrefix("Albums are ready"), "albums: \(library.status)")
            await library.makeAlbums()
            let albums = contents()
            print("SELFTEST albums \(albums.mapValues(\.count))")
            check(albums["Important"] == [ids[0]], "Important")
            check(albums["Documents"] == [ids[0]], "Documents")
            // Sorted, so a photo that was added twice would show up as a difference.
            check(albums["Not needed"]?.sorted() == [ids[1], ids[2], ids[10]].sorted(), "Not needed holds its three photos once (\(albums["Not needed"]?.count ?? 0))")
            check(albums["Unsure"] == [ids[3]] && albums["Chats"] == [ids[3]], "Unsure and Chats")
            check(albums["Memes and jokes"] == [ids[4]] && albums["People"] == [ids[9]], "Memes and People")

            check(!albums.values.joined().contains(ids[11]), "the private photo is in no album")
            check(!library.phoneAlbums().contains { $0.title == "Documents" }, "our own albums are not listed twice")
            library.swipe(photo(4)!, keep: false)
            check(library.markedToDelete().map(\.id) == [ids[3]], "swiping left marks")
            library.undoSwipe(photo(4)!, wasKept: false, wasMarked: false)
            check(library.markedToDelete().isEmpty && library.toSwipe.map(\.id) == [ids[3]], "undo takes the mark away")
            library.setMark(photo(12)!, true)
            check(library.markedToDelete().isEmpty && library.markedToDelete(secret: true).map(\.id) == [ids[11]], "private marks stay in Private")
            library.setMark(photo(12)!, false)

            library.toggleKeep(ids[2])
            await library.makeAlbums()
            check(contents()["Not needed"]?.contains(ids[2]) == false && contents()["Important"]?.contains(ids[2]) == true, "a kept photo moves to Important")
            check(library.junkToDelete.map(\.id) == [ids[1]], "a kept photo is not deleted")
            // A photo that becomes a favourite after the scan is still protected when Delete is tapped.
            let late = PHAsset.fetchAssets(withLocalIdentifiers: [ids[7]], options: nil).firstObject!
            try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest(for: late).isFavorite = true }
            await library.delete([photo(8)!])
            check(photo(8) != nil && library.status.hasPrefix("Nothing was deleted"), "a new favourite is protected at the last moment")
            library.setMark(photo(7)!, true)
            check(library.markedToDelete().isEmpty, "a protected photo can't be marked")

            // An edited photo is protected until the PC also has the edited version.
            let nine = PHAsset.fetchAssets(withLocalIdentifiers: [ids[8]], options: nil).firstObject!
            let editSize = try await makeEdit(nine)
            await library.load(url)
            check(photo(9)?.edited == true && photo(9)?.whyNot == "edited", "an edited photo is protected")
            let folderNine = (nine.value(forKey: "filename") as! String).dropFirst(4).prefix { $0 != "." }
            let more = copied + [CopiedFile(name: "IMG_E\(folderNine).JPG", size: editSize)]
            try JSONEncoder().encode(PhotoList(version: 3, items: items, copied: more)).write(to: url)
            await library.load(url)
            check(photo(9)?.canDelete == true, "an edited photo with its edit on the PC can be deleted (\(editSize))")

            let photos = library.photos
            let groups = await Task.detached { SimilarFinder.find(photos, limit: 0.4) { _ in } }.value
            // The simulator may lack the image model, so this is only reported.
            similar = "groups \(groups.map(\.photos.count)), look-alikes found: \(groups.contains { Set($0.photos.map(\.id)) == [ids[7], ids[8]] })"
        } catch {
            check(false, "error \(error)")
        }
        library.status = (failed.isEmpty ? "SELFTEST PASSED" : "SELFTEST FAILED: \(failed.joined(separator: "; "))") + " | similar: \(similar)"
        print(library.status)
    }

    /// Edits a made-up photo the way that the Photos app does, and returns the size of the edited version.
    private static func makeEdit(_ asset: PHAsset) async throws -> Int64 {
        let input: PHContentEditingInput? = await withCheckedContinuation { done in
            asset.requestContentEditingInput(with: nil) { input, _ in done.resume(returning: input) }
        }
        let output = PHContentEditingOutput(contentEditingInput: input!)
        output.adjustmentData = PHAdjustmentData(formatIdentifier: "app.phototidy.test", formatVersion: "1", data: Data([1]))
        try picture(8).jpegData(compressionQuality: 0.9)!.write(to: output.renderedContentURL)
        try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest(for: asset).contentEditingOutput = output }
        let fresh = PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil).firstObject!
        return PHAssetResource.assetResources(for: fresh).first { $0.type == .fullSizePhoto }.map(Library.size) ?? 0
    }

    private static func contents() -> [String: [String]] {
        var result: [String: [String]] = [:]
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title = %@", Albums.folder)
        let folders = PHCollectionList.fetchCollectionLists(with: .folder, subtype: .regularFolder, options: options)
        guard folders.count == 1, let folder = folders.firstObject else { return [:] }
        PHCollection.fetchCollections(in: folder, options: nil).enumerateObjects { c, _, _ in
            guard let album = c as? PHAssetCollection, let title = album.localizedTitle else { return }
            var ids: [String] = []
            PHAsset.fetchAssets(in: album, options: nil).enumerateObjects { a, _, _ in ids.append(a.localIdentifier) }
            result[title] = (result[title] ?? []) + ids
        }
        return result
    }

    /// A made-up scene. Numbers 7 and 8 are the same scene, moved a little.
    private static func picture(_ i: Int) -> UIImage {
        let scene = i == 8 ? 7 : i
        let shift: CGFloat = i == 8 ? 4 : 0
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 600, height: 800), format: format).image { c in
            UIColor(hue: CGFloat(scene) / 11, saturation: 0.6, brightness: 0.9, alpha: 1).setFill()
            c.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
            for k in 0..<(4 + scene) {
                UIColor(hue: CGFloat((scene * 3 + k) % 11) / 11, saturation: 0.9, brightness: 0.5, alpha: 1).setFill()
                let box = CGRect(x: CGFloat((k * 97 + scene * 41) % 500) + shift, y: CGFloat((k * 151 + scene * 67) % 700), width: 90, height: 70)
                if scene % 2 == 0 { c.cgContext.fillEllipse(in: box) } else { c.fill(box) }
            }
        }
    }
}
#endif
