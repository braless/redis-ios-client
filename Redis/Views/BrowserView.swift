import SwiftUI

struct BrowserView: View {
    @EnvironmentObject var store: RedisStore
    @State private var showingCreate = false
    @State private var showingDBPicker = false
    @State private var editMode: EditMode = .inactive
    @State private var selectedKeys: Set<String> = []
    @State private var expandedFolders: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                if store.isLoadingKeys && store.keys.isEmpty {
                    ProgressView("加载中…")
                } else if store.groupedKeys.isEmpty {
                    ContentUnavailableView {
                        Label(store.searchText.isEmpty ? "暂无 Key" : "没有匹配结果", systemImage: "tray")
                    } description: {
                        Text(store.searchText.isEmpty ? "点击右上角 + 创建你的第一个 Key" : "试试其他关键词")
                    }
                } else {
                    ForEach(store.groupedKeys) { node in
                        switch node {
                        case .folder(let folder):
                            KeyFolderRow(
                                folder: folder,
                                expandedFolders: $expandedFolders,
                                selectedKeys: $selectedKeys,
                                editMode: editMode
                            )
                        case .key(let key):
                            keyRow(for: key)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color(uiColor: .systemGroupedBackground))
            .searchable(text: $store.searchText, prompt: "搜索 Key")
            .refreshable { await store.refreshKeys() }
            .navigationTitle("Redis")
            .navigationDestination(for: RedisKeyInfo.self) { key in
                KeyDetailView(key: key)
            }
            .toolbar { toolbarContent }
            .sheet(isPresented: $showingCreate) { CreateKeyView() }
            .sheet(isPresented: $showingDBPicker) { DatabasePickerView() }
            .overlay(alignment: .bottom) {
                if let msg = store.successMessage {
                    Text(msg)
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 20)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.default, value: store.successMessage)
            .alert("错误", isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { store.errorMessage = nil }
            } message: {
                Text(store.errorMessage ?? "")
            }
            .environment(\.editMode, $editMode)
        }
    }

    @ViewBuilder
    private func keyRow(for key: RedisKeyInfo) -> some View {
        if editMode == .active {
            KeyRow(key: key, selectedKeys: $selectedKeys, editMode: editMode)
        } else {
            NavigationLink(value: key) {
                KeyRow(key: key, selectedKeys: $selectedKeys, editMode: editMode)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Menu {
                Section {
                    Label("\(store.totalKeys) 个 Key", systemImage: "key.horizontal")
                    Label("数据库 \(store.currentDB)", systemImage: "database")
                }
                Divider()
                Button { showingDBPicker = true } label: {
                    Label("切换数据库", systemImage: "externaldrive")
                }
                Button(role: .destructive) {
                    store.disconnect()
                } label: {
                    Label("断开连接", systemImage: "rectangle.portrait.and.arrow.right")
                }
            } label: {
                Image(systemName: "line.horizontal.3")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.red)
            }
            .buttonStyle(.plain)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Picker("排序", selection: $store.sortMode) {
                    ForEach(KeySortMode.allCases, id: \.self) { mode in
                        Label(mode.label, systemImage: mode == store.sortMode ? "checkmark" : "")
                    }
                }
                Divider()
                Button { editMode = editMode == .active ? .inactive : .active } label: {
                    Label(editMode == .active ? "完成" : "多选", systemImage: "checkmark.circle")
                }
                if !selectedKeys.isEmpty {
                    Button(role: .destructive) {
                        Task { await store.deleteKeys(Array(selectedKeys)); selectedKeys.removeAll(); editMode = .inactive }
                    } label: {
                        Label("删除 \(selectedKeys.count) 个", systemImage: "trash")
                    }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down.circle").foregroundStyle(.red)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button { showingCreate = true } label: {
                Image(systemName: "plus.circle.fill").foregroundStyle(.red)
            }
        }
    }
}

// MARK: - Recursive folder row
struct KeyFolderRow: View {
    let folder: KeyFolder
    @Binding var expandedFolders: Set<String>
    @Binding var selectedKeys: Set<String>
    let editMode: EditMode

    private var isExpanded: Binding<Bool> {
        Binding(
            get: { expandedFolders.contains(folder.id) },
            set: { newValue in
                if newValue {
                    expandedFolders.insert(folder.id)
                } else {
                    expandedFolders.remove(folder.id)
                }
            }
        )
    }

    var body: some View {
        DisclosureGroup(isExpanded: isExpanded) {
            ForEach(folder.children) { child in
                KeyFolderRow(
                    folder: child,
                    expandedFolders: $expandedFolders,
                    selectedKeys: $selectedKeys,
                    editMode: editMode
                )
            }
            ForEach(folder.keys) { key in
                keyRow(for: key)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "folder.fill")
                    .foregroundStyle(.orange.gradient)
                Text(folder.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Spacer()
                Text("\(folder.totalCount)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.quaternary, in: Capsule())
            }
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private func keyRow(for key: RedisKeyInfo) -> some View {
        if editMode == .active {
            KeyRow(key: key, selectedKeys: $selectedKeys, editMode: editMode)
        } else {
            NavigationLink(value: key) {
                KeyRow(key: key, selectedKeys: $selectedKeys, editMode: editMode)
            }
        }
    }
}

struct KeyRow: View {
    let key: RedisKeyInfo
    @Binding var selectedKeys: Set<String>
    let editMode: EditMode

    var body: some View {
        HStack(spacing: 12) {
            if editMode == .active {
                Image(systemName: selectedKeys.contains(key.name) ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selectedKeys.contains(key.name) ? .red : .secondary)
                    .onTapGesture {
                        if selectedKeys.contains(key.name) {
                            selectedKeys.remove(key.name)
                        } else {
                            selectedKeys.insert(key.name)
                        }
                    }
            }
            Image(systemName: key.valueType.icon)
                .foregroundStyle(colorFor(key.valueType.tint))
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 5) {
                Text(key.name)
                    .font(.system(.body, design: .monospaced))
                    .lineLimit(2)
                HStack(spacing: 8) {
                    Text(key.type.uppercased())
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(key.ttlText)
                        .font(.caption2)
                        .foregroundStyle(key.ttl > 0 ? .orange : .secondary)
                    if let size = key.size, size > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .memory))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .padding(.vertical, 10)
    }

    private func colorFor(_ name: String) -> Color {
        switch name {
        case "blue": return .blue
        case "purple": return .purple
        case "green": return .green
        case "orange": return .orange
        case "pink": return .pink
        case "teal": return .teal
        default: return .gray
        }
    }
}

// MARK: - Database picker
struct DatabasePickerView: View {
    @EnvironmentObject var store: RedisStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(0..<store.databases, id: \.self) { index in
                Button {
                    Task { await store.selectDatabase(index); dismiss() }
                } label: {
                    HStack {
                        Label("数据库 \(index)", systemImage: "database")
                        Spacer()
                        if index == store.currentDB { Image(systemName: "checkmark").foregroundStyle(.red) }
                    }
                    .foregroundStyle(.primary)
                }
            }
            .navigationTitle("切换数据库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
