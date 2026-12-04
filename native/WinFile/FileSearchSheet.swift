import AppKit
import SwiftUI

struct AdvancedSearchSheet: View {
    let model: BrowserModel
    private let globallyInvoked: Bool
    @State private var savedPreset: SavedSearch?
    @State private var naming = false
    @State private var scopeReselected = false
    @StateObject private var search = FileSearchModel()
    @Environment(\.dismiss) private var dismiss
    @FocusState private var queryFocused: Bool
    @State private var root: URL
    @State private var query: String
    @State private var minimum: String
    @State private var maximum: String
    @State private var useStart: Bool
    @State private var useEnd: Bool
    @State private var start: Date
    @State private var end: Date
    @State private var kind = "all"
    @State private var category = "all"
    @State private var extensions = ""
    @State private var recursive = true
    @State private var showHidden = false
    @State private var includeImageText = false
    @State private var clearingIndex = false
    @State private var includeText = false
    @State private var choosingScope = false
    @State private var showsAdvanced = false
    @State private var selectedIDs = Set<String>()
    @State private var shelfFeedback: String?
    @State private var sortField = SortField.name
    @State private var ascending = true

    init(model: BrowserModel, initialQuery: String? = nil, includeText: Bool = false, globallyInvoked: Bool = false, preset: SavedSearch? = nil) {
        self.globallyInvoked = globallyInvoked
        self.model = model
        _savedPreset = State(initialValue: preset)
        let restored = preset?.request
        let saved = globallyInvoked ? UserDefaults.standard.url(forKey: "GlobalSearch.scope") : nil
        _root = State(initialValue: restored?.root ?? saved ?? model.currentDirectory.flatMap { $0.isFileURL ? $0 : nil } ?? FileSystemService.realHomeDirectory())
        _query = State(initialValue: restored?.query ?? initialQuery ?? model.searchQuery)
        _includeText = State(initialValue: restored?.includeText ?? includeText)
        _recursive = State(initialValue: restored?.recursive ?? true)
        _includeImageText = State(initialValue: restored?.includeImageText ?? false)
        let criteria = restored?.criteria ?? model.searchCriteria
        _minimum = State(initialValue: criteria.minimumBytes.map { String(Double($0) / 1048576) } ?? "")
        _maximum = State(initialValue: criteria.maximumBytes.map { String(Double($0) / 1048576) } ?? "")
        _useStart = State(initialValue: criteria.modifiedAfter != nil)
        _useEnd = State(initialValue: criteria.modifiedBefore != nil)
        _start = State(initialValue: criteria.modifiedAfter ?? Date())
        _end = State(initialValue: criteria.modifiedBefore ?? Date())
        _kind = State(initialValue: criteria.foldersOnly.map { $0 ? "folders" : "files" } ?? "all")
        _category = State(initialValue: criteria.category?.rawValue ?? "all")
        _extensions = State(initialValue: (criteria.extensions ?? []).joined(separator: ", "))
        _showHidden = State(initialValue: restored?.showHidden ?? model.showHidden)
    }

