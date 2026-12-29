import Foundation

/// A drive that DeDupe has scanned before.
public struct RememberedDrive: Sendable, Identifiable, Hashable {
    /// The drive's own identifier, which survives renaming.
    public let id: String
    public let name: String
    public let isExternal: Bool
    public let lastSeen: Date
    public let fileCount: Int
    /// Files whose contents are known, so that copies of them can be recognised.
    public let knownFileCount: Int
}

/// Where a copy was the last time its drive was scanned.
public struct RememberedCopy: Sendable, Hashable {
    public let driveID: String
    public let driveName: String
    /// The path from the top of the drive.
    public let path: String
    public let lastSeen: Date
}

/// Remembers scanned files, so that DeDupe knows what is on a drive that isn't plugged in.
/// Everything is stored in one file on this Mac.
public final class Catalogue: @unchecked Sendable {
    // All use of the database goes through the lock, which is what makes this class Sendable.
    private let lock = NSLock()
    private let database: Database

    /// Opens the catalogue in the app's own storage folder, creating it if needed.
    public static func openDefault() throws -> Catalogue {
        let folder = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil,
            create: true
        ).appendingPathComponent("DeDupe", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try Catalogue(path: folder.appendingPathComponent("Catalogue.sqlite").path)
    }

    init(path: String) throws {
        database = try Database(path: path)
        try database.run("PRAGMA journal_mode = WAL")
        try database.run("PRAGMA synchronous = NORMAL")
        var version: Int64 = 0
        try database.run("PRAGMA user_version") { version = $0.integer(0) }
        guard version <= 1 else {
            throw DatabaseError(message: "The catalogue was made by a newer version of DeDupe.")
        }
        try database.transaction {
            try database.run(
                """
                CREATE TABLE IF NOT EXISTS drives (
                    id TEXT PRIMARY KEY, name TEXT NOT NULL, is_external INTEGER NOT NULL,
                    last_seen REAL NOT NULL
                )
                """)
            try database.run(
                """
                CREATE TABLE IF NOT EXISTS files (
                    drive_id TEXT NOT NULL, path TEXT NOT NULL, size INTEGER NOT NULL,
                    modified REAL NOT NULL, inode INTEGER NOT NULL, hash BLOB,
                    last_seen REAL NOT NULL, PRIMARY KEY (drive_id, path)
                ) WITHOUT ROWID
                """)
            try database.run("CREATE INDEX IF NOT EXISTS files_by_hash ON files (hash)")
            try database.run("PRAGMA user_version = 1")
        }
    }

    // MARK: Reading

    public func drives() throws -> [RememberedDrive] {
        try lock.withLock {
            var drives: [RememberedDrive] = []
            try database.run(
                """
                SELECT id, name, is_external, drives.last_seen, COUNT(path), COUNT(hash)
                FROM drives LEFT JOIN files ON drive_id = id
                GROUP BY id ORDER BY name COLLATE NOCASE
                """
            ) { row in
                drives.append(
                    RememberedDrive(
                        id: row.text(0), name: row.text(1), isExternal: row.integer(2) != 0,
                        lastSeen: Date(timeIntervalSinceReferenceDate: row.real(3)),
                        fileCount: Int(row.integer(4)), knownFileCount: Int(row.integer(5))))
            }
            return drives
        }
    }

    /// The hash from an earlier scan, if the file hasn't changed since.
    func hash(of file: MediaFile, on drive: Drive) throws -> Data? {
        guard let id = drive.uuid else { return nil }
        return try lock.withLock {
            var hash: Data?
            try database.run(
                """
                SELECT hash FROM files
                WHERE drive_id = ? AND path = ? AND size = ? AND modified = ? AND inode = ?
                """,
                [
                    .text(id), .text(drive.relativePath(file.url.path)), .integer(file.size),
                    .real(file.modified.timeIntervalSinceReferenceDate),
                    .integer(Int64(bitPattern: file.identity.inode)),
                ]
            ) { hash = $0.blob(0) }
            return hash
        }
    }

