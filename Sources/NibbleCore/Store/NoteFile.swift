import Foundation

/// Reading and writing note files without losing anything that is in them.
enum NoteFile {
    enum Contents: Equatable {
        case missing
        case text(String)
        /// Bytes that aren't UTF-8 text.
        case notText(Data)
        /// There is a file, but it can't be read (permissions, a cloud file that isn't available…).
        case unreadable(String)
    }

    static func read(_ url: URL) -> Contents {
        do {
            let d = try Data(contentsOf: url)
            return String(data: d, encoding: .utf8).map(Contents.text) ?? .notText(d)
        } catch {
            return FileManager.default.fileExists(atPath: url.path) ? .unreadable(error.localizedDescription) : .missing
        }
    }

    /// Text for lists and search: undecodable bytes show as replacement characters.
    static func displayText(_ url: URL) -> String {
        switch read(url) {
        case .text(let t): t
        case .notText(let d): String(decoding: d, as: UTF8.self)
        case .missing, .unreadable: ""
        }
    }

    /// Atomic write. It replaces the file, which would drop its creation date (Date Created sort)
    /// and extended attributes (Finder tags, comments), so both are put back.
    static func write(_ text: String, to url: URL) throws {
        let created = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate
        let attributes = extendedAttributes(url)
        try text.write(to: url, atomically: true, encoding: .utf8)
        if let created {
            var v = URLResourceValues(); v.creationDate = created
            var u = url; try? u.setResourceValues(v)
        }
        for (name, value) in attributes {
            // The write sets this one itself, for the new contents.
            if name == "com.apple.TextEncoding" { continue }
            _ = value.withUnsafeBytes { setxattr(url.path, name, $0.baseAddress, value.count, 0, XATTR_NOFOLLOW) }
        }
    }

    private static func extendedAttributes(_ url: URL) -> [(String, Data)] {
        let path = url.path
        let size = listxattr(path, nil, 0, XATTR_NOFOLLOW)
        guard size > 0 else { return [] }
        var names = [UInt8](repeating: 0, count: size)
        let got = names.withUnsafeMutableBytes { listxattr(path, $0.baseAddress?.assumingMemoryBound(to: CChar.self), size, XATTR_NOFOLLOW) }
        guard got > 0 else { return [] }
        return names[..<got].split(separator: 0).compactMap { raw in
            let name = String(decoding: raw, as: UTF8.self)
            let n = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
            guard n >= 0 else { return nil }
            var value = Data(count: n)
            let read = value.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, n, 0, XATTR_NOFOLLOW) }
            return read == n ? (name, value) : nil
        }
    }
}

/// A workspace's own folders (`.nibble`, `.trash`). A shared or downloaded folder can contain
/// anything, so nothing in them may lead outside the workspace.
enum WorkspaceFolder {
    /// False when `name` is a symbolic link (which would send our writes somewhere else).
    static func isSafe(_ name: String, in ws: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: ws.appendingPathComponent(name).path)) == nil
    }

    /// A plain file or folder name: one path component that isn't hidden, `.` or `..`.
    static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\0")
    }

    /// Moves a file we can't decode out of the way (`state.damaged-….json`) so saving a fresh one
    /// doesn't destroy it.
    static func setAsideIfDamaged(_ url: URL, isValid: (Data) -> Bool) {
        guard let d = try? Data(contentsOf: url), !isValid(d) else { return }
        let base = url.deletingPathExtension().lastPathComponent
        let to = url.deletingLastPathComponent().appendingPathComponent("\(base).damaged-\(UUID().uuidString.prefix(8)).\(url.pathExtension)")
        try? FileManager.default.moveItem(at: url, to: to)
    }
}
