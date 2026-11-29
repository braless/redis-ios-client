import SwiftUI

private enum FullscreenEditTarget: Identifiable {
    case keyValue
    case hashField(id: UUID)

    var id: String {
        switch self {
        case .keyValue: return "keyValue"
        case .hashField(let id): return "hashField:\(id.uuidString)"
        }
    }
}

private struct HashFieldRow: Identifiable {
    let id = UUID()
    var originalField: String
    var field: String
    var value: String

    init(field: String = "", value: String, isNew: Bool = false) {
        self.originalField = isNew ? "" : field
        self.field = field
        self.value = value
    }
}

struct KeyDetailView: View {
    @EnvironmentObject var store: RedisStore
    let key: RedisKeyInfo

    @State private var value = ""
    @State private var hashFields: [HashFieldRow] = []
    @State private var isEditing = false
    @State private var showRename = false
    @State private var renameText = ""
    @State private var ttlText = ""
    @State private var showDeleteConfirm = false
    @State private var fullscreenTarget: FullscreenEditTarget?
    @State private var fullscreenValue = ""
    @Environment(\.dismiss) private var dismiss

    private var isHash: Bool { key.valueType == .hash }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerCard
                if isHash {
                    hashTableCard
                } else {
                    valueCard
                }
                ttlCard
                actionRow
            }
            .padding()
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(key.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isHash {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isEditing ? "保存" : "编辑") { toggleEdit() }
                }
            }
        }
        .task { await load() }
        .alert("确认删除", isPresented: $showDeleteConfirm) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                Task { await store.deleteKey(key.name); dismiss() }
            }
        } message: {
            Text("将永久删除 \(key.name)，此操作不可撤销。")
        }
        .sheet(isPresented: $showRename) {
            NavigationStack {
                Form {
                    Section("新 Key 名称") { TextField(key.name, text: $renameText) }
                }
                .navigationTitle("重命名")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { showRename = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("保存") {
                            Task {
                                if await store.renameKey(key.name, to: renameText) { dismiss() }
                                showRename = false
                            }
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .fullScreenCover(item: $fullscreenTarget) { target in
            NavigationStack {
                TextEditor(text: $fullscreenValue)
                    .font(.system(.body, design: .monospaced))
                    .padding()
                    .navigationTitle("全屏编辑")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { fullscreenTarget = nil }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("保存") { saveFullscreen(target: target) }
                        }
                    }
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: key.valueType.icon)
                    .font(.title2)
                    .foregroundStyle(.red)
                Text(key.type.uppercased())
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(.red.opacity(0.12), in: Capsule())
                    .foregroundStyle(.red)
                Spacer()
            }
            Text(key.name)
                .font(.system(.title3, design: .monospaced, weight: .semibold))
                .textSelection(.enabled)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: - Hash table
    private var hashTableCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("字段", systemImage: "tablecells")
                    .font(.headline)
                Spacer()
                Text("\(hashFields.count) 条")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Text("字段名").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("值").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("操作").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: 92)
                }

                ForEach($hashFields) { $row in
                    HStack(spacing: 8) {
                        TextField("字段名", text: $row.field)
                            .font(.system(.caption, design: .monospaced))
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: .infinity)
                        HStack(spacing: 6) {
                            TextField("值", text: $row.value)
                                .font(.system(.caption, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: .infinity)
                            Button {
                                fullscreenValue = row.value
                                fullscreenTarget = .hashField(id: row.id)
                            } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity)
                        HStack(spacing: 4) {
                            Button {
                                Task {
                                    await store.saveHashField(
                                        key: key.name,
                                        oldField: row.originalField,
                                        newField: row.field,
                                        value: row.value
                                    )
                                    await reloadHashFields()
                                }
                            } label: {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            }
                            .buttonStyle(.plain)
                            .disabled(row.field.isEmpty)
                            Button(role: .destructive) {
                                Task {
                                    if !row.originalField.isEmpty {
                                        await store.deleteHashField(key: key.name, field: row.originalField)
                                    }
                                    await reloadHashFields()
                                }
                            } label: {
                                Image(systemName: "trash.circle.fill")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.plain)
                        }
                        .frame(width: 92)
                    }
                }

                Button {
                    hashFields.append(HashFieldRow(value: "", isNew: true))
                } label: {
                    Label("添加字段", systemImage: "plus.circle")
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var valueCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("值", systemImage: key.valueType.icon)
                    .font(.headline)
                Spacer()
                Button {
                    fullscreenValue = value
                    fullscreenTarget = .keyValue
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
            }
            if isEditing {
                TextEditor(text: $value)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 200)
                    .padding(8)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.red.opacity(0.35)))
            } else {
                Text(value.isEmpty ? "加载中…" : value)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var ttlCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("过期时间", systemImage: "clock")
                .font(.headline)
            HStack {
                TextField("秒，-1 表示永久", text: $ttlText)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                Button("应用") {
                    Task { await store.setTTL(key.name, seconds: Int(ttlText) ?? -1) }
                }
                .buttonStyle(.borderedProminent).tint(.red)
            }
            Text("当前: \(key.ttlText)")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(18)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var actionRow: some View {
        HStack(spacing: 12) {
            Button { showRename = true; renameText = key.name } label: {
                Label("重命名", systemImage: "pencil")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            Button(role: .destructive) { showDeleteConfirm = true } label: {
                Label("删除", systemImage: "trash")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        if isHash {
            await reloadHashFields()
        } else {
            value = await store.fetchValue(for: key)
        }
        ttlText = key.ttl < 0 ? "-1" : String(key.ttl)
    }

    private func reloadHashFields() async {
        let fields = await store.fetchHashFields(for: key)
        hashFields = fields.map { HashFieldRow(field: $0.field, value: $0.value) }
    }

    private func openFullscreenKeyValue() {
        fullscreenValue = value
        fullscreenTarget = .keyValue
    }

    private func saveFullscreen(target: FullscreenEditTarget) {
        let text = fullscreenValue
        fullscreenTarget = nil
        switch target {
        case .keyValue:
            value = text
            isEditing = false
            Task { await store.updateValue(for: key, text: text) }
        case .hashField(let id):
            guard let index = hashFields.firstIndex(where: { $0.id == id }) else { return }
            let row = hashFields[index]
            hashFields[index].value = text
            Task {
                await store.saveHashField(
                    key: key.name,
                    oldField: row.originalField,
                    newField: row.field,
                    value: text
                )
                await reloadHashFields()
            }
        }
    }

    private func toggleEdit() {
        if isEditing {
            Task { await store.updateValue(for: key, text: value); isEditing = false }
        } else {
            isEditing = true
        }
    }
}
