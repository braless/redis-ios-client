import SwiftUI

struct ConnectionView: View {
    @EnvironmentObject var store: RedisStore
    @State private var config = ConnectionConfig()
    @FocusState private var focusedField: Field?

    private enum Field { case host, port, password }

    var body: some View {
        NavigationStack {
            ZStack {
                LinearGradient(colors: [.red.opacity(0.12), .clear, .blue.opacity(0.08)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 32) {
                        header
                        formCard
                        if let error = store.errorMessage {
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal)
                        }
                        connectButton
                        Spacer(minLength: 40)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 20)
                }
            }
            .navigationTitle("连接")
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear { config = store.savedConfig }
    }

    private var header: some View {
        VStack(spacing: 12) {
            Image("Logo")
                .resizable()
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: .red.opacity(0.25), radius: 16, y: 8)
            Text("Redis")
                .font(.largeTitle.bold())
            Text("连接你的 Redis 服务器")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 12)
    }

    private var formCard: some View {
        VStack(spacing: 18) {
            labeledField("地址", text: $config.host, placeholder: "127.0.0.1", field: .host, keyboard: .URL)
            labeledField("端口", text: Binding(
                get: { String(config.port) },
                set: { config.port = UInt16(String($0.filter(\.isNumber).prefix(5))) ?? 6379 }
            ), placeholder: "6379", field: .port, keyboard: .numberPad)

            Toggle(isOn: $config.needsPassword) {
                Label("需要密码", systemImage: "lock.shield")
            }
            .tint(.red)

            if config.needsPassword {
                SecureField("密码", text: $config.password)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.password)
                    .focused($focusedField, equals: .password)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.default, value: config.needsPassword)
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.white.opacity(0.5), lineWidth: 0.5))
    }

    private func labeledField(_ title: String, text: Binding<String>, placeholder: String, field: Field, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .keyboardType(keyboard)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($focusedField, equals: field)
        }
    }

    private var connectButton: some View {
        Button {
            focusedField = nil
            Task { await store.connect(config: config) }
        } label: {
            HStack(spacing: 8) {
                if store.connecting { ProgressView().tint(.white) }
                Text(store.connecting ? "连接中…" : "连接")
                    .fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(.red.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .foregroundStyle(.white)
            .shadow(color: .red.opacity(0.3), radius: 12, y: 6)
        }
        .disabled(store.connecting || config.host.isEmpty)
        .buttonStyle(.plain)
    }
}
