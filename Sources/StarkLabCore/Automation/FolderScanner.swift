import Foundation
import UniformTypeIdentifiers

/// Lists the files STARK may open from the folder the user chose.
///
/// Only plain files are listed. Links, hidden files, the insides of app bundles,
/// programs, installers and scripts are all left out, and so is anything that
/// resolves to a place outside the folder.
public enum FolderScanner {
    public enum Failure: Error, Equatable, Sendable {
        case missing
        case unreadable
    }

    public static let defaultDepth = 5
    public static let defaultLimit = 20_000

    private static let keys: [URLResourceKey] = [
        .isRegularFileKey, .isSymbolicLinkKey, .isExecutableKey, .contentTypeKey,
    ]

    public static func scan(
        _ folder: URL, maximumDepth: Int = defaultDepth, maximumFiles: Int = defaultLimit
    ) -> Result<[FileEntry], Failure> {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return .failure(.missing) }

        var hadError = false
        guard let walker = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in hadError = true; return true })
        else { return .failure(.unreadable) }

        let root = folder.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        var entries: [FileEntry] = []
        for case let url as URL in walker {
            if walker.level > maximumDepth { walker.skipDescendants(); continue }
            if entries.count >= maximumFiles { break }
            guard isOpenable(url) else { continue }
            let path = url.resolvingSymlinksInPath().standardizedFileURL.path
            guard path.hasPrefix(root) else { continue }
            entries.append(FileEntry(name: url.lastPathComponent, relativePath: String(path.dropFirst(root.count))))
        }
        if entries.isEmpty, hadError { return .failure(.unreadable) }
        return .success(entries.sorted {
            $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending
        })
    }

    /// A plain file that is neither a link, nor a program, nor a script.
    public static func isOpenable(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: Set(keys)),
              values.isRegularFile == true, values.isSymbolicLink != true,
              !FileSafety.isBlocked(name: url.lastPathComponent) else { return false }
        // A file with no extension that can be run is a program, whatever it is called.
        if url.pathExtension.isEmpty, values.isExecutable == true { return false }
        if let type = values.contentType {
            let dangerous: [UTType] = [.executable, .application, .unixExecutable, .script, .shellScript, .diskImage]
            if dangerous.contains(where: { type.conforms(to: $0) }) { return false }
        }
        return true
    }
}
