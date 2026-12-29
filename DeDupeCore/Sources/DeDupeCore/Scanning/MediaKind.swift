/// Whether a file is a photo or a video, judged by its file extension.
public enum MediaKind: String, Sendable, Hashable, CaseIterable {
    case photo
    case video

    public init?(fileExtension: String) {
        let ext = fileExtension.lowercased()
        if Self.photoExtensions.contains(ext) {
            self = .photo
        } else if Self.videoExtensions.contains(ext) {
            self = .video
        } else {
            return nil
        }
    }

    static let photoExtensions: Set<String> = Set([
        "jpg", "jpeg", "jpe", "jfif", "png", "heic", "heif", "hif", "tif", "tiff",
        "gif", "bmp", "webp", "avif", "jxl",
    ]).union(rawExtensions)

    /// Unprocessed files from cameras.
    static let rawExtensions: Set<String> = [
        "dng", "cr2", "cr3", "crw", "nef", "nrw", "arw", "srf", "sr2", "raf", "rw2",
        "orf", "pef", "srw", "raw", "3fr", "iiq", "erf", "mrw", "x3f", "rwl",
    ]

    // "ts" is left out on purpose: it is far more often TypeScript code than video.
    static let videoExtensions: Set<String> = [
        "mov", "mp4", "m4v", "avi", "mkv", "webm", "mts", "m2ts", "3gp", "3g2",
        "mpg", "mpeg", "wmv", "flv",
    ]
}
