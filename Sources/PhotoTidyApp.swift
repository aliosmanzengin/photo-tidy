import Photos
import SwiftUI

@main
struct PhotoTidyApp: App {
    var body: some Scene {
        WindowGroup { TestView() }
    }
}

/// Test version. It counts photos and can create one album named "Test".
/// It contains no delete code and no network code.
struct TestView: View {
    @State private var status = "Tap the first button to start."
    @State private var allowed = false
    @State private var working = false

    var body: some View {
        NavigationStack {
            List {
                Section { Text(status) }
                Section {
                    Button("1. Count my photos") { Task { await count() } }
                    Button("2. Create a \"Test\" album with 5 photos") { Task { await makeAlbum() } }
                        .disabled(!allowed)
                }
                .disabled(working)
                Section {
                    Text("This test version can't delete anything and doesn't use the internet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Photo Tidy")
        }
    }

    private func count() async {
        working = true
        defer { working = false }
        let access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard access == .authorized else {
            allowed = false
            status = "Photo Tidy needs Full Access: Settings → Apps → Photo Tidy → Photos → Full Access."
            return
        }
        let photos = PHAsset.fetchAssets(with: .image, options: nil).count
        let videos = PHAsset.fetchAssets(with: .video, options: nil).count
        allowed = true
        status = "It works. Found \(photos) photos and \(videos) videos."
    }

    private func makeAlbum() async {
        working = true
        defer { working = false }

        let named = PHFetchOptions()
        named.predicate = NSPredicate(format: "title = %@", "Test")
        if PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: named).count > 0 {
            status = "An album named \"Test\" already exists, so nothing was changed."
            return
        }

        let newest = PHFetchOptions()
        newest.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        newest.fetchLimit = 5
        let assets = PHAsset.fetchAssets(with: .image, options: newest)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCollectionChangeRequest
                    .creationRequestForAssetCollection(withTitle: "Test")
                    .addAssets(assets)
            }
            status = "Done. Open Photos → Albums and look for \"Test\" with \(assets.count) photos."
        } catch {
            status = "The album was not created: \(error.localizedDescription)"
        }
    }
}
