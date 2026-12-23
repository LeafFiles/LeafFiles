import CoreServices
import SwiftUI

enum FinderTagColor: Int, CaseIterable {
    case red = 6, orange = 7, yellow = 5, green = 2, blue = 4, purple = 3, gray = 1, all = 0

    var color: Color {
        switch self {
        case .red: return .red
        case .orange: return .orange
        case .yellow: return .yellow
        case .green: return .green
        case .blue: return .blue
        case .purple: return .purple
        case .gray: return .gray
        case .all: return .secondary
        }
    }
    var title: String {
        switch self {
        case .red: return L("tags.red", "红色")
        case .orange: return L("tags.orange", "橙色")
        case .yellow: return L("tags.yellow", "黄色")
        case .green: return L("tags.green", "绿色")
        case .blue: return L("tags.blue", "蓝色")
        case .purple: return L("tags.purple", "紫色")
        case .gray: return L("tags.gray", "灰色")
        case .all: return L("tags.all", "所有标签")
        }
    }
    @MainActor var standardTag: String {
        let names = NSWorkspace.shared.fileLabels
        let name = names.indices.contains(rawValue) && !names[rawValue].isEmpty ? names[rawValue] : title
        return "\(name)\n\(rawValue)"
    }
}

enum FinderTags {
    // URLResourceValues.tagNames strips the color suffix. Preserve the complete
    // Finder strings (including custom tags) when editing individual labels.
    private static let key = "com.apple.metadata:_kMDItemUserTags"

    static func color(of tag: String) -> FinderTagColor? {
        guard let suffix = tag.lastIndex(of: "\n"), let index = Int(tag[tag.index(after: suffix)...]),
              index != 0 else { return nil }
        return FinderTagColor(rawValue: index)
    }
    static func read(_ url: URL) throws -> [String] {
        let length = getxattr(url.path, key, nil, 0, 0, XATTR_NOFOLLOW)
        if length < 0 && errno == ENOATTR { return [] }
        guard length > 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        var data = Data(count: length)
        let count = data.withUnsafeMutableBytes { getxattr(url.path, key, $0.baseAddress, length, 0, XATTR_NOFOLLOW) }
        guard count == length else { throw CocoaError(.fileReadUnknown) }
        return try PropertyListDecoder().decode([String].self, from: data)
    }

    static func change(_ tag: String, on url: URL, add: Bool) throws {
        var tags = try read(url)
        guard tags.contains(tag) != add else { return }
        // Finder identifies a tag by name. Never duplicate a custom tag that
        // already has the same name but a different color.
        if add, tags.contains(where: { $0.prefix { $0 != "\n" } == tag.prefix { $0 != "\n" } }) { return }
        if add { tags.append(tag) } else { tags.removeAll { $0 == tag } }
        let result: Int32
        if tags.isEmpty {
            result = removexattr(url.path, key, XATTR_NOFOLLOW)
        } else {
            let data = try PropertyListEncoder().encode(tags)
            result = data.withUnsafeBytes { setxattr(url.path, key, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW) }
        }
        guard result == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
    }

    static func matches(_ filter: FinderTagColor, recent: Set<URL>, cancelled: () -> Bool) -> [FileItem] {
        var candidates = recent
        // Include recent edits immediately, even before Spotlight indexes them.
        if let query = MDQueryCreate(nil, "kMDItemUserTags == \"*\"" as CFString, nil, nil) {
            MDQuerySetSearchScope(query, [kMDQueryScopeComputer!] as CFArray, 0)
            if MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) {
                for i in 0..<MDQueryGetResultCount(query) {
                    if cancelled() { return [] }
                    guard let raw = MDQueryGetResultAtIndex(query, i) else { continue }
                    let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
                    if let path = MDItemCopyAttribute(item, kMDItemPath) as? String {
                        candidates.insert(URL(fileURLWithPath: path))
                    }
                }
            }
        }
        var seen = Set<String>()
        var items: [FileItem] = []
        for url in candidates {
            if cancelled() { return [] }
            guard let tags = try? read(url), !tags.isEmpty,
                  filter == .all || tags.contains(where: { color(of: $0) == filter }),
                  let item = FileItem(url: url, resourceKeys: FileSystemService.resourceKeys, showHidden: true),
                  seen.insert(item.id).inserted else { continue }
            items.append(item)
        }
        return items
    }
}

struct FinderTagMenu: View {
    let urls: [URL]
    @ObservedObject var model: BrowserModel
    var body: some View {
        Menu(L("tags.title", "标签")) {
            let current = urls.first.flatMap { try? FinderTags.read($0) } ?? []
            let standard = FinderTagColor.allCases.dropLast().map(\.standardTag)
            ForEach(FinderTagColor.allCases.dropLast(), id: \.self) { color in
                let tag = color.standardTag
                let remove = urls.count == 1 && current.contains(tag)
                Button { model.editTag(tag, urls: urls, add: !remove) } label: {
                    Label {
                        Text(remove ? L("tags.remove", "移除「%@」", color.title) : color.title)
                    } icon: {
                        Image(systemName: "circle.fill").foregroundStyle(color.color)
                    }
                }
            }
            Divider()
            Button(L("tags.new", "添加自定义标签…")) { promptForTag() }
            let removable = urls.count > 1 ? Set(current + standard) : Set(current).subtracting(standard)
            if !removable.isEmpty {
                ForEach(removable.sorted(), id: \.self) { tag in
                    Button(L("tags.remove", "移除「%@」", String(tag.prefix { $0 != "\n" }))) {
                        model.editTag(tag, urls: urls, add: false)
                    }
                }
            }
        }
    }

    @MainActor private func promptForTag() {
        let alert = NSAlert()
        alert.messageText = L("tags.new", "添加自定义标签…")
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        input.placeholderString = L("tags.name", "标签名称")
        alert.accessoryView = input
        alert.window.initialFirstResponder = input
        alert.addButton(withTitle: L("button.ok", "好"))
        alert.addButton(withTitle: L("button.cancel", "取消"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains(where: \.isNewline) else { return }
        model.editTag(name, urls: urls, add: true)
    }
}

struct FinderTagDots: View {
    let item: FileItem
    @State private var labels: [String] = []
    var body: some View {
        HStack(spacing: -2) {
            ForEach(Array(labels.prefix(3).enumerated()), id: \.offset) { _, tag in
                Circle().fill(FinderTags.color(of: tag)?.color ?? .secondary)
                    .frame(width: 9, height: 9)
            }
        }
        .help(labels.map { String($0.prefix { $0 != "\n" }) }.joined(separator: ", "))
        .task(id: item.id) {
            let url = item.url
            let tags = await Task.detached(priority: .utility) { (try? FinderTags.read(url)) ?? [] }.value
            if !Task.isCancelled { labels = tags }
        }
    }
}
