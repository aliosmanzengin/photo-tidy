import Photos
import SwiftUI

private let columns = [GridItem(.adaptive(minimum: 110), spacing: 3)]

private struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
    }
}

struct NotNeededView: View {
    @EnvironmentObject var library: Library

    var body: some View {
        ScrollView {
            Hint("Everything here will be deleted, except the green ones. Tap a photo to keep it. Press and hold to see it larger.")
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(library.notNeeded) { photo in
                    Tile(photo: photo, badge: library.kept.contains(photo.id) || !photo.canDelete ? .keep : .none)
                        .aspectRatio(0.6, contentMode: .fit)
                        .onTapGesture { library.toggleKeep(photo.id) }
                }
            }
        }
        .navigationTitle("Not needed").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { DeleteBar(chosen: library.junkToDelete) }
    }
}

struct BySizeView: View {
    enum Kind: String, CaseIterable { case all = "All", photos = "Photos", videos = "Videos" }
    enum Order: String, CaseIterable { case size = "Biggest", newest = "Newest", oldest = "Oldest" }
    @EnvironmentObject var library: Library
    @State private var kind = Kind.all
    @State private var order = Order.size
    @State private var list: [Photo] = []

    /// Sorted once for each change, not each time that a photo is tapped.
    private func sort() {
        list = library.photos
            .filter { kind == .all || ($0.asset.mediaType == .video) == (kind == .videos) }
            .sorted { a, b in
                switch order {
                case .size: return a.size > b.size
                case .newest: return a.date > b.date
                case .oldest: return a.date < b.date
                }
            }
    }

    var body: some View {
        ScrollView {
            Picker("Show", selection: $kind) { ForEach(Kind.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented).padding(.horizontal)
            Picker("Order", selection: $order) { ForEach(Order.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented).padding(.horizontal)
            Hint("\(list.count) items, \(fileSize(list.bytes)). Tap to mark for deletion.")
            LazyVGrid(columns: columns, spacing: 3) {
                ForEach(list) { photo in
                    Tile(photo: photo, badge: library.marked.contains(photo.id) ? .remove : .none)
                        .aspectRatio(1, contentMode: .fit)
                        .onTapGesture { library.setMark(photo, !library.marked.contains(photo.id)) }
                }
            }
        }
        .navigationTitle("All photos").navigationBarTitleDisplayMode(.inline)
        .onAppear { sort() }
        .onChange(of: kind) { sort() }
        .onChange(of: order) { sort() }
        .onChange(of: library.photos.count) { sort() }
        .safeAreaInset(edge: .bottom) { DeleteBar(chosen: library.markedToDelete) }
    }
}

struct SimilarView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var finder: SimilarFinder
    @State private var strictness = SimilarFinder.Strictness.normal

    /// Groups change when photos are deleted, so only photos that still exist are shown.
    private var groups: [SimilarGroup] {
        let here = Set(library.photos.map(\.id))
        return finder.groups.compactMap { group in
            let left = group.photos.filter { here.contains($0.id) }
            return left.count > 1 ? SimilarGroup(photos: left, best: group.best) : nil
        }
    }

    var body: some View {
        let groups = self.groups
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                Picker("How alike", selection: $strictness) {
                    ForEach(SimilarFinder.Strictness.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented).padding(.horizontal).disabled(finder.progress != nil)
                if let progress = finder.progress {
                    ProgressView("Comparing photos… keep the app open", value: progress).padding(.horizontal)
                    Button("Stop") { finder.stop() }.padding(.horizontal)
                } else {
                    Button(finder.searched ? "Search again" : "Find similar photos") { finder.search(library.photos, strictness) }
                        .buttonStyle(.bordered).padding(.horizontal)
                    Hint(finder.searched
                        ? "\(groups.count) groups. “Keep best” marks the others. Tap a photo to change it."
                        : "Strict finds only almost identical shots. This can take a few minutes.")
                }
                ForEach(groups) { group in
                    HStack {
                        Text("\(group.photos.count) photos, \(fileSize(group.photos.bytes))").font(.subheadline.bold())
                        Spacer()
                        Button("Keep best") { for p in group.photos { library.setMark(p, p.id != group.best) } }
                            .buttonStyle(.bordered).controlSize(.small)
                    }
                    .padding(.horizontal)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 4) {
                            ForEach(group.photos) { photo in
                                Tile(photo: photo, badge: library.marked.contains(photo.id) ? .remove : .none, best: photo.id == group.best)
                                    .frame(width: 140, height: 186)
                                    .onTapGesture { library.setMark(photo, !library.marked.contains(photo.id)) }
                            }
                        }
                        .padding(.horizontal)
                    }
                }
            }
            .padding(.vertical)
        }
        .navigationTitle("Similar photos").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { DeleteBar(chosen: library.markedToDelete) }
    }
}

struct SwipeView: View {
    @EnvironmentObject var library: Library
    @State private var queue: [Photo] = []
    @State private var index = 0
    @State private var offset = CGSize.zero

    var body: some View {
        VStack {
            if index < queue.count {
                let photo = queue[index]
                Text("\(index + 1) of \(queue.count)").font(.footnote).foregroundStyle(.secondary)
                Picture(asset: photo.asset, side: 1400, fit: true)
                    .id(photo.id)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay {
                        if abs(offset.width) > 30 {
                            RoundedRectangle(cornerRadius: 16)
                                .fill((offset.width > 0 ? Color.green : .red).opacity(0.3))
                                .overlay { Text(offset.width > 0 ? "KEEP" : "DELETE").font(.largeTitle.bold()).foregroundStyle(.white) }
                        }
                    }
                    .offset(x: offset.width)
                    .rotationEffect(.degrees(Double(offset.width) / 30))
                    .gesture(DragGesture()
                        .onChanged { offset = $0.translation }
                        .onEnded { drag in
                            if abs(drag.translation.width) > 110 { decide(keep: drag.translation.width > 0) }
                            withAnimation(.snappy) { offset = .zero }
                        })
                    .padding(.horizontal)
                if let why = photo.whyNot { Text("Can only be kept: \(why)").font(.footnote).foregroundStyle(.secondary) }
                HStack {
                    Button("Delete", systemImage: "trash") { decide(keep: false) }.tint(.red).disabled(!photo.canDelete)
                    Button("Undo", systemImage: "arrow.uturn.backward") { undo() }.disabled(index == 0)
                    Button("Keep", systemImage: "checkmark") { decide(keep: true) }.tint(.green)
                }
                .buttonStyle(.bordered).padding(.top, 6)
            } else {
                ContentUnavailableView("All done", systemImage: "checkmark.circle", description: Text("Tap Delete below to remove the ones you marked."))
                if index > 0 { Button("Undo last", systemImage: "arrow.uturn.backward") { undo() } }
            }
        }
        .navigationTitle("Swipe").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { DeleteBar(chosen: library.markedToDelete) }
        .onAppear { start() }
        // After a deletion, start again with what is left, so Undo can't bring back a deleted photo.
        .onChange(of: library.photos.count) { start() }
    }

    private func start() {
        queue = library.toSwipe
        index = 0
    }

    private func decide(keep: Bool) {
        library.swipe(queue[index], keep: keep)
        index += 1
    }

    private func undo() {
        index -= 1
        library.undoSwipe(queue[index])
    }
}
