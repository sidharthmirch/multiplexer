import SwiftUI

final class MediaStorageInstance: ExactNativeInstance {
    #if os(iOS)
    private let host: UIHostingController<MediaStorageView>
    #else
    private let host: NSHostingController<MediaStorageView>
    #endif
    override var view: ExactNativeView { host.view }

    @MainActor init(_ module: Matrix, _ events: ExactNativeEvents) {
        let screen = MediaStorageView(downloads: module.downloads, policy: module.downloads.policy) {
            [weak module] in module?.didClearMedia()
        }
        #if os(iOS)
        host = UIHostingController(rootView: screen)
        host.safeAreaRegions = []
        #else
        host = NSHostingController(rootView: screen)
        #endif
        super.init(events: events)
    }
}

private extension MediaKind {
    var color: Color {
        switch self {
        case .images: .green
        case .videos: .blue
        case .audio: .purple
        case .other: .orange
        }
    }
}

private func sizeLabel(_ bytes: Int) -> String {
    bytes == 0 ? "0 B" : ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .decimal)
}

private struct CacheGroup: Identifiable {
    let id: String
    let title: String
    let entries: [MediaEntry]
    let bytes: Int
    init(_ title: String, _ entries: [MediaEntry], id: String? = nil) {
        self.id = id ?? title
        self.title = title
        self.entries = entries
        self.bytes = entries.bytes
    }
}

private struct CacheSummary {
    let all: CacheGroup
    let buckets: [CacheGroup]
    let chats: [CacheGroup]
    let totals: [MediaKind: Int]

    init(_ entries: [MediaEntry], rooms: [String: String]) {
        all = CacheGroup("Media Cache", entries)
        buckets = MediaBucket.allCases.map { bucket in
            CacheGroup(bucket.rawValue, entries.filter { $0.bucket == bucket })
        }
        totals = Dictionary(grouping: entries, by: \.kind).mapValues(\.bytes)
        chats = Dictionary(grouping: entries, by: { $0.origin?.room ?? "" }).map { room, files in
            CacheGroup(room.isEmpty ? "Shared & older files" : rooms[room] ?? room, files, id: room)
        }.sorted { $0.bytes > $1.bytes }
    }
}

private struct CacheLabel: View {
    let title: String
    let bytes: Int
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let layout = type.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Text(title).foregroundStyle(.primary)
            if !type.isAccessibilitySize { Spacer() }
            Text(sizeLabel(bytes)).foregroundStyle(.secondary).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StorageRing: View {
    let summary: CacheSummary
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 30)
                ForEach(MediaKind.allCases, id: \.self) { kind in
                    let total = Double(max(1, summary.all.bytes))
                    let start = Double(MediaKind.allCases.prefix { $0 != kind }.reduce(0) { $0 + summary.totals[$1, default: 0] }) / total
                    let portion = Double(summary.totals[kind, default: 0]) / total
                    let gap = portion == 1 ? 0 : min(0.003, portion / 4)
                    if portion > 0 {
                        Circle().trim(from: start + gap, to: start + portion - gap)
                            .stroke(kind.color, lineWidth: 30).rotationEffect(.degrees(-90))
                    }
                }
                VStack(spacing: 3) {
                    Text(sizeLabel(summary.all.bytes)).font(.title2.bold()).monospacedDigit()
                    if !type.isAccessibilitySize {
                        Text(summary.all.bytes == 0 ? "Cache empty" : "On this device").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, 22)
            }
            .frame(width: type.isAccessibilitySize ? 210 : 174, height: type.isAccessibilitySize ? 210 : 174).padding(16)
            .accessibilityElement(children: .combine)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: type.isAccessibilitySize ? 1 : type >= .xxLarge ? 2 : 4), spacing: 14) {
                ForEach(MediaKind.allCases, id: \.self) { kind in
                    VStack(spacing: 4) {
                        HStack(spacing: 4) {
                            Circle().fill(kind.color).frame(width: 8, height: 8)
                            Text(kind.rawValue)
                        }
                        Text(sizeLabel(summary.totals[kind, default: 0])).foregroundStyle(.secondary)
                    }
                    .font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                    .accessibilityElement(children: .combine)
                }
            }
        }.padding(.vertical, 10).frame(maxWidth: .infinity)
    }
}

private struct MediaStorageView: View {
    let downloads: MediaDownloads
    @State var policy: MediaPolicy
    let cleared: @MainActor () -> Void
    @State private var summary: CacheSummary?
    @State private var selected: CacheGroup?
    @State private var busy = false
    @State private var notice: String?
    @State private var problem = false

