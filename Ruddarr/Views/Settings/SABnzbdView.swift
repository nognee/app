import SwiftUI

struct SABnzbdView: View {
    let connection: UsenetConnection
    @State private var history = false
    @State private var queue: SABQueue?
    @State private var jobs: [SABJob] = []
    @State private var offset = 0
    @State private var hasMore = false
    @State private var busy = false
    @State private var message = ""
    @State private var deletion: SABJob?

    var body: some View {
        List {
            Picker("View", selection: $history) {
                Text("Queue").tag(false)
                Text("History").tag(true)
            }
            .pickerStyle(.segmented)
            .disabled(busy)
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            if busy { ProgressView() }
            if !history, let queue {
                Section {
                    LabeledContent("Status", value: queue.status)
                    LabeledContent("Speed", value: queue.speed ?? "—")
                    Button(queue.paused ? "Resume Queue" : "Pause Queue") {
                        command(["mode": queue.paused ? "resume" : "pause"])
                    }
                    .disabled(busy)
                }
            }
            if jobs.isEmpty && !busy { Text(history ? "No download history." : "The queue is empty.") }
            ForEach(jobs) { job in
                VStack(alignment: .leading, spacing: 6) {
                    Text(job.title).font(.headline)
                    Text(job.status).font(.caption).foregroundStyle(.secondary)
                    if let size = job.size { Text(size).font(.caption) }
                    if !history { ProgressView(value: job.progress) }
                    if let failure = job.fail_message, !failure.isEmpty {
                        Text(failure).font(.caption).foregroundStyle(.red)
                    }
                    HStack {
                        if !history {
                            Button(job.status == "Paused" ? "Resume" : "Pause") {
                                command(["mode": "queue", "name": job.status == "Paused" ? "resume" : "pause", "value": job.id])
                            }
                        }
                        Button("Remove", role: .destructive) { deletion = job }
                    }
                    .buttonStyle(.bordered)
                    .disabled(busy)
                }
                .padding(.vertical, 4)
            }
            if history && hasMore { Button("Load More") { refresh(more: true) }.disabled(busy) }
        }
        .navigationTitle("SABnzbd")
        .toolbar { Button("Refresh", systemImage: "arrow.clockwise") { refresh() }.disabled(busy) }
        .onChange(of: history) { refresh() }
        .task { refresh() }
        .confirmationDialog("Remove this item? Downloaded files will be kept.", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), titleVisibility: .visible) {
            if let job = deletion {
                Button("Remove", role: .destructive) {
                    command(["mode": history ? "history" : "queue", "name": "delete", "value": job.id,
                             "del_files": "0", "archive": "0"])
                    deletion = nil
                }
            }
            Button("Cancel", role: .cancel) { deletion = nil }
        }
    }

    private func refresh(more: Bool = false) {
        guard !busy else { return }
        busy = true
        message = ""
        Task { @MainActor in
            defer { busy = false }
            do { try await load(more: more) } catch { message = error.localizedDescription }
        }
    }

    private func load(more: Bool = false) async throws {
        if history {
            let next = more ? offset : 0
            let page = try await UsenetAPI().history(connection, offset: next)
            if !more { jobs = [] }
            var ids = Set(jobs.map(\.id))
            jobs += page.filter { ids.insert($0.id).inserted }
            offset = next + page.count
            hasMore = page.count == 50
        } else {
            let result = try await UsenetAPI().queue(connection)
            queue = result
            jobs = result.slots
        }
    }

    private func command(_ parameters: [String: String]) {
        guard !busy else { return }
        busy = true
        message = ""
        Task { @MainActor in
            defer { busy = false }
            do {
                try await UsenetAPI().command(connection, parameters)
                try await load()
            } catch { message = error.localizedDescription }
        }
    }
}