    /// The sizes of files that could be recognised on drives other than the given ones.
    func knownSizes(excludingDrives excluded: Set<String>) throws -> Set<Int64> {
        try lock.withLock {
            var sizes: Set<Int64> = []
            try database.run("SELECT DISTINCT drive_id, size FROM files WHERE hash IS NOT NULL") {
                if !excluded.contains($0.text(0)) { sizes.insert($0.integer(1)) }
            }
            return sizes
        }
    }

    func copies(withHash hash: Data, excludingDrives excluded: Set<String>) throws
        -> [RememberedCopy]
    {
        try lock.withLock {
            var copies: [RememberedCopy] = []
            try database.run(
                """
                SELECT drive_id, name, path, files.last_seen FROM files JOIN drives ON id = drive_id
                WHERE hash = ? ORDER BY files.last_seen DESC, path
                """, [.blob(hash)]
            ) { row in
                guard !excluded.contains(row.text(0)) else { return }
                copies.append(
                    RememberedCopy(
                        driveID: row.text(0), driveName: row.text(1), path: row.text(2),
                        lastSeen: Date(timeIntervalSinceReferenceDate: row.real(3))))
            }
            return copies
        }
    }

    // MARK: Writing

    /// Saves files found on a drive. A hash that is already known is kept if the file is unchanged.
    /// - Parameter scannedFolders: Folders that were read completely. Files remembered from
    ///   inside them that weren't found this time are forgotten.
    func record(
        _ files: [(file: MediaFile, hash: Data?)], on drive: Drive,
        scannedFolders: [String] = [], at date: Date = Date()
    ) throws {
        guard let id = drive.uuid else { return }
        let now = SQLValue.real(date.timeIntervalSinceReferenceDate)
        try lock.withLock {
            try database.transaction {
                try database.run(
                    """
                    INSERT INTO drives VALUES (?, ?, ?, ?) ON CONFLICT (id) DO UPDATE SET
                    name = excluded.name, is_external = excluded.is_external,
                    last_seen = excluded.last_seen
                    """, [.text(id), .text(drive.name), .integer(drive.isExternal ? 1 : 0), now])
                for (file, hash) in files {
                    try database.run(
                        """
                        INSERT INTO files VALUES (?, ?, ?, ?, ?, ?, ?)
                        ON CONFLICT (drive_id, path) DO UPDATE SET
                        hash = CASE
                            WHEN excluded.hash IS NOT NULL THEN excluded.hash
                            WHEN size = excluded.size AND modified = excluded.modified
                                AND inode = excluded.inode THEN hash
                            ELSE NULL END,
                        size = excluded.size, modified = excluded.modified,
                        inode = excluded.inode, last_seen = excluded.last_seen
                        """,
                        [
                            .text(id), .text(drive.relativePath(file.url.path)),
                            .integer(file.size),
                            .real(file.modified.timeIntervalSinceReferenceDate),
                            .integer(Int64(bitPattern: file.identity.inode)),
                            hash.map(SQLValue.blob) ?? .null, now,
                        ])
                }
                for folder in scannedFolders {
                    let relative = drive.relativePath(folder)
                    let prefix = SQLValue.text(relative.hasSuffix("/") ? relative : relative + "/")
                    try database.run(
                        """
                        DELETE FROM files WHERE drive_id = ? AND last_seen < ?
                        AND substr(path, 1, length(?)) = ?
                        """, [.text(id), now, prefix, prefix])
                }
            }
        }
    }

    /// Forgets files that were moved to the Trash.
    func forget(_ files: [MediaFile], on drive: Drive) throws {
        guard let id = drive.uuid else { return }
        try lock.withLock {
            try database.transaction {
                for file in files {
                    try database.run(
                        "DELETE FROM files WHERE drive_id = ? AND path = ?",
                        [.text(id), .text(drive.relativePath(file.url.path))])
                }
            }
        }
    }

    public func forgetDrive(_ id: String) throws {
        try lock.withLock {
            try database.transaction {
                try database.run("DELETE FROM files WHERE drive_id = ?", [.text(id)])
                try database.run("DELETE FROM drives WHERE id = ?", [.text(id)])
            }
        }
    }
}
