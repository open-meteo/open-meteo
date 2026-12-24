import Logging

/// Confined to the filesystem actor and shared across scans, listings and directory evictions.
final class OmDirectoryWarnings {
    private enum UnmappedName: Hashable {
        case file(String)
        case directory(String)
    }

    private var names = [String: Set<UnmappedName>]()
    let logger: Logger

    init(logger: Logger) {
        self.logger = logger
    }

    fileprivate func unmappedFile(_ name: String, prefix: String) {
        guard names[prefix, default: []].insert(.file(name)).inserted else { return }
        logger.warning("Ignoring unmapped file \(prefix)\(name)")
    }

    fileprivate func unmappedDirectory(_ name: String, prefix: String) {
        guard names[prefix, default: []].insert(.directory(name)).inserted else { return }
        logger.warning("Ignoring unmapped directory \(prefix)\(name)/")
    }
}

extension OmDirectory {
    func mappedChild(_ name: String, warnings: OmDirectoryWarnings) -> (any OmDirectory)? {
        guard let child = child(name, create: true) else {
            warnings.unmappedDirectory(name, prefix: state.prefix)
            return nil
        }
        return child
    }

    func lookup(_ name: String, warnings: OmDirectoryWarnings) -> (key: FileKey, entry: OmFileEntry<Void>?)? {
        guard let key = fileKey(name) else {
            warnings.unmappedFile(name, prefix: state.prefix)
            return nil
        }
        return (key, getFile(for: key))
    }
}
