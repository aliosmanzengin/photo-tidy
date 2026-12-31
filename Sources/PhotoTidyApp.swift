import SwiftUI
import UniformTypeIdentifiers

/// Photo Tidy works offline: it contains no network code.
@main
struct PhotoTidyApp: App {
    @StateObject private var library = Library()
    @StateObject private var finder = SimilarFinder()
    var body: some Scene {
        WindowGroup { HomeView().environmentObject(library).environmentObject(finder) }
    }
}

struct HomeView: View {
    @EnvironmentObject var library: Library
    @Environment(\.scenePhase) private var phase
    @State private var picking = false

    var body: some View {
        NavigationStack {
            home
        }
        .onChange(of: phase) { if phase == .background { library.unlocked = false } }
    }

    private var home: some View {
        List {
            Section {
                HStack {
                    if library.busy { ProgressView().padding(.trailing, 6) }
                    Text(library.status)
                }
            }
            Section {
                LabeledContent("Freed with this app", value: fileSize(library.freed))
                LabeledContent("Free on this iPhone", value: fileSize(library.freeSpace))
            } footer: {
                Text("Deleted photos use space until you empty Recently Deleted.")
            }
            Section("Start") {
                Button("1. Load the list from the PC") { picking = true }
                Button("2. Make the albums") { Task { await library.makeAlbums() } }
                    .disabled(library.labelled.isEmpty)
            }
            .disabled(library.busy)
            Section("My gallery") {
                NavigationLink("Albums") { AlbumsView() }
                NavigationLink("Search and swipe all photos") { AlbumView(title: "All photos", source: .all) }
                NavigationLink { AlbumView(title: "Private", source: .secret) } label: { Label("Private", systemImage: "lock.fill") }
            }
            .disabled(library.busy || library.photos.isEmpty)
            Section("Clean up") {
                NavigationLink("Not needed (\(library.notNeeded.count))") { NotNeededView() }
                NavigationLink("Swipe through Unsure (\(library.toSwipe.count))") { SwipeView(photos: library.toSwipe) }
                NavigationLink("Similar photos") { SimilarView() }
                NavigationLink("All photos by size or date") { BySizeView() }
            }
            .disabled(library.busy || library.photos.isEmpty)
            Section {
                Text("Nothing is deleted until you tap Delete and confirm. Favourites, edited photos and photos without a copy on the PC can't be deleted here.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Photo Tidy")
        .onAppear { library.unlocked = false }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.json]) { result in
            if case .success(let url) = result { Task { await library.load(url) } }
        }
        #if DEBUG
        .task { if CommandLine.arguments.contains("-selftest") { await SelfTest.run(library) } else { await library.restore() } }
        #else
        .task { await library.restore() }
        #endif
    }
}
