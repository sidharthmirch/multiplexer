#if os(iOS)
import Photos
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor final class RecentMediaLibrary {
    private let preference = "mux-recent-media-enabled"
    // The composer stores only its copy. Keep this reverse lookup in memory for reopening the panel.
    private var owner = ""
    private var copies: [(path: String, asset: String)] = []

    var canRead: Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return UserDefaults.standard.bool(forKey: preference) && (status == .authorized || status == .limited)
    }

    var access: [String: Any] {
        let status: String
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized: status = "authorized"
        case .limited: status = "limited"
        case .denied: status = "denied"
        case .restricted: status = "restricted"
        case .notDetermined: status = "undetermined"
        @unknown default: status = "restricted"
        }
        let enabled = canRead
        if !enabled { resetSelectionHistory() }
        return ["enabled": enabled, "status": status]
    }

    func change(enabled: Bool) async {
        guard enabled else {
            UserDefaults.standard.set(false, forKey: preference)
            resetSelectionHistory()
            return
        }
        var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .denied, let settings = URL(string: UIApplication.openSettingsURLString) {
            UserDefaults.standard.set(true, forKey: preference)
            await UIApplication.shared.open(settings)
            return
        }
        if status == .notDetermined, Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription") != nil {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        UserDefaults.standard.set(status == .authorized || status == .limited, forKey: preference)
    }

    func useOwner(_ user: String) {
        if owner != user {
            resetSelectionHistory()
            owner = user
        }
    }

    func resetSelectionHistory() { copies.removeAll() }

    func remember(path: String, asset: String) {
        copies.append((path, asset))
        if copies.count > 128 { copies.removeFirst() }
    }

    func asset(for path: String) -> String? { copies.last { $0.path == path }?.asset }
}

final class RecentMediaInstance: ExactNativeInstance {
    private let model: RecentMediaStrip
    private let host: UIHostingController<RecentMediaView>
    override var view: ExactNativeView { host.view }

    @MainActor init(library: RecentMediaLibrary, temporary: URL, props: [String: String], events: ExactNativeEvents) {
        model = RecentMediaStrip(library: library, temporary: temporary, events: events)
        host = UIHostingController(rootView: RecentMediaView(model: model))
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        super.init(events: events)
        model.update(props)
    }

    override func setProps(_ props: [String: String]) throws {
        MainActor.assumeIsolated { model.update(props) }
    }

    override func destroy() {
        MainActor.assumeIsolated { model.stop() }
    }
}

private enum RecentCopyError: Error {
    case tooLarge
    case unavailable
}

// PhotoKit delivers chunks on a background queue. Serialize writes with cancellation and cap
// unprocessed files without buffering iCloud videos in memory.
private final class RecentCopy: @unchecked Sendable {
    private let lock = NSLock()
    private var file: FileHandle?
    private var bytes = 0
    private var failure: RecentCopyError?
    let url: URL

    init(url: URL) throws {
        self.url = url
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw RecentCopyError.unavailable }
        do { file = try FileHandle(forWritingTo: url) }
        catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    func append(_ data: Data, limit: Int) -> RecentCopyError? {
        lock.withLock {
            guard let file, failure == nil else { return nil }
            if limit > 0 && data.count > limit - bytes {
                failure = .tooLarge
            } else {
                do {
                    try file.write(contentsOf: data)
                    bytes += data.count
                } catch { failure = .unavailable }
            }
            return failure
        }
    }

    func finish() -> Result<Int, RecentCopyError> {
        lock.withLock {
            do { try file?.close() }
            catch { failure = failure ?? .unavailable }
            file = nil
            if let failure { return .failure(failure) }
            return .success(bytes)
        }
    }

    func discard() {
        _ = finish()
        try? FileManager.default.removeItem(at: url)
    }
}

