import SwiftUI

struct CreateKeyView: View {
    @EnvironmentObject var store: RedisStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = KeyEditDraft()

    var body: some View {
        NavigationStack {
            Form {
                Section("Key") {
                    TextField("例如 user:1001:name", text: $draft.key)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.system(.body, design: .monospaced))
                }
                Section("类型") {
                    Picker("类型", selection: $draft.type) {
                        ForEach([KeyValueType.string, .hash, .list, .set, .zset, .stream], id: \.self) { type in
                            Label(type.rawValue.uppercased(), systemImage: type.icon).tag(type)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    TextField(valuePlaceholder, text: $draft.value, axis: .vertical)
                        .lineLimit(5...12)
                        .font(.system(.body, design: .monospaced))
                    Text(valueHint).font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("值")
                }
                Section("过期时间（秒）") {
                    TextField("-1 表示永久", text: Binding(
                        get: { draft.ttl < 0 ? "" : String(draft.ttl) },
                        set: { draft.ttl = Int($0) ?? -1 }
                    ))
                    .keyboardType(.numberPad)
                }
            }
            .navigationTitle("新建 Key")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        Task { if await store.createKey(draft) { dismiss() } }
                    }
                    .disabled(draft.key.isEmpty)
                }
            }
        }
        .presentationDetents([.large])
    }

    private var valuePlaceholder: String {
        switch draft.type {
        case .string: return "值内容"
        case .hash: return "field=value\nfield2=value2"
        case .list, .set: return "每行一个元素"
        case .zset: return "score:member\n2:apple"
        case .stream: return "field=value"
        default: return ""
        }
    }

    private var valueHint: String {
        switch draft.type {
        case .hash: return "每行一个 field=value（也支持 field:value）"
        case .zset: return "每行 score:member，省略 score 时默认 1"
        default: return ""
        }
    }
}
