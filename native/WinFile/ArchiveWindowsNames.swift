import Foundation

extension ArchiveService {
    private static let prohibitedWindowsCharacters = CharacterSet(charactersIn: "<>:\"/\\|?*")
        .union(CharacterSet(charactersIn: Unicode.Scalar(0)!...Unicode.Scalar(31)!))
    private static let reservedWindowsNames: Set<String> = {
        var names: Set<String> = ["CON", "PRN", "AUX", "NUL"]
        for digit in "123456789¹²³" {
            names.insert("COM" + String(digit))
            names.insert("LPT" + String(digit))
        }
        return names
    }()

    static func validateWindowsComponent(_ name: String, path: String) throws {
        let reason: String
        if name.rangeOfCharacter(from: prohibitedWindowsCharacters) != nil {
            reason = L("archive.windows.characters", "含有 Windows 禁用的字符")
        } else if name.hasSuffix(".") || name.hasSuffix(" ") {
            reason = L("archive.windows.trailing", "以空格或句点结尾")
        } else {
            var stem = name.prefix { $0 != "." }
            while stem.last == " " { stem.removeLast() }
            guard reservedWindowsNames.contains(stem.uppercased()) else { return }
            reason = L("archive.windows.device", "使用了 Windows 保留的设备名")
        }
        throw ArchiveError.windowsName(path: path, reason: reason)
    }

    // Inspect the same relative layout passed to zip. Links are archived as links (-y).
    static func validateWindowsInputs(at base: URL, names: [String], cancellation: ScanCancellation) throws {
        let fm = FileManager.default
        var pending: [(directory: URL, prefix: String)] = []
        func inspect(_ siblings: [String], in directory: URL, prefix: String) throws {
            var seen: [String: String] = [:]
            for name in siblings where !isMacMetadataName(name) {
                try checkCancellation(cancellation)
                let path = prefix + name
                try validateWindowsComponent(name, path: path)
                let key = name.lowercased()
                if let previous = seen[key] {
                    if previous == name { continue }
                    throw ArchiveError.windowsName(path: path, reason: L("archive.windows.collision", "与同一目录下的“%@”大小写冲突", previous))
                }
                seen[key] = name
                let url = directory.appendingPathComponent(name)
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if values.isDirectory == true && values.isSymbolicLink != true {
                    pending.append((url, path + "/"))
                }
            }
        }
        try inspect(names, in: base, prefix: "")
        while let next = pending.popLast() {
            try checkCancellation(cancellation)
            try inspect(fm.contentsOfDirectory(atPath: next.directory.path), in: next.directory, prefix: next.prefix)
        }
    }
}
