import Foundation

struct FolderDisplay: Codable, Equatable {
    var layout: String
    var sort: String
    var ascending: Bool
    var foldersFirst: Bool
    var density: GridDensity?

    static var defaults: FolderDisplay {
        let store = UserDefaults.standard
        return FolderDisplay(layout: store.string(forKey: "ViewLayout") ?? ViewLayout.details.rawValue,
                             sort: store.string(forKey: "SortField") ?? SortField.name.rawValue,
                             ascending: store.object(forKey: "SortAscending") as? Bool ?? true,
                             foldersFirst: store.object(forKey: "SortFoldersFirst") as? Bool ?? true,
                             density: .preferred)
    }
}

struct SavedBrowserTab: Codable {
    var underlyingDisplay: FolderDisplay?
    var kind: String
    var path: String?
    var category: String?
    var sort: String
    var ascending: Bool
    var foldersFirst: Bool?
    var density: GridDensity?
    var layout: String
    var query: String
    var hidden: Bool?
    var pinned: Bool?
    var wechat: WeChatFilterState?
    var software: String?
    var cleanupSection: CleanupSection?
    var criteria: FileSearchCriteria?

    @MainActor init(model: BrowserModel) {
        underlyingDisplay = model.underlyingDisplay
        sort = model.sortField.rawValue
        ascending = model.sortAscendingFlag
        foldersFirst = model.foldersFirst
        density = model.gridDensity
        layout = model.layoutRaw
        query = model.isSearching ? model.searchQuery : ""
        hidden = model.showHidden
        wechat = model.isWeChatCleanupView ? model.weChatCleanup.filterState : nil
        software = model.isWeChatCleanupView ? model.softwareCleanup.softwareIDForSession : nil
        cleanupSection = model.isCleanupView ? model.cleanupSection : nil
        criteria = model.isSearching ? model.searchCriteria : nil
        switch model.selection {
        case .folder(let url) where url.isFileURL: kind = "folder"; path = url.path
        case .category(let value): kind = "category"; category = value.rawValue
        case .finderTag(let value): kind = "tag"; category = String(value.rawValue)
        case .thisPC: kind = "thisPC"
        case .applications: kind = "applications"
        case .appData: kind = "appData"
        case .fileShelf: kind = "fileShelf"
        case .weChatCleanup, .storageCleanup: kind = "storageCleanup"
        default: kind = "home"
        }
    }

    @MainActor func apply(to model: BrowserModel) {
        if let hidden { model.showHidden = hidden }
        model.restoreTabDisplay(underlyingDisplay ?? FolderDisplay(layout: layout, sort: sort, ascending: ascending,
                                                                   foldersFirst: foldersFirst ?? model.foldersFirst,
                                                                   density: density))
        if destination == .weChatCleanup {
            model.softwareCleanup.restoreSoftwareSelection(software ?? "wechat")
            model.weChatCleanup.restoreFilters(wechat)
        }
        model.searchCriteria = criteria ?? FileSearchCriteria()
        model.navigate(to: destination)
        if kind == "folder", model.currentDirectory != nil, !query.isEmpty || model.searchCriteria.isActive {
            model.search(query)
        }
    }
    var destination: SidebarSelection {
        switch kind {
        case "folder":
            guard let path else { return .home }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else { return .home }
            return .folder(URL(fileURLWithPath: path))
        case "category": return FileCategory(rawValue: category ?? "").map { .category($0) } ?? .home
        case "tag": return Int(category ?? "").flatMap(FinderTagColor.init(rawValue:)).map { .finderTag($0) } ?? .home
        case "thisPC": return .thisPC
        case "applications": return .applications
        case "appData": return .appData
        case "fileShelf": return .fileShelf
        case "wechat": return .weChatCleanup
        case "storageCleanup": return cleanupSection == .software ? .weChatCleanup : .storageCleanup
        default: return .home
        }
    }
}

/// Index into the saved tab list, since tab IDs are recreated on launch.
struct SavedSplitGroup: Codable {
    var indices: [Int]
    var axis: String
    var color: String
    var ratios: [String: CGFloat]
}

struct SavedBrowserSession: Codable {
    var version = 1
    var tabs: [SavedBrowserTab]
    var activeIndex: Int
    var splitGroups: [SavedSplitGroup]?

    @MainActor func restoredGroups(for tabs: [WinFileTab]) -> [BrowserSplitGroup] {
        var used = Set<Int>()
        return (splitGroups ?? []).compactMap { group in
            let indices = group.indices
            guard (2...TabManager.maximumSplitTabs).contains(indices.count),
                  indices.allSatisfy(tabs.indices.contains), Set(indices).count == indices.count,
                  used.isDisjoint(with: indices) else { return nil }
            used.formUnion(indices)
            return BrowserSplitGroup(tabIDs: indices.map { tabs[$0].id },
                                     axis: BrowserSplitAxis(rawValue: group.axis) ?? .sideBySide,
                                     color: BrowserSplitColor(rawValue: group.color) ?? .standard,
                                     ratios: group.ratios.filter { $0.value > 0 && $0.value < 1 })
        }
    }
}

@MainActor
final class BrowserSessionStore {
    static let shared = BrowserSessionStore(defaults: .standard)
    static let key = "BrowserSession.v1"
    private let defaults: UserDefaults
    init(defaults: UserDefaults) { self.defaults = defaults }
    func load() -> SavedBrowserSession? {
        guard let data = defaults.data(forKey: Self.key),
              let saved = try? JSONDecoder().decode(SavedBrowserSession.self, from: data),
              saved.version == 1, !saved.tabs.isEmpty, saved.tabs.count <= 30 else { return nil }
        return saved
    }
    func save(tabs: [WinFileTab], activeID: UUID?, splitGroups: [BrowserSplitGroup] = []) {
        // Reserve space for the whole active split even when it straddles the limit.
        let priority = Set(activeID.map { id in
            splitGroups.first { $0.tabIDs.contains(id) }?.tabIDs ?? [id]
        } ?? [])
        let others = tabs.lazy.filter { !priority.contains($0.id) }.prefix(30 - priority.count)
        let selected = priority.union(others.map(\.id))
        let kept = tabs.filter { selected.contains($0.id) }
        let indices = Dictionary(uniqueKeysWithValues: kept.enumerated().map { ($0.element.id, $0.offset) })
        let groups = splitGroups.compactMap { group -> SavedSplitGroup? in
            let members = group.tabIDs.compactMap { indices[$0] }
            guard members.count >= 2 else { return nil }
            return SavedSplitGroup(indices: members, axis: group.axis.rawValue,
                                   color: group.color.rawValue, ratios: group.ratios)
        }
        let saved = SavedBrowserSession(tabs: kept.map { tab in
            var saved = SavedBrowserTab(model: tab.model); saved.pinned = tab.isPinned; return saved
        },
                                       activeIndex: kept.firstIndex { $0.id == activeID } ?? 0,
                                       splitGroups: groups.isEmpty ? nil : groups)
        guard let data = try? JSONEncoder().encode(saved) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