    private func bytes(_ text: String) -> Int64? {
        guard let number = Double(text), number.isFinite, number >= 0,
              number < Double(Int64.max) / 1048576 else { return nil }
        return Int64(number * 1048576)
    }
    private var request: FileSearchRequest {
        FileSearchRequest(root: root, query: query, criteria: FileSearchCriteria(
            minimumBytes: kind == "folders" ? nil : bytes(minimum), maximumBytes: kind == "folders" ? nil : bytes(maximum),
            modifiedAfter: useStart ? Calendar.current.startOfDay(for: start) : nil,
            modifiedBefore: useEnd ? Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: end))?.addingTimeInterval(-0.001) : nil,
            foldersOnly: kind == "all" ? nil : kind == "folders",
            category: kind == "folders" ? nil : FileCategory(rawValue: category),
            extensions: kind == "folders" ? nil : FileSearchCriteria.parseExtensions(extensions)),
            recursive: recursive, showHidden: showHidden, includeText: includeText, includeImageText: includeImageText)
    }
    private var scopeUnavailable: Bool {
        guard let savedPreset, !scopeReselected, root == savedPreset.request.root else { return false }
        return !savedPreset.directory.available
    }
    private var valid: Bool {
        (kind == "folders" || ((minimum.isEmpty || bytes(minimum) != nil) && (maximum.isEmpty || bytes(maximum) != nil)))
            && request.isValid && !scopeUnavailable
    }
    private var results: [FileItem] { search.sortedItems(by: sortField, ascending: ascending, foldersFirst: model.foldersFirst) }
    private var changed: Bool { search.request != nil && search.request != request }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    Text(savedPreset?.name ?? L("search.windowTitle", "搜索文件"))
                        .font(.system(size: 25, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    Button { naming = true } label: {
                        Label(savedPreset == nil ? L("workflow.saveSearch", "保存搜索") : L("workflow.updateSearch", "更新常用搜索"),
                              systemImage: "bookmark")
                    }
                    .buttonStyle(.borderless).foregroundStyle(WorkspaceAppearance.ink)
                    .disabled(!valid).accessibilityIdentifier("search.save")
                }
                queryControls
                HStack(spacing: 12) {
                    scopeControls
                    Divider().frame(height: 14)
                    Toggle(L("search.includeText", "包含正文"), isOn: $includeText)
                        .toggleStyle(.checkbox).accessibilityIdentifier("search.includeText")
                        .fixedSize(horizontal: true, vertical: false)
                        .leafHelp(L("search.textHint", "同时匹配文件名和 2 MB 以内的纯文本正文。"))
                    Spacer(minLength: 6)
                    Button { showsAdvanced.toggle() } label: {
                        Label(advancedFilterCount == 0 ? L("search.moreFilters", "更多条件") : L("search.moreFilterCount", "更多条件（%d）", advancedFilterCount),
                              systemImage: "slider.horizontal.3")
                            .padding(.horizontal, 10).frame(height: 26)
                            .background(WorkspaceAppearance.ink.opacity(0.09), in: Capsule())
                    }
                    .buttonStyle(.plain).foregroundStyle(WorkspaceAppearance.ink)
                    .fixedSize(horizontal: true, vertical: false)
                    .popover(isPresented: $showsAdvanced, arrowEdge: .bottom) { filterPopover }
                    .accessibilityIdentifier("search.filters")
                }.font(.callout)
                if advancedFilterCount > 0 { activeFilters }
                if scopeUnavailable { Text(L("workspace.offline", "目录离线、已移动或已被替换")).font(.callout).foregroundStyle(.orange) }
                if invalidRange { rangeWarning }
            }
            .padding(.horizontal, 24).padding(.vertical, 18)
            .background(LinearGradient(colors: [WorkspaceAppearance.ink.opacity(0.075), WorkspaceAppearance.ink.opacity(0.025)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
            Divider()
            VStack(spacing: 0) {
                resultsHeader.padding(.horizontal, 20).padding(.vertical, 10)
                resultTable
            }
            Divider()
            footer.padding(.horizontal, 22).padding(.vertical, 11)
        }
        .frame(minWidth: 740, idealWidth: 920, maxWidth: 1100, minHeight: 500, idealHeight: 660, maxHeight: 900)
        .background(InterfaceStyle.canvas)
        .onAppear { queryFocused = true; if search.request == nil && valid { runSearch() } }
        .onChange(of: root) { url in if globallyInvoked { UserDefaults.standard.set(url, forKey: "GlobalSearch.scope") } }
        .onChange(of: search.isSearching) { running in
            if !running { selectedIDs.formIntersection(search.report.items.map(\.id)) }
        }
        .onDisappear { search.close() }
        .onExitCommand { dismiss() }
        .sheet(isPresented: $naming) {
            TextInputSheet(titleKey: "workflow.saveSearch", defaultText: savedPreset?.name ?? (query.isEmpty ? root.lastPathComponent : query),
                           commitTitle: L("workflow.save", "保存")) { name in
                guard valid, let ref = WorkflowDirectory(root) else { return }
                let preset = SavedSearch(id: savedPreset?.id ?? UUID(), name: name, directory: ref, request: request)
                SavedWorkflows.shared.save(preset)
                savedPreset = preset
                scopeReselected = false
            }
        }
        .sheet(isPresented: $choosingScope) {
            FolderPickerSheet(initialDirectory: root, title: L("search.chooseScope", "选择搜索范围")) { url in
                root = url; scopeReselected = true; return nil
            }
        }
    }

    private var scopeControls: some View {
        HStack(spacing: 6) {
            Text(L("search.scope", "搜索范围")).foregroundStyle(.secondary)
                .fixedSize(horizontal: true, vertical: false)
            Menu {
                Text(verbatim: FileSystemService.abbreviate(root))
                Divider()
                Button(L("search.chooseScope", "选择搜索范围")) { choosingScope = true }
                Divider()
                Button(L("place.home", "个人文件夹")) { root = FileSystemService.realHomeDirectory(); scopeReselected = true }
                Button(L("place.downloads", "下载")) { root = FileSystemService.realHomeDirectory().appendingPathComponent("Downloads"); scopeReselected = true }
                if let directory = model.currentDirectory, directory.isFileURL {
                    Button(L("search.currentScope", "当前文件夹")) { root = directory; scopeReselected = true }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder").foregroundStyle(WorkspaceAppearance.ink)
                    Text(root == FileSystemService.realHomeDirectory() ? L("place.home", "个人文件夹") : root.lastPathComponent)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            .menuStyle(.borderlessButton)
            .frame(minWidth: 70, idealWidth: 130, maxWidth: 210, alignment: .leading)
            .leafHelp(root.path).accessibilityIdentifier("search.scope")
        }
    }

    private var queryControls: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .medium)).foregroundStyle(WorkspaceAppearance.ink)
            TextField((includeText || includeImageText) ? L("search.textPlaceholder", "输入文件名或正文关键词")
                      : L("search.queryShort", "输入文件名或关键词"), text: $query)
                .font(.system(size: 16)).focused($queryFocused).textFieldStyle(.plain)
                .onSubmit { if valid && (!search.isSearching || changed) { runSearch() } }
                .accessibilityIdentifier("search.query")
            if !query.isEmpty {
                Button {
                    query = ""
                    queryFocused = true
                } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .leafHelp(L("search.clearQuery", "清除关键词")).accessibilityLabel(L("search.clearQuery", "清除关键词"))
            }
            if search.isSearching {
                ProgressView().controlSize(.small)
                Button(L("search.stop", "停止搜索")) { search.stop() }
            }
            if !search.isSearching || changed {
                Button { runSearch() } label: { Text(L("search.start", "搜索")) }
                    .buttonStyle(.borderedProminent).controlSize(.large).tint(WorkspaceAppearance.ink)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!valid).accessibilityIdentifier("search.start")
            }
        }
        .padding(.leading, 14).padding(.trailing, 6).frame(height: 46)
        .background(InterfaceStyle.canvas, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(queryFocused ? WorkspaceAppearance.ink.opacity(0.7) : InterfaceStyle.border)
            .allowsHitTesting(false))
    }

    private var invalidRange: Bool {
        (kind != "folders" && ((!minimum.isEmpty && bytes(minimum) == nil) || (!maximum.isEmpty && bytes(maximum) == nil))) || !request.criteria.isValid
    }

    private var rangeWarning: some View {
        Text(L("search.invalidRange", "请填写有效的非负大小，并确保起始大小和日期不晚于结束值。")).font(.caption).foregroundStyle(.red)
    }

    private var filterPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("search.moreFilters", "更多条件")).font(.headline)
                Spacer()
                Button(L("search.reset", "重置条件")) { reset() }
            }
            Divider()
            filterControls
            Divider()
            Toggle(L("search.ocr.toggle", "识别本地图片文字（PNG / JPEG）"), isOn: $includeImageText)
            Text(L("search.ocr.hint", "在所选范围识别 32 MB 以内的本地 PNG、JPEG，文字索引保存在本机。"))
                .font(.caption).foregroundStyle(.secondary)
            if invalidRange { rangeWarning }
            HStack {
                Button(L("search.ocr.clear", "清除图片文字索引")) {
                    search.resetResults()
                    selectedIDs.removeAll()
                    clearingIndex = true
                    Task {
                        let failure = await Task.detached { () -> String? in
                            do { try ImageTextIndex.shared.clear(); return nil }
                            catch { return error.localizedDescription }
                        }.value
                        shelfFeedback = failure ?? L("search.ocr.cleared", "已清除图片文字索引")
                        clearingIndex = false
                    }
                }.disabled(clearingIndex)
                Spacer()
                Button(L("button.done", "完成")) { showsAdvanced = false }
            }
        }
        .toggleStyle(.checkbox).textFieldStyle(.roundedBorder)
        .padding(18).frame(width: 590)
    }

    private var advancedFilterCount: Int {
        [kind != "all", kind != "folders" && category != "all",
         kind != "folders" && !extensions.trimmingCharacters(in: .whitespaces).isEmpty,
         kind != "folders" && !minimum.isEmpty, kind != "folders" && !maximum.isEmpty,
         useStart, useEnd, !recursive, showHidden, includeImageText].filter { $0 }.count
    }

    private var activeFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if kind != "all" {
                    ActiveFilterChip(title: kind == "folders" ? L("search.folders", "文件夹") : L("search.files", "文件")) { kind = "all" }
                }
                if kind != "folders" {
                    if let selectedCategory = FileCategory(rawValue: category) {
                        ActiveFilterChip(title: selectedCategory.localizedName) { category = "all" }
                    }
                    if !extensions.trimmingCharacters(in: .whitespaces).isEmpty {
                        ActiveFilterChip(title: extensions) { extensions = "" }
                    }
                    if !minimum.isEmpty { ActiveFilterChip(title: "≥ " + minimum + " MB") { minimum = "" } }
                    if !maximum.isEmpty { ActiveFilterChip(title: "≤ " + maximum + " MB") { maximum = "" } }
                }
                if useStart {
                    ActiveFilterChip(title: L("search.after", "修改日期从") + " " + start.formatted(date: .abbreviated, time: .omitted)) { useStart = false }
                }
                if useEnd {
                    ActiveFilterChip(title: L("search.before", "修改日期至") + " " + end.formatted(date: .abbreviated, time: .omitted)) { useEnd = false }
                }
                if includeImageText { ActiveFilterChip(title: L("search.ocr.chip", "图片文字")) { includeImageText = false } }
                if !recursive { ActiveFilterChip(title: L("search.currentOnly", "仅当前文件夹")) { recursive = true } }
                if showHidden { ActiveFilterChip(title: L("settings.showHidden", "显示隐藏文件")) { showHidden = false } }
            }.padding(.vertical, 2)
        }.frame(height: 30)
    }

    private var filterControls: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
            GridRow {
                Text(L("search.entryKind", "对象")).foregroundStyle(.secondary)
                Picker(L("search.entryKind", "对象"), selection: $kind) {
                    Text(L("search.all", "全部")).tag("all")
                    Text(L("search.files", "文件")).tag("files")
                    Text(L("search.folders", "文件夹")).tag("folders")
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            GridRow {
                Text(L("column.type", "类型")).foregroundStyle(.secondary)
                HStack {
                    Picker(L("column.type", "类型"), selection: $category) {
                        Text(L("search.allTypes", "全部类型")).tag("all")
                        ForEach(FileCategory.allCases.filter { $0 != .folder }) { Text($0.localizedName).tag($0.rawValue) }
                    }.labelsHidden().frame(width: 132)
                    TextField(L("search.extensions", "扩展名，如 pdf, zip, jpg"), text: $extensions)
                        .accessibilityIdentifier("search.extensions")
                }.disabled(kind == "folders")
            }
            GridRow {
                Text(L("column.size", "大小")).foregroundStyle(.secondary)
                HStack {
                    TextField(L("search.minimumMB", "最小大小（MB，可留空）"), text: $minimum)
                    Text("–").foregroundStyle(.secondary)
                    TextField(L("search.maximumMB", "最大大小（MB，可留空）"), text: $maximum)
                }.disabled(kind == "folders")
            }
            GridRow {
                Text(L("column.modified", "修改日期")).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Toggle(L("search.from", "从"), isOn: $useStart)
                    DatePicker(L("search.after", "修改日期从"), selection: $start, displayedComponents: .date)
                        .labelsHidden().disabled(!useStart)
                    Toggle(L("search.until", "至"), isOn: $useEnd)
                    DatePicker(L("search.before", "修改日期至"), selection: $end, displayedComponents: .date)
                        .labelsHidden().disabled(!useEnd)
                }
            }
            GridRow {
                Text(L("search.scope", "搜索范围")).foregroundStyle(.secondary)
                HStack(spacing: 18) {
                    Toggle(L("search.recursive", "包含子文件夹"), isOn: $recursive)
                    Toggle(L("settings.showHidden", "显示隐藏文件"), isOn: $showHidden)
                }
            }
        }
    }

    private var resultsHeader: some View {
        HStack(spacing: 9) {
            Text(L("search.resultsTitle", "搜索结果")).font(.headline)
            Text(search.report.items.count.formatted())
                .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(WorkspaceAppearance.ink)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(WorkspaceAppearance.ink.opacity(0.09), in: Capsule())
            Text(search.isSearching ? L("search.scanning", "正在扫描，已检查 %d 项…", search.visited)
                 : L("search.checkedItems", "已检查 %d 项", search.visited))
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            Spacer(minLength: 6)
            if search.canExpand && !changed {
                Button(L("search.expand", "扩大扫描")) { shelfFeedback = nil; search.expand() }
            }
            Menu {
                Picker(L("search.sort", "排序"), selection: $sortField) {
                    Text(L("column.name", "名称")).tag(SortField.name)
                    Text(L("column.size", "大小")).tag(SortField.size)
                    Text(L("column.modified", "修改日期")).tag(SortField.modified)
                }.pickerStyle(.inline)
                Divider()
                Picker(L("search.reverseSort", "反转排序"), selection: $ascending) {
                    Text(L("sort.ascending", "升序")).tag(true)
                    Text(L("search.descending", "降序")).tag(false)
                }.pickerStyle(.inline)
            } label: {
                Label(L("search.sort", "排序") + " · " + sortField.localizedTitle,
                      systemImage: ascending ? "arrow.up" : "arrow.down")
            }
            .menuStyle(.borderlessButton).fixedSize()
            .leafHelp(L("search.sort", "排序")).accessibilityIdentifier("search.sort")
        }
    }

    private var resultTable: some View {
        Table(results, selection: $selectedIDs) {
            TableColumn(L("column.name", "名称")) { item in
                let term = search.request?.query.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                HStack(spacing: 8) {
                    WorkspaceFileGlyph(symbol: item.category.symbol, color: Color(nsColor: item.category.tint))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(highlighted(item.name, term: term)).fontWeight(.medium).lineLimit(1).leafHelp(item.url.path)
                        if let excerpt = search.report.excerpts[item.id] {
                            Text(highlighted((search.report.imageTextMatches.contains(item.id) ? L("search.ocr.prefix", "图片文字 · ") : "") + excerpt, term: term)).font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).leafHelp(excerpt)
                        }
                    }
                }.padding(.vertical, 3)
            }.width(min: 220, ideal: 340)
            TableColumn(L("column.size", "大小")) { Text($0.sizeText).foregroundStyle(.secondary) }.width(85)
            TableColumn(L("column.type", "类型")) { Text($0.category.localizedName) }.width(90)
            TableColumn(L("search.location", "所在文件夹")) { item in
                let folder = item.url.deletingLastPathComponent()
                Text(folderLabel(folder))
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.head).leafHelp(folder.path)
            }.width(min: 120, ideal: 220)
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .environment(\.defaultMinListRowHeight, search.report.excerpts.isEmpty ? 36 : 46)
        .accessibilityIdentifier("search.results")
        .contextMenu(forSelectionType: String.self) { ids in
            if ids.count == 1, let item = search.report.items.first(where: { ids.contains($0.id) }) {
                Button(L("action.open", "打开")) { open(item) }
                Button(L("action.quickLook", "快速预览")) { QuickLookService.shared.show([item.url]) }
                Button(L("search.locate", "在新页签中打开所在文件夹")) { locate(item) }
                Divider()
                Button(L("action.copyPath", "复制完整路径")) { copyPath(item) }
            }
            if !ids.isEmpty {
                Button(L("shelf.add", "加入文件中转区")) { addToShelf(ids) }
            }
        } primaryAction: { ids in
            if ids.count == 1, let item = search.report.items.first(where: { ids.contains($0.id) }) { open(item) }
        }
        .background(TableDoubleClickInstaller { table in
            TableDiagnostics.installDoubleClick(on: table) { row in
                let items = results
                guard items.indices.contains(row) else { return }
                open(items[row])
            }
        }.frame(width: 0, height: 0))
        .overlay {
            if search.report.items.isEmpty { emptyResults }
        }
    }

    private var emptyResults: some View {
        VStack(spacing: 10) {
            if search.isSearching {
                ProgressView().controlSize(.small)
                Text(L("search.searching", "正在搜索…")).font(.headline)
            } else {
                Image(systemName: "doc.text.magnifyingglass").font(.system(size: 27))
                    .foregroundStyle(WorkspaceAppearance.ink).frame(width: 54, height: 54)
                    .background(WorkspaceAppearance.ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 15))
                    .accessibilityHidden(true)
                Text(emptyTitle).font(.headline).lineLimit(2).truncationMode(.middle)
                if search.request == nil {
                    Text(L("search.ready", "选择范围，输入名称或筛选条件后开始搜索。")).font(.callout).foregroundStyle(.secondary)
                } else if search.error == nil && !search.report.cancelled && !search.canExpand {
                    Text(L("search.refineHint", "试试更短的关键词，或换一个文件夹。")).font(.callout).foregroundStyle(.secondary)
                }
                HStack {
                    Button(L("search.chooseScope", "选择搜索范围")) { choosingScope = true }
                    if advancedFilterCount > 0 {
                        Button(L("search.moreFilters", "更多条件")) { showsAdvanced = true }
                    }
                }.padding(.top, 2)
            }
        }
        .padding(20).multilineTextAlignment(.center)
    }

    private var emptyTitle: String {
        if search.error != nil || scopeUnavailable { return L("search.incompleteTitle", "搜索未完成") }
        if search.report.cancelled { return L("search.stopTitle", "搜索已停止") }
        guard !search.canExpand, let term = search.request?.query.trimmingCharacters(in: .whitespacesAndNewlines),
              !term.isEmpty else { return L("search.noResultsTitle", "暂无搜索结果") }
        return L("search.noTermResults", "没有找到与「%@」匹配的文件", term)
    }

    private func folderLabel(_ folder: URL) -> String {
        guard let root = search.report.searchRoot else { return FileSystemService.abbreviate(folder) }
        let path = folder.standardizedFileURL.path
        if path == root.path { return root.lastPathComponent }
        let prefix = root.path == "/" ? "/" : root.path + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : FileSystemService.abbreviate(folder)
    }

    private func highlighted(_ text: String, term: String) -> AttributedString {
        var value = AttributedString(text)
        guard !term.isEmpty else { return value }
        var start = text.startIndex
        while start < text.endIndex,
              let match = text.range(of: term, options: .caseInsensitive, range: start..<text.endIndex, locale: .current),
              !match.isEmpty, let range = Range(match, in: value) {
            value[range].inlinePresentationIntent = .stronglyEmphasized
            value[range].backgroundColor = Color(nsColor: .systemYellow).opacity(0.45)
            start = match.upperBound
        }
        return value
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if changed { Text(L("search.changed", "条件已更改，点击搜索以更新结果。")).font(.caption).foregroundStyle(.orange) }
            if let error = search.error { Text(error).font(.caption).foregroundStyle(.orange) }
            if !search.isSearching && search.report.cancelled { Text(L("search.stopped", "搜索已停止，显示已找到的结果。")).font(.caption).foregroundStyle(.secondary) }
            if !search.isSearching && (search.report.limitReached || search.report.visitLimitReached) {
                Text(L("search.limited", "已达到本轮扫描上限，结果不完整。可扩大扫描，或缩小范围、增加条件。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let shelfFeedback { Text(shelfFeedback).font(.caption).foregroundStyle(.secondary) }
            HStack {
                if !selectedIDs.isEmpty {
                    Text(L("shelf.selection", "已选 %d 项", selectedIDs.count))
                        .font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(WorkspaceAppearance.ink)
                    Divider().frame(height: 16)
                    if selectedIDs.count == 1, let item = search.report.items.first(where: { selectedIDs.contains($0.id) }) {
                        Button { QuickLookService.shared.show([item.url]) } label: {
                            Label(L("action.quickLook", "快速预览"), systemImage: "eye")
                        }
                        Button { locate(item) } label: {
                            Label(L("action.openContainingFolder", "打开所在文件夹"), systemImage: "folder")
                        }
                        .leafHelp(L("search.locate", "在新页签中打开所在文件夹"))
                    }
                    Button { addToShelf(selectedIDs) } label: {
                        Label(L("shelf.add", "加入文件中转区"), systemImage: "tray.and.arrow.down")
                    }.accessibilityIdentifier("search.addToShelf")
                } else if !search.report.items.isEmpty {
                    Text(L("search.resultHint", "双击打开文件，按住 ⌘ 可多选。")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button(L("search.close", "关闭")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
    }
    private func addToShelf(_ ids: Set<String>) {
        let urls = results.filter { ids.contains($0.id) }.map(\.url)
        FileShelfStore.shared.add(urls) { result in
            shelfFeedback = result.cancelled ? nil : result.message
        }
    }
    private func runSearch() {
        guard valid else { return }
        selectedIDs.removeAll()
        shelfFeedback = nil
        search.search(request)
    }
    private func reset() {
        query = ""; minimum = ""; maximum = ""; useStart = false; useEnd = false
        kind = "all"; category = "all"; extensions = ""; recursive = true; showHidden = false; includeText = false; includeImageText = false
    }
    private func copyPath(_ item: FileItem) {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(item.url.path, forType: .string)
    }
    private func open(_ item: FileItem) {
        if globallyInvoked { GlobalFileSearch.shared.keepFocusForResult() }
        if item.isDirectory && !(item.isBundle && item.url.pathExtension.lowercased() == "app") {
            dismiss()
            DispatchQueue.main.async { model.tabManager?.newTab(startDirectory: item.url) }
        } else {
            if globallyInvoked { dismiss() }
            model.activate(item)
        }
    }
    private func locate(_ item: FileItem) {
        if globallyInvoked { GlobalFileSearch.shared.keepFocusForResult() }
        dismiss()
        DispatchQueue.main.async { model.openContainingFolder(of: item.url, inNewTab: true) }
    }
}
