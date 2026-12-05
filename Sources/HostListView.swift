import SwiftUI

struct HostListView: View {
    @EnvironmentObject var store: HostStore
    @State private var editing: SavedHost?
    @State private var isNew = false

    var body: some View {
        NavigationStack {
            List {
                if store.hosts.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "terminal")
                            .font(.system(size: 44))
                            .foregroundStyle(.green)
                        Text("No hosts yet")
                            .font(.headline)
                        Text("Tap + to add a server.")
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                    .listRowBackground(Color.clear)
                }
                ForEach(store.hosts) { host in
                    NavigationLink(value: host) {
                        HStack(spacing: 12) {
                            Image(systemName: "server.rack")
                                .foregroundStyle(.green)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(host.displayName).font(.headline)
                                Text(host.subtitle)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .swipeActions(edge: .leading) {
                        Button("Edit") {
                            isNew = false
                            editing = host
                        }
                        .tint(.blue)
                    }
                    .contextMenu {
                        Button("Edit", systemImage: "pencil") {
                            isNew = false
                            editing = host
                        }
                        Button("Forget host key", systemImage: "key.slash") {
                            KnownHosts.forget(host)
                        }
                    }
                }
                .onDelete { store.delete(at: $0) }
            }
            .navigationTitle("SSHTerm")
            .navigationDestination(for: SavedHost.self) { host in
                TerminalScreen(host: host)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isNew = true
                        editing = SavedHost()
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .sheet(item: $editing) { host in
                HostEditView(host: host, isNew: isNew)
                    .environmentObject(store)
            }
        }
    }
}

struct HostEditView: View {
    @EnvironmentObject var store: HostStore
    @Environment(\.dismiss) private var dismiss

    @State var host: SavedHost
    let isNew: Bool
    @State private var secret = HostSecret()
    @State private var portText = "22"
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Server") {
                    TextField("Name (optional)", text: $host.name)
                    TextField("Hostname or IP", text: $host.hostname)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField("Port", text: $portText)
                        .keyboardType(.numberPad)
                    TextField("Username", text: $host.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section("Authentication") {
                    Picker("Method", selection: $host.auth) {
                        ForEach(AuthKind.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if host.auth == .password {
                        SecureField("Password", text: $secret.password)
                    } else {
                        TextEditor(text: $secret.privateKey)
                            .font(.caption.monospaced())
                            .frame(minHeight: 140)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .overlay(alignment: .topLeading) {
                                if secret.privateKey.isEmpty {
                                    Text("Paste an OpenSSH private key\n(ed25519 or RSA)")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                        .padding(.top, 8)
                                        .padding(.leading, 5)
                                        .allowsHitTesting(false)
                                }
                            }
                        Button("Paste from clipboard", systemImage: "doc.on.clipboard") {
                            if let text = UIPasteboard.general.string { secret.privateKey = text }
                        }
                        SecureField("Key passphrase (if any)", text: $secret.passphrase)
                    }
                }
                if !isNew {
                    Section {
                        Button("Forget saved host key", role: .destructive) {
                            KnownHosts.forget(host)
                        }
                    } footer: {
                        Text("Use this if the server was reinstalled and its key changed.")
                    }
                }
            }
            .navigationTitle(isNew ? "New Host" : "Edit Host")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        host.port = Int(portText) ?? 22
                        host.hostname = host.hostname.trimmingCharacters(in: .whitespacesAndNewlines)
                        host.username = host.username.trimmingCharacters(in: .whitespacesAndNewlines)
                        store.upsert(host, secret: secret)
                        dismiss()
                    }
                    .disabled(host.hostname.trimmingCharacters(in: .whitespaces).isEmpty || host.username.isEmpty)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                portText = String(host.port)
                if !isNew { secret = Keychain.load(for: host.id) }
            }
        }
    }
}
