import Foundation

/// Finds files that belong together: a Live Photo's image and video, or a RAW file and the
/// JPEG saved with it. Removing one half by accident would break the pair.
enum LinkedFiles {
    static func find(in files: [MediaFile]) -> Set<URL> {
        let sameName = Dictionary(grouping: files) {
            $0.url.deletingPathExtension().path.lowercased()
        }
        var linked: Set<URL> = []
        for group in sameName.values where group.count > 1 {
            let videos = group.filter { $0.kind == .video }
            let photos = group.filter { $0.kind == .photo }
            let raws = photos.filter {
                MediaKind.rawExtensions.contains($0.url.pathExtension.lowercased())
            }
            if !videos.isEmpty, !photos.isEmpty { linked.formUnion(group.map(\.url)) }
            if !raws.isEmpty, raws.count < photos.count { linked.formUnion(photos.map(\.url)) }
        }
        return linked
    }
}
