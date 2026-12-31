import Photos
import SwiftUI

/// The Delete bar at the bottom of every clean-up screen.
struct DeleteBar: View {
    @EnvironmentObject var library: Library
    let chosen: [Photo]
    @State private var asking = false

    var body: some View {
        Button(role: .destructive) { asking = true } label: {
            Text(chosen.isEmpty ? "Nothing marked to delete" : "Delete \(chosen.count) (\(fileSize(chosen.bytes)))")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent).controlSize(.large).padding()
        .disabled(chosen.isEmpty || library.busy)
        .alert("Delete \(chosen.count) items?", isPresented: $asking) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { Task { await library.delete(chosen) } }
        } message: {
            Text("They go to Recently Deleted. The copies on your PC stay.")
        }
    }
}

enum Badge { case none, keep, remove }

/// One photo in a grid, with its size, its badge, and why it can't be deleted.
struct Tile: View {
    let photo: Photo
    var badge = Badge.none
    var best = false
    @State private var opened = false

    var body: some View {
        Color.clear
            .overlay { Picture(asset: photo.asset, side: 330) }
            .clipped()
            .overlay { badge == .keep ? Color.green.opacity(0.3) : badge == .remove ? Color.red.opacity(0.35) : Color.clear }
            .overlay(alignment: .topTrailing) {
                if badge != .none {
                    Image(systemName: badge == .keep ? "checkmark.circle.fill" : "trash.circle.fill").font(.title2)
                        .foregroundStyle(.white, badge == .keep ? .green : .red).padding(5)
                }
            }
            .overlay(alignment: .topLeading) { if best { note("Best") } }
            .overlay(alignment: .bottomLeading) { note(photo.whyNot ?? fileSize(photo.size)) }
            .contentShape(Rectangle())
            .contextMenu {
                Button("Open full screen", systemImage: "arrow.up.left.and.arrow.down.right") { opened = true }
                Button("\(photo.date.formatted(date: .abbreviated, time: .shortened)), \(fileSize(photo.size))") {}
            } preview: { Picture(asset: photo.asset, side: 1400, fit: true).frame(width: 330, height: 600) }
            .fullScreenCover(isPresented: $opened) { FullScreen(photo: photo) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(photo.asset.mediaType == .video ? "Video" : "Photo"), \(fileSize(photo.size))"
                + (badge == .keep ? ", keep" : badge == .remove ? ", marked to delete" : ""))
            .accessibilityAddTraits(.isButton)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption2.bold()).foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(.black.opacity(0.65), in: Capsule()).padding(4)
    }
}

struct Picture: View {
    let asset: PHAsset
    let side: CGFloat
    var fit = false
    var background = Color(.secondarySystemBackground)
    @State private var image: UIImage?
    @State private var request: PHImageRequestID?

    var body: some View {
        ZStack {
            background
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
