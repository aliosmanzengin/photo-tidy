import Photos
import SwiftUI
import UniformTypeIdentifiers

/// Photo Tidy works offline: it contains no network code.
@main
struct PhotoTidyApp: App {
    @StateObject private var library = Library()
    var body: some Scene {
        WindowGroup { HomeView().environmentObject(library) }
    }
}

struct HomeView: View {
    @EnvironmentObject var library: Library
    @State private var picking = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        if library.busy { ProgressView().padding(.trailing, 6) }
                        Text(library.status)
                    }
                }
                Section {
                    Button("1. Load the list from the PC") { picking = true }
                    Button("2. Make the albums") { Task { await library.makeAlbums() } }
                        .disabled(library.found.isEmpty)
                    NavigationLink("3. Review “Not needed” (\(library.notNeeded.count))") { ReviewView() }
                        .disabled(library.notNeeded.isEmpty)
                }
                .disabled(library.busy)
                Section {
                    Text("Nothing is deleted until you tap Delete and confirm. Edited photos, favourites and photos that aren't on the PC's list are left alone.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Photo Tidy")
            .fileImporter(isPresented: $picking, allowedContentTypes: [.json]) { result in
                if case .success(let url) = result { Task { await library.load(url) } }
            }
        }
    }
}

struct ReviewView: View {
    @EnvironmentObject var library: Library
    @State private var asking = false

    private let columns = [GridItem(.adaptive(minimum: 110), spacing: 3)]

    var body: some View {
        let chosen = library.toDelete
        let size = ByteCountFormatter.string(fromByteCount: chosen.reduce(0) { $0 + $1.item.size }, countStyle: .file)
        ScrollView {
            Text("Tap a photo to keep it. Press and hold to see it larger.")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(library.notNeeded) { photo in
                    let keep = library.kept.contains(photo.id) || photo.asset.isFavorite
                    Thumbnail(asset: photo.asset, side: 330)
                        .frame(minWidth: 0, maxWidth: .infinity)
                        .aspectRatio(0.6, contentMode: .fit)
                        .clipped()
                        .overlay { if keep { Color.green.opacity(0.35) } }
                        .overlay(alignment: .topTrailing) {
                            if keep {
                                Image(systemName: "checkmark.circle.fill").font(.title2)
                                    .foregroundStyle(.white, .green).padding(5)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { library.toggleKeep(photo.id) }
                        .contextMenu {
                            Button(library.kept.contains(photo.id) ? "Don't keep" : "Keep") { library.toggleKeep(photo.id) }
                        } preview: {
                            Thumbnail(asset: photo.asset, side: 1400, fit: true).frame(width: 330, height: 640)
                        }
                        .accessibilityLabel(keep ? "Photo, keep" : "Photo, not needed")
                }
            }
        }
        .navigationTitle("Not needed")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(role: .destructive) { asking = true } label: {
                Text(chosen.isEmpty ? "Nothing to delete" : "Delete \(chosen.count) photos (\(size))").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).controlSize(.large).padding()
            .disabled(chosen.isEmpty || library.busy)
        }
        .alert("Delete \(chosen.count) photos?", isPresented: $asking) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { Task { await library.delete(chosen) } }
        } message: {
            Text("They go to Recently Deleted. The green ones are kept.")
        }
    }
}

struct Thumbnail: View {
    let asset: PHAsset
    let side: CGFloat
    var fit = false
    @State private var image: UIImage?
    @State private var request: PHImageRequestID?

    var body: some View {
        ZStack {
            Color(.secondarySystemBackground)
            if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: fit ? .fit : .fill) }
        }
        .onAppear {
            guard image == nil else { return }
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.isNetworkAccessAllowed = false
            request = PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: side, height: side),
                contentMode: fit ? .aspectFit : .aspectFill, options: options) { result, _ in
                if let result { image = result }
            }
        }
        .onDisappear {
            if let request { PHImageManager.default().cancelImageRequest(request) }
            image = nil
        }
    }
}
