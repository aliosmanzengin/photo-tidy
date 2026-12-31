import Photos
import SwiftUI

/// Covers private photos until Face ID (or the passcode) opens them, and in the app switcher.
struct PrivateGuard: ViewModifier {
    @EnvironmentObject var library: Library
    @Environment(\.scenePhase) private var phase
    let on: Bool

    func body(content: Content) -> some View {
        if on && !library.unlocked {
            ContentUnavailableView {
                Label("Private", systemImage: "lock.fill")
            } description: {
                Text(library.lockNote)
            } actions: {
                Button("Unlock") { Task { await library.unlock() } }.buttonStyle(.borderedProminent)
            }
        } else {
            content.overlay { if on && phase != .active { Color(.systemBackground).ignoresSafeArea() } }
        }
    }
}

struct AlbumsView: View {
    @EnvironmentObject var library: Library
    @State private var tidy: [AlbumRow] = []
    @State private var phone: [AlbumRow] = []

    var body: some View {
        List {
            Section { row(AlbumRow(source: .all, title: "All photos", count: library.visible.count)) }
            if !tidy.isEmpty { Section("Sorted by the AI on your PC") { ForEach(tidy, content: row) } }
            if !phone.isEmpty { Section("My iPhone albums") { ForEach(phone, content: row) } }
        }
        .navigationTitle("Albums").navigationBarTitleDisplayMode(.inline)
        .onAppear { read() }
        .onChange(of: library.photos.count) { read() }
    }

    private func read() {
        tidy = library.tidyAlbums()
        phone = library.phoneAlbums()
    }

    private func row(_ album: AlbumRow) -> some View {
        NavigationLink { AlbumView(title: album.title, source: album.source) } label: {
            LabeledContent(album.title, value: album.count.formatted())
        }
    }
}

/// The photos of one album. Tap one to look through them, start swiping, or search the descriptions.
struct AlbumView: View {
    @EnvironmentObject var library: Library
    let title: String
    let source: Source
    @State private var photos: [Photo] = []
    @State private var shown: [Photo] = []
    @State private var search = ""
    @State private var askingToHide = false

    private var secret: Bool { source == .secret }

    var body: some View {
        ScrollView {
            HStack {
                Text("\(shown.count) items, \(fileSize(shown.bytes))").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                NavigationLink { SwipeView(title: title, photos: shown, secret: secret) } label: { Label("Swipe", systemImage: "hand.draw") }
                    .buttonStyle(.borderedProminent).disabled(shown.isEmpty)
            }
            .padding(.horizontal)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 3)], spacing: 3) {
                ForEach(shown) { photo in
                    NavigationLink { BrowseView(title: title, photos: shown, first: photo.id, secret: secret) } label: {
                        Tile(photo: photo, badge: library.marked.contains(photo.id) ? .remove : library.kept.contains(photo.id) ? .keep : .none)
                            .aspectRatio(0.75, contentMode: .fit)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .searchable(text: $search, prompt: "Search, for example: ticket")
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if secret && library.unlocked && !photos.isEmpty {
                Button("Hide all", systemImage: "eye.slash") { askingToHide = true }
            }
        }
        .alert("Move \(photos.count) items to the Hidden album?", isPresented: $askingToHide) {
            Button("Cancel", role: .cancel) {}
            Button("Move") { Task { await library.hide(photos) } }
        } message: {
            Text("The Photos app locks its Hidden album with Face ID. Nothing is deleted. Afterwards you find them only in Photos.")
        }
        .safeAreaInset(edge: .bottom) { ReviewBar(secret: secret) }
        .modifier(PrivateGuard(on: secret))
        .onAppear { read() }
        .onChange(of: library.photos.count) { read() }
        // Wait for a short pause in typing before searching thousands of descriptions.
        .task(id: search) {
            try? await Task.sleep(for: .milliseconds(250))
            if !Task.isCancelled { filter() }
        }
    }

    private func read() {
        photos = library.photos(in: source)
        filter()
    }

    private func filter() {
        let words = search.trimmingCharacters(in: .whitespaces)
        shown = words.isEmpty ? photos : photos.filter { $0.label.map { Albums.matches($0, words) } ?? false }
    }
}

/// Normal browsing, left and right with zoom. Nothing is marked or deleted here.
struct BrowseView: View {
    @EnvironmentObject var library: Library
    let title: String
    let photos: [Photo]
    let first: String
    var secret = false
    @State private var pages: [Photo] = []
    @State private var place: [String: Int] = [:]
    @State private var current: String?
    @State private var zoomed = false
    /// Only the picture on black. One tap turns it on and off.
    @State private var full = false

