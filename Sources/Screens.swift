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
        list = library.visible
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
        .safeAreaInset(edge: .bottom) { ReviewBar() }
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
                    Button(finder.searched ? "Search again" : "Find similar photos") { finder.search(library.visible, strictness) }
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
        .safeAreaInset(edge: .bottom) { ReviewBar() }
    }
}

/// Right keeps, left marks for deletion. Works for any list of photos.
struct SwipeView: View {
    private struct Step { let photo: Photo; let wasKept: Bool; let wasMarked: Bool }

    @EnvironmentObject var library: Library
    var title = "Swipe"
    let photos: [Photo]
    /// The photo that was tapped, or nil to begin with the first one that has no decision yet.
    var first: String?
    var secret = false
    @State private var queue: [Photo] = []
    @State private var index = 0
    @State private var steps: [Step] = []
    @State private var started = false
    @State private var offset = CGSize.zero
    @State private var opened: Photo?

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
                            let keep = offset.width > 0
                            RoundedRectangle(cornerRadius: 16)
                                .fill((keep ? Color.green : photo.canDelete ? .red : .gray).opacity(0.4))
                                .overlay { Text(keep ? "KEEP" : photo.canDelete ? "DELETE" : "PROTECTED").font(.largeTitle.bold()).foregroundStyle(.white) }
                        }
                    }
                    .offset(x: offset.width)
                    .rotationEffect(.degrees(Double(offset.width) / 30))
                    .onTapGesture { opened = photo }
                    .accessibilityElement()
                    .accessibilityLabel("Open full screen")
                    .accessibilityAddTraits(.isButton)
                    .gesture(DragGesture()
                        .onChanged { offset = $0.translation }
                        .onEnded { drag in
                            // A protected photo can't go left. It stays on the screen.
                            let keep = drag.translation.width > 0
                            if abs(drag.translation.width) > 110 && (keep || photo.canDelete) { decide(keep: keep) }
                            withAnimation(.snappy) { offset = .zero }
                        })
                    .padding(.horizontal)
                VStack(spacing: 2) {
                    if let about = photo.label?.about, !about.isEmpty { Text(about).font(.subheadline).multilineTextAlignment(.center) }
                    Text("\(photo.date.formatted(date: .abbreviated, time: .omitted)), \(fileSize(photo.size))")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let why = photo.whyNot { Text(why == "edited" ? "Protected: your edit is not on the PC" : "Protected: \(why)").font(.footnote).foregroundStyle(.orange) }
                }
                .padding(.horizontal)
                HStack {
                    Button("Delete", systemImage: "trash") { decide(keep: false) }.tint(.red).disabled(!photo.canDelete)
                    Button("Undo", systemImage: "arrow.uturn.backward") { undo() }.disabled(steps.isEmpty)
                    Button("Keep", systemImage: "checkmark") { decide(keep: true) }.tint(.green)
                }
                .buttonStyle(.bordered).padding(.top, 6)
            } else {
                ContentUnavailableView("All done", systemImage: "checkmark.circle", description: Text("Look at the marked ones below before you delete them."))
                if !steps.isEmpty { Button("Undo last", systemImage: "arrow.uturn.backward") { undo() } }
            }
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $opened) { FullScreen(photo: $0) }
        .safeAreaInset(edge: .bottom) { ReviewBar(secret: secret) }
        .modifier(PrivateGuard(on: secret))
        .onAppear {
            if started { return }
            started = true
            let undecided = photos.filter { !library.isDecided($0) }
            if let first, let start = photos.firstIndex(where: { $0.id == first }) {
                queue = [photos[start]] + photos[(start + 1)...].filter { !library.isDecided($0) }
            } else {
                // When every photo has a decision, show them all again.
                queue = undecided.isEmpty ? photos : undecided
            }
        }
        // After a deletion, Undo must not bring back a deleted photo, so go on with what is left.
        .onChange(of: library.photos.count) {
            let here = Set(library.photos.map(\.id))
            queue = queue[min(index, queue.count)...].filter { here.contains($0.id) }
            index = 0
            steps = []
        }
    }

    private func decide(keep: Bool) {
        let photo = queue[index]
        steps.append(Step(photo: photo, wasKept: library.kept.contains(photo.id), wasMarked: library.marked.contains(photo.id)))
        library.swipe(photo, keep: keep)
        index += 1
    }

    private func undo() {
        guard let last = steps.popLast() else { return }
        index -= 1
        library.undoSwipe(last.photo, wasKept: last.wasKept, wasMarked: last.wasMarked)
    }
}