    var body: some View {
        List {
            if let summary {
                Section { StorageRing(summary: summary) }
                Section("Cache Sizes") {
                    ForEach(summary.buckets) { group in row(group) }
                }
            } else if !problem {
                ProgressView("Measuring media…").frame(maxWidth: .infinity)
            }
            limits
            Section {
                Button {
                    selected = summary?.all
                } label: {
                    Text("Clear Media Cache").frame(maxWidth: .infinity)
                }
                .disabled(busy || summary?.all.entries.isEmpty != false)
                if busy { ProgressView().frame(maxWidth: .infinity) }
                if problem {
                    Button("Try Again") { Task { await refresh() } }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if let notice {
                        Text(notice).foregroundStyle(problem ? Color.red : Color.secondary).bold()
                    }
                    Text("Only local copies are cleared. Messages stay in your chats. Available media downloads again when opened.")
                }
            }
            Section("Chat Storage") {
                if let summary, summary.chats.isEmpty {
                    Text("No cached media").foregroundStyle(.secondary)
                }
                ForEach(summary?.chats ?? []) { group in row(group) }
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        .contentMargins(.top, 12, for: .scrollContent)
        .padding(.horizontal, 8)
        .background(Color(uiColor: .systemGroupedBackground))
        #else
        .listStyle(.inset)
        #endif
        .task {
            downloads.prepareForClear()
            await refresh()
        }
        .refreshable { await refresh() }
        .sheet(item: $selected) { group in
            CleanupSheet(group: group) { files in
                selected = nil
                Task { await refresh(removing: files) }
            }
        }
    }

    private func row(_ group: CacheGroup) -> some View {
        Button { selected = group } label: {
            HStack(spacing: 8) {
                CacheLabel(title: group.title, bytes: group.bytes)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(busy || group.entries.isEmpty)
    }

    private var limits: some View {
        Section {
            Toggle("Auto-download media", isOn: $policy.automatic)
            if policy.automatic {
                VStack(alignment: .leading) {
                    LabeledContent("Maximum video size", value: sizeLabel(policy.videoMB * 1_000_000))
                    Slider(value: Binding(get: { Double(policy.videoMB) }, set: { policy.videoMB = Int($0.rounded()) }),
                           in: 1...100) { Text("Maximum video size") }
                        .accessibilityValue("\(policy.videoMB) MB")
                }
            }
            Toggle("Limit media cache", isOn: $policy.limited)
            if policy.limited {
                Picker("Cache limit", selection: $policy.limitMB) {
                    ForEach([100, 250, 500, 1000, 2000, 5000, 10000], id: \.self) { mb in
                        Text(sizeLabel(mb * 1_000_000)).tag(mb)
                    }
                }
            }
        } header: {
            Text("Media Limits")
        } footer: {
            Text((policy.automatic
                ? "Downloads photos, audio and eligible videos from the last 20 messages when you open a chat, including on cellular."
                : "Previews load automatically. Tap a message to download the original.")
                + (policy.limited ? " Older downloads are removed first." : ""))
        }
        .onChange(of: policy) { old, new in
            downloads.update(new)
            if new.limited && (!old.limited || old.limitMB != new.limitMB) {
                Task { await refresh() }
            }
        }
    }

    @MainActor private func refresh(removing files: [MediaEntry] = []) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        notice = nil
        problem = false
        do {
            if !files.isEmpty {
                downloads.prepareForClear()
                let bytes = try await downloads.disk.remove(files)
                cleared()
                notice = bytes == files.bytes ? "Cleared \(sizeLabel(bytes))." : "Some files changed. Cleared \(sizeLabel(bytes))."
            }
            if let budget = policy.budget, try await downloads.disk.trim(to: budget) > 0 { cleared() }
            summary = CacheSummary(try await downloads.disk.scan(), rooms: downloads.rooms)
        } catch {
            if !files.isEmpty { cleared() }
            problem = true
            notice = files.isEmpty ? "Couldn’t check storage." : "Couldn’t clear all selected files."
            if let entries = try? await downloads.disk.scan() { summary = CacheSummary(entries, rooms: downloads.rooms) }
        }
    }
}

private struct CleanupSheet: View {
    let group: CacheGroup
    let clear: ([MediaEntry]) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var kinds = Set(MediaKind.allCases)
    @State private var own: Bool?
    private var filtered: [MediaEntry] {
        group.entries.filter { own == nil || $0.origin?.own == own }
    }

    var body: some View {
        let entries = filtered
        let selection = entries.filter { kinds.contains($0.kind) }
        NavigationStack {
            List {
                if group.entries.contains(where: { $0.origin?.own != nil }) {
                    Picker("Messages", selection: $own) {
                        Text("All").tag(nil as Bool?)
                        Text("Sent").tag(true as Bool?)
                        Text("Received").tag(false as Bool?)
                    }.pickerStyle(.segmented)
                }
                Section {
                    ForEach(MediaKind.allCases, id: \.self) { kind in
                        let files = entries.filter { $0.kind == kind }
                        if !files.isEmpty {
                            Button {
                                if !kinds.insert(kind).inserted { kinds.remove(kind) }
                            } label: {
                                HStack {
                                    Image(systemName: kinds.contains(kind) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(kinds.contains(kind) ? Color.accentColor : Color.secondary)
                                    CacheLabel(title: kind == .audio ? "Voice & audio" : kind.rawValue, bytes: files.bytes)
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(kinds.contains(kind) ? .isSelected : [])
                        }
                    }
                    if entries.isEmpty { Text("No media in this selection").foregroundStyle(.secondary) }
                } header: {
                    Text("Remove local copies")
                } footer: {
                    Text("This keeps messages, drafts and pending uploads. You’ll need a connection to download available files again.")
                }
                Button(role: .destructive) {
                    clear(selection)
                } label: {
                    Text("Clear \(sizeLabel(selection.bytes))").frame(maxWidth: .infinity)
                }.disabled(selection.isEmpty)
            }
            .navigationTitle(group.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        #if os(iOS)
        .presentationDetents(type.isAccessibilitySize ? [.large] : [.height(570), .large])
        #else
        .frame(minWidth: 420, minHeight: 420)
        #endif
    }
}
