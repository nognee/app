import SwiftUI

struct UsenetView: View {
    @State private var credentials = UsenetCredentials()
    @State private var message = ""
    @State private var busy = false
    @State private var loaded = false
    @State private var forget = false

    var body: some View {
        Form {
            Section("Spotweb") {
                connectionFields($credentials.spotweb)
                Button("Test Spotweb") {
                    run {
                        _ = try await UsenetAPI().search(credentials.spotweb, query: "", offset: 0)
                        message = String(localized: "Connection successful.")
                    }
                }
                NavigationLink("Browse Spots") { SpotwebView(credentials: credentials) }
            }
            Section("SABnzbd") {
                connectionFields($credentials.sabnzbd)
                TextField("Download category", text: $credentials.category)
                Button("Test SABnzbd") {
                    run {
                        _ = try await UsenetAPI().queue(credentials.sabnzbd)
                        message = String(localized: "Connection successful.")
                    }
                }
                NavigationLink("Manage Downloads") { SABnzbdView(connection: credentials.sabnzbd) }
            }
            Section {
                Button("Save Connections") {
                    do {
                        try credentials.save()
                        message = String(localized: "Connections saved on this device.")
                    } catch { message = error.localizedDescription }
                }
                Button("Forget Connections", role: .destructive) { forget = true }
            } footer: {
                Text("""
                Use your Spotweb base URL and SABnzbd base URL, including any reverse proxy path. \
                SABnzbd requires the full API key. Connections are saved in Keychain on this device. \
                SABnzbd must be able to reach Spotweb to fetch NZBs. Use * for the default download category.
                """)
            }
            if !message.isEmpty { Section { Text(message) } }
            if busy { ProgressView() }
        }
        .disabled(busy || !loaded)
        .formStyle(.grouped)
        .navigationTitle("Spotweb & SABnzbd")
        .task {
            do {
                credentials = try UsenetCredentials.load()
                loaded = true
            } catch { message = error.localizedDescription }
        }
        .confirmationDialog("Forget saved connections?", isPresented: $forget) {
            Button("Forget Connections", role: .destructive) {
                do {
                    try UsenetCredentials.remove()
                    credentials = UsenetCredentials()
                    message = String(localized: "Connections removed.")
                } catch { message = error.localizedDescription }
            }
        }
    }

    @ViewBuilder
    private func connectionFields(_ connection: Binding<UsenetConnection>) -> some View {
        TextField("Server URL", text: connection.url)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
            #endif
        SecureField("API Key", text: connection.apiKey)
            .autocorrectionDisabled()
            #if os(iOS)
            .textInputAutocapitalization(.never)
            #endif
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        busy = true
        message = ""
        Task { @MainActor in
            defer { busy = false }
            do { try await action() } catch { message = error.localizedDescription }
        }
    }
}

struct SpotwebView: View {
    let credentials: UsenetCredentials
    @State private var query = ""
    @State private var searchedQuery = ""
    @State private var spots: [SpotwebSpot] = []
    @State private var offset = 0
    @State private var hasMore = false
    @State private var busy = false
    @State private var message = ""
    @State private var selected: SpotwebSpot?

    var body: some View {
        List {
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            if busy { ProgressView() }
            if spots.isEmpty && !busy { Text("No spots found. Try another search.") }
            ForEach(spots) { spot in
                VStack(alignment: .leading, spacing: 6) {
                    Text(spot.title).font(.headline)
                    Text(spot.category).font(.caption).foregroundStyle(.secondary)
                    Text(ByteCountFormatter.string(fromByteCount: spot.bytes, countStyle: .file))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(spot.date).font(.caption).foregroundStyle(.secondary)
                    Button("Send to SABnzbd") { selected = spot }
                        .disabled(busy)
                }
                .padding(.vertical, 4)
            }
            if hasMore { Button("Load More") { search(more: true) }.disabled(busy) }
        }
        .navigationTitle("Spotweb")
        .searchable(text: $query, prompt: "Search spots")
        .onSubmit(of: .search) { search() }
        .toolbar { Button("Refresh", systemImage: "arrow.clockwise") { search() }.disabled(busy) }
        .task { search() }
        .confirmationDialog("Send this spot to SABnzbd?", isPresented: Binding(
            get: { selected != nil }, set: { if !$0 { selected = nil } }
        ), titleVisibility: .visible) {
            if let spot = selected {
                Button("Send to SABnzbd") { send(spot) }
            }
            Button("Cancel", role: .cancel) { selected = nil }
        }
    }

    private func search(more: Bool = false) {
        guard !busy else { return }
        busy = true
        message = ""
        if !more { searchedQuery = query }
        let next = more ? offset : 0
        Task { @MainActor in
            defer { busy = false }
            do {
                let page = try await UsenetAPI().search(credentials.spotweb, query: searchedQuery, offset: next)
                if !more { spots = [] }
                var ids = Set(spots.map(\.id))
                spots += page.filter { ids.insert($0.id).inserted }
                offset = next + page.count
                hasMore = page.count == 50
            } catch { message = error.localizedDescription }
        }
    }

    private func send(_ spot: SpotwebSpot) {
        busy = true
        selected = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                try await UsenetAPI().download(spot, from: credentials.spotweb, to: credentials.sabnzbd, category: credentials.category)
                message = String(localized: "Sent to SABnzbd.")
            } catch { message = error.localizedDescription }
        }
    }
}