@MainActor private final class RecentMediaStrip: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published private(set) var assets: [PHAsset] = []
    @Published private(set) var progress = 0.0
    @Published private(set) var queued: [String] = []
    @Published private(set) var staged: [String] = []

    let thumbnails = PHCachingImageManager()
    private let library: RecentMediaLibrary
    private let temporary: URL
    private let events: ExactNativeEvents
    private let originals = PHAssetResourceManager.default()
    private var scope = ""
    private var draftPaths = ""
    private var byteLimit = 0
    private var front = true
    private var observing = false
    private var active: (token: UUID, request: PHAssetResourceDataRequestID, copy: RecentCopy)?

    init(library: RecentMediaLibrary, temporary: URL, events: ExactNativeEvents) {
        self.library = library
        self.temporary = temporary
        self.events = events
        super.init()
    }

    func update(_ props: [String: String]) {
        let visit = props["selection-scope"] ?? ""
        let paths = props["staged-paths"] ?? ""
        byteLimit = Int(props["byte-limit"] ?? "") ?? 0
        library.useOwner(props["library-owner"] ?? "")
        if scope != visit {
            stop()
            scope = visit
            draftPaths = paths
            staged = paths.split(separator: "|").map(String.init)
            if !scope.isEmpty {
                PHPhotoLibrary.shared().register(self)
                observing = true
                refresh()
            }
        } else if paths != draftPaths {
            draftPaths = paths
            staged = paths.split(separator: "|").map(String.init)
        }
    }

    func stop() {
        scope = ""
        if observing {
            PHPhotoLibrary.shared().unregisterChangeObserver(self)
            observing = false
        }
        cancelActive()
        queued = []
        assets = []
    }

    func setFront(_ value: Bool) {
        front = value
        refresh()
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in self?.refresh() }
    }

    private func allowedAssets(_ ids: [String]) -> PHFetchResult<PHAsset> {
        let options = PHFetchOptions()
        options.includeHiddenAssets = false
        return PHAsset.fetchAssets(withLocalIdentifiers: ids, options: options)
    }

    private func refresh() {
        guard !scope.isEmpty, front, library.canRead else {
            cancelActive()
            clearQueue()
            assets = []
            return
        }
        let options = PHFetchOptions()
        options.includeHiddenAssets = false
        options.fetchLimit = 60
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d",
                                        PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        let found = PHAsset.fetchAssets(with: options)
        assets = (0..<found.count).map { found.object(at: $0) }
        if !queued.isEmpty {
            let accessible = allowedAssets(queued)
            let allowed = Set((0..<accessible.count).map { accessible.object(at: $0).localIdentifier })
            if let first = queued.first, !allowed.contains(first) { cancelActive() }
            queued = queued.filter(allowed.contains)
            if queued.isEmpty { signal("ready") }
            pump()
        }
    }

    func order(_ asset: String) -> Int? {
        let ordered = staged.compactMap { library.asset(for: $0) } + queued
        return ordered.firstIndex(of: asset).map { $0 + 1 }
    }

    func toggle(_ asset: PHAsset) {
        guard library.canRead, front, !scope.isEmpty else { refresh(); return }
        let id = asset.localIdentifier
        signal("notice", "")
        if let path = staged.first(where: { library.asset(for: $0) == id }) {
            staged.removeAll { $0 == path }
            signal("remove", path)
        } else if let index = queued.firstIndex(of: id) {
            if index == 0 { cancelActive() }
            queued.remove(at: index)
            if queued.isEmpty { signal("ready") }
            pump()
        } else {
            let start = queued.isEmpty
            queued.append(id)
            if start { signal("busy") }
            pump()
        }
    }

    private func clearQueue() {
        guard !queued.isEmpty else { return }
        queued = []
        signal("ready")
    }

    private func cancelActive() {
        guard let job = active else { return }
        active = nil
        originals.cancelDataRequest(job.request)
        job.copy.discard()
    }

    private func signal(_ kind: String, _ payload: String? = nil) {
        guard !scope.isEmpty else { return }
        events.message(([kind, scope] + (payload.map { [$0] } ?? [])).joined(separator: "|"))
    }

    private func pump() {
        guard active == nil, let id = queued.first, front, library.canRead, !scope.isEmpty else { return }
        guard let asset = allowedAssets([id]).firstObject, !asset.isHidden else {
            next(problem: "This item is no longer available.")
            return
        }
        let isVideo = asset.mediaType == .video
        let resources = PHAssetResource.assetResources(for: asset)
        let preferred: PHAssetResourceType = isVideo ? .fullSizeVideo : .fullSizePhoto
        let original: PHAssetResourceType = isVideo ? .video : .photo
        guard let resource = resources.first(where: { $0.type == preferred }) ?? resources.first(where: { $0.type == original }),
              let type = UTType(resource.uniformTypeIdentifier), let mime = type.preferredMIMEType,
              let ext = type.preferredFilenameExtension,
              isVideo || ["image/jpeg", "image/png", "image/gif", "image/webp", "image/heic", "image/heif"].contains(mime) else {
            next(problem: "This item could not be attached. Try Photos.")
            return
        }

        let token = UUID()
        let filename = "\(isVideo ? "Video" : "Photo").\(ext)"
        let relative = "mux-recents/\(token.uuidString).\(ext)"
        let copy: RecentCopy
        do { copy = try RecentCopy(url: temporary.appendingPathComponent(relative)) }
        catch {
            next(problem: "This item could not be copied. Tap it to retry.")
            return
        }
        let path = "app:/tmp/\(relative)"
        let dimensions = [String(asset.pixelWidth), String(asset.pixelHeight)]
        let unprocessed = isVideo || mime == "image/gif"
        let limit = unprocessed ? byteLimit : 0
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        progress = 0
        options.progressHandler = { [weak self] value in
            Task { @MainActor in
                guard let self, self.active?.token == token else { return }
                self.progress = min(1, max(0, value))
            }
        }
        let request = originals.requestData(for: resource, options: options) { [weak self] data in
            if let failure = copy.append(data, limit: limit) {
                Task { @MainActor in
                    guard let self, self.active?.token == token else { return }
                    self.cancelActive()
                    self.next(problem: self.copyProblem(failure))
                }
            }
        } completionHandler: { [weak self] error in
            let result = copy.finish()
            let downloaded = error == nil
            Task { @MainActor in
                guard let self, self.active?.token == token else { copy.discard(); return }
                self.active = nil
                guard self.front, self.library.canRead,
                      let current = self.allowedAssets([id]).firstObject, !current.isHidden else {
                    copy.discard()
                    self.next(problem: "This item is no longer available.")
                    return
                }
                if case let .failure(failure) = result {
                    copy.discard()
                    self.next(problem: self.copyProblem(failure))
                    return
                }
                guard downloaded, case let .success(size) = result, size > 0 else {
                    copy.discard()
                    self.next(problem: "This item couldn’t download. Tap it to retry.")
                    return
                }
                if unprocessed && self.byteLimit > 0 && size > self.byteLimit {
                    copy.discard()
                    self.next(problem: "This file is over the server’s upload limit.")
                    return
                }
                self.library.remember(path: path, asset: id)
                self.staged.append(path)
                self.signal("stage", ([path, mime, filename, String(size)] + dimensions).joined(separator: "|"))
                self.next()
            }
        }
        active = (token, request, copy)
    }

    private func next(problem: String? = nil) {
        if let problem { signal("notice", problem) }
        guard !queued.isEmpty else { return }
        queued.removeFirst()
        if queued.isEmpty { signal("ready") }
        pump()
    }

    private func copyProblem(_ error: RecentCopyError) -> String {
        switch error {
        case .tooLarge: return "This file is over the server’s upload limit."
        case .unavailable: return "This item could not be copied. Tap it to retry."
        }
    }
}