    var body: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(pages) { photo in
                        ZoomPicture(asset: photo.asset, zoomed: $zoomed) { withAnimation { full.toggle() } }
                            .containerRelativeFrame([.horizontal, .vertical])
                            .accessibilityElement()
                            .accessibilityLabel("Picture")
                            .accessibilityAddTraits(.isImage)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $current)
            .scrollDisabled(zoomed)
            if !full, let current, let index = place[current] {
                let photo = pages[index]
                if let about = photo.label?.about, !about.isEmpty { Text(about).font(.subheadline).multilineTextAlignment(.center).padding(.horizontal) }
                Text("\(photo.date.formatted(date: .abbreviated, time: .shortened)), \(fileSize(photo.size))"
                    + (library.marked.contains(photo.id) ? ", marked to delete" : library.kept.contains(photo.id) ? ", kept" : ""))
                    .font(.footnote).foregroundStyle(.secondary)
                NavigationLink { SwipeView(title: title, photos: pages, first: current, secret: secret) } label: { Label("Swipe from here", systemImage: "hand.draw") }
                    .buttonStyle(.bordered).padding(.bottom)
            }
        }
        .navigationTitle(current.flatMap { place[$0] }.map { "\($0 + 1) of \(pages.count)" } ?? title)
        .navigationBarTitleDisplayMode(.inline)
        .background { if full { Color.black } }
        .ignoresSafeArea(edges: full ? .all : [])
        .toolbarVisibility(full ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(full)
        .modifier(PrivateGuard(on: secret))
        .onAppear { if pages.isEmpty { show(photos, at: first) } }
        // After a deletion, go on with what is left.
        .onChange(of: library.photos.count) {
            let here = Set(library.photos.map(\.id))
            let left = pages.filter { here.contains($0.id) }
            show(left, at: current.flatMap { here.contains($0) ? $0 : nil } ?? left.first?.id)
        }
        .onChange(of: current) { zoomed = false }
    }

    private func show(_ list: [Photo], at id: String?) {
        pages = list
        place = Dictionary(uniqueKeysWithValues: list.enumerated().map { ($1.id, $0) })
        current = id
    }
}

/// One picture on the whole screen. Tap it to close.
struct FullScreen: View {
    @Environment(\.dismiss) private var dismiss
    let photo: Photo
    @State private var zoomed = false

    var body: some View {
        ZoomPicture(asset: photo.asset, zoomed: $zoomed) { dismiss() }
            .ignoresSafeArea()
            .background(Color.black.ignoresSafeArea())
            .statusBarHidden()
            .overlay(alignment: .topTrailing) {
                Button("Close full screen", systemImage: "xmark.circle.fill") { dismiss() }
                    .labelStyle(.iconOnly).font(.title).foregroundStyle(.white, .black.opacity(0.5)).padding()
            }
            .modifier(PrivateGuard(on: photo.isPrivate))
    }
}

/// Pinch or tap twice to zoom, and drag to move while zoomed.
struct ZoomPicture: View {
    let asset: PHAsset
    @Binding var zoomed: Bool
    let onTap: () -> Void
    @State private var scale: CGFloat = 1
    @State private var start: CGFloat = 1
    @State private var move = CGSize.zero
    @State private var moved = CGSize.zero

    var body: some View {
        Picture(asset: asset, side: 2400, fit: true, background: .clear)
            .scaleEffect(scale)
            .offset(move)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { withAnimation(.snappy) { set(scale > 1 ? 1 : 2.5) } }
            .onTapGesture { onTap() }
            .gesture(MagnifyGesture()
                .onChanged { scale = min(max(start * $0.magnification, 1), 6) }
                .onEnded { _ in withAnimation(.snappy) { set(scale) } })
            .simultaneousGesture(DragGesture()
                .onChanged { move = CGSize(width: moved.width + $0.translation.width, height: moved.height + $0.translation.height) }
                .onEnded { _ in moved = move }, isEnabled: scale > 1)
            .onChange(of: zoomed) { if !zoomed && scale > 1 { set(1) } }
    }

    private func set(_ value: CGFloat) {
        scale = value
        start = value
        if value <= 1 { move = .zero; moved = .zero }
        zoomed = value > 1
    }
}

/// Opens the marked photos, so that nothing is deleted without being seen once more.
struct ReviewBar: View {
    @EnvironmentObject var library: Library
    var secret = false

    var body: some View {
        let marked = library.markedToDelete(secret: secret)
        NavigationLink { MarkedView(secret: secret) } label: {
            Text(marked.isEmpty ? "Nothing marked to delete" : "Review \(marked.count) marked (\(fileSize(marked.bytes)))")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent).tint(.red).controlSize(.large).padding()
        .disabled(marked.isEmpty)
    }
}

struct MarkedView: View {
    @EnvironmentObject var library: Library
    var secret = false
    /// Unmarked photos stay visible until the screen closes, so that a wrong tap can be put right.
    @State private var list: [Photo] = []

    var body: some View {
        ScrollView {
            Text("These will be deleted. Tap a photo to keep it. Press and hold to see it larger.")
                .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 3)], spacing: 3) {
                ForEach(list) { photo in
                    Tile(photo: photo, badge: library.marked.contains(photo.id) ? .remove : .keep)
                        .aspectRatio(0.75, contentMode: .fit)
                        .onTapGesture { library.setMark(photo, !library.marked.contains(photo.id)) }
                }
            }
        }
        .navigationTitle("Marked to delete").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { DeleteBar(chosen: library.markedToDelete(secret: secret)) }
        .modifier(PrivateGuard(on: secret))
        .onAppear { list = library.markedToDelete(secret: secret) }
        .onChange(of: library.photos.count) { list = library.markedToDelete(secret: secret) }
    }
}
