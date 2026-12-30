import Photos
import SwiftUI
import Vision

struct SimilarGroup: Identifiable {
    let photos: [Photo]
    let best: String
    var id: String { photos[0].id }
}

/// Finds near-identical shots taken shortly after each other. It runs on the phone.
@MainActor
final class SimilarFinder: ObservableObject {
    enum Strictness: String, CaseIterable {
        case strict = "Strict", normal = "Normal", loose = "Loose"
        var distance: Float { self == .strict ? 0.25 : self == .normal ? 0.4 : 0.55 }
    }

    @Published var groups: [SimilarGroup] = []
    @Published var progress: Double?
    @Published var searched = false
    private var task: Task<Void, Never>?

    func stop() {
        task?.cancel()
        finish()
    }

    private func finish() {
        progress = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    func search(_ photos: [Photo], _ strictness: Strictness) {
        task?.cancel()
        groups = []
        searched = false
        progress = 0
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task {
            let work = Task.detached(priority: .userInitiated) {
                Self.find(photos, limit: strictness.distance) { done in
                    Task { @MainActor in if self.progress != nil { self.progress = done } }
                }
            }
            let found = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            // A stopped search must not touch a newer one.
            if Task.isCancelled { return }
            finish()
            groups = found
            searched = true
        }
    }

    nonisolated static func find(_ photos: [Photo], limit: Float, report: @escaping (Double) -> Void) -> [SimilarGroup] {
        let sorted = photos
            .filter { $0.asset.mediaType == .image && !$0.asset.mediaSubtypes.contains(.photoScreenshot) && $0.date != .distantPast }
            .sorted { $0.date < $1.date }
        // Only photos taken within two minutes of each other are compared.
        let runs = Similar.groups(sorted) { $1.date.timeIntervalSince($0.date) <= 120 }
        let total = max(1, runs.reduce(0) { $0 + $1.count })
        var done = 0
        var result: [SimilarGroup] = []
        for run in runs {
            var prints: [String: VNFeaturePrintObservation] = [:]
            var scores: [String: Float] = [:]
            for photo in run {
                if Task.isCancelled { return [] }
                autoreleasepool {
                    if let (print, score) = look(at: photo.asset) {
                        prints[photo.id] = print
                        scores[photo.id] = score
                    }
                }
                done += 1
                if done % 20 == 0 { report(Double(done) / Double(total)) }
            }
            let alike = Similar.groups(run, toFirst: true) { a, b in
                guard let x = prints[a.id], let y = prints[b.id] else { return false }
                var distance: Float = .greatestFiniteMagnitude
                do { try x.computeDistance(&distance, to: y) } catch { return false }
                return distance <= limit
            }
            for group in alike {
                let best = group.max { rank($0, scores) < rank($1, scores) }!
                result.append(SimilarGroup(photos: group, best: best.id))
            }
        }
        return result.sorted { $0.photos.bytes > $1.photos.bytes }
    }

    /// Favourites win, then edited photos, then the better looking shot.
    nonisolated private static func rank(_ photo: Photo, _ scores: [String: Float]) -> Float {
        (photo.asset.isFavorite ? 20 : 0) + (photo.edited ? 10 : 0) + (scores[photo.id] ?? -5)
    }

    nonisolated private static func look(at asset: PHAsset) -> (VNFeaturePrintObservation, Float)? {
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        var picture: CGImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 448, height: 448),
                                              contentMode: .aspectFit, options: options) { image, _ in picture = image?.cgImage }
        guard let picture else { return nil }
        let print = VNGenerateImageFeaturePrintRequest()
        let beauty = VNCalculateImageAestheticsScoresRequest()
        let handler = VNImageRequestHandler(cgImage: picture)
        try? handler.perform([print])
        guard let seen = print.results?.first as? VNFeaturePrintObservation else { return nil }
        try? handler.perform([beauty])
        return (seen, beauty.results?.first?.overallScore ?? -1)
    }
}