private struct RecentMediaView: View {
    @ObservedObject var model: RecentMediaStrip

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if model.assets.isEmpty {
                Text("No recent photos or videos available.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 24)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 13) {
                        ForEach(model.assets, id: \.localIdentifier) { asset in
                            tile(asset)
                        }
                    }.padding(.horizontal, 24)
                }.scrollIndicators(.hidden).frame(height: 95)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in model.setFront(false) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in model.setFront(true) }
    }

    private func tile(_ asset: PHAsset) -> some View {
        let selected = model.order(asset.localIdentifier)
        let fetching = model.queued.first == asset.localIdentifier
        let seconds = asset.duration.isFinite ? Int(asset.duration.rounded()) : 0
        let duration = String(format: "%d:%02d", seconds / 60, seconds % 60)
        let video = asset.mediaType == .video
        return Button { model.toggle(asset) } label: {
            RecentThumbnail(asset: asset, manager: model.thumbnails)
                .overlay(alignment: .topTrailing) {
                    if let selected { badge("\(selected)").padding(5) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if video { badge(duration).padding(5) }
                }
                .overlay {
                    if fetching {
                        if model.progress > 0 {
                            ProgressView(value: model.progress).tint(.white).padding(8)
                                .background(.black.opacity(0.72), in: Capsule()).padding(8).accessibilityHidden(true)
                        } else {
                            ProgressView().tint(.white).padding(8)
                                .background(.black.opacity(0.72), in: Circle()).accessibilityHidden(true)
                        }
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(video ? "Video, \(duration)" : "Photo")
        .accessibilityValue(fetching ? "Downloading \(Int(model.progress * 100)) percent" : (selected.map { "Selected, \($0)" } ?? ""))
        .accessibilityHint(selected == nil ? "Adds to the draft" : "Removes from the draft")
        .accessibilityAddTraits(selected == nil ? [] : .isSelected)
    }

    private func badge(_ label: String) -> some View {
        Text(label).font(.caption2.bold().monospacedDigit()).foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 3).background(.black.opacity(0.72), in: Capsule())
    }
}

private struct RecentThumbnail: View {
    let asset: PHAsset
    let manager: PHCachingImageManager
    @Environment(\.displayScale) private var scale
    @State private var picture: UIImage?
    @State private var request: PHImageRequestID?
    @State private var generation = UUID()

    var body: some View {
        ZStack {
            Color(uiColor: .tertiarySystemFill)
            if let picture {
                Image(uiImage: picture).resizable().scaledToFill()
            } else {
                Image(systemName: asset.mediaType == .video ? "video" : "photo").foregroundStyle(.secondary)
            }
        }
        .frame(width: 95, height: 95)
        .clipShape(.rect(cornerRadius: 12))
        .accessibilityHidden(true)
        .onAppear {
            let nonce = UUID()
            generation = nonce
            let size = min(300, 95 * scale)
            let options = PHImageRequestOptions()
            options.resizeMode = .fast
            request = manager.requestImage(for: asset, targetSize: CGSize(width: size, height: size),
                                           contentMode: .aspectFill, options: options) { image, _ in
                DispatchQueue.main.async {
                    if generation == nonce, let image { picture = image }
                }
            }
        }
        .onDisappear {
            generation = UUID()
            if let request { manager.cancelImageRequest(request) }
            picture = nil
        }
    }
}
#endif
