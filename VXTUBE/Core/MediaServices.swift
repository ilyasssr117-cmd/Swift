import Foundation
import Photos
import AVFoundation
import AVKit
import SwiftUI
import WidgetKit
import UIKit

private enum DownloadFileError: LocalizedError {
    case tooLarge
    case badResponse
    case missingTemporaryFile

    var errorDescription: String? {
        switch self {
        case .tooLarge: "This file exceeds the 2 GB download limit."
        case .badResponse: "The server returned an invalid download response."
        case .missingTemporaryFile: "The downloaded file could not be stored."
        }
    }
}

/// URLSession delegate gives the UI byte-level progress while enforcing a file-size cap.
private final class ProgressDownloadDelegate: NSObject, URLSessionDownloadDelegate {
    private let maxBytes: Int64
    private let onProgress: @MainActor (Double) -> Void
    private var continuation: CheckedContinuation<URL, Error>?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var exceededLimit = false
    private var didFinish = false

    init(maxBytes: Int64, onProgress: @escaping @MainActor (Double) -> Void) {
        self.maxBytes = maxBytes
        self.onProgress = onProgress
    }

    func download(from url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForResource = 60 * 60
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
            self.session = session
            let task = session.downloadTask(with: url)
            self.task = task
            task.resume()
        }
    }

    func cancel() { task?.cancel() }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > maxBytes || totalBytesExpectedToWrite > maxBytes {
            exceededLimit = true
            downloadTask.cancel()
            return
        }
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = min(0.999, max(0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        Task { @MainActor [onProgress] in onProgress(fraction) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let response = downloadTask.response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode) else {
            finish(.failure(DownloadFileError.badResponse))
            return
        }
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("vxtube-" + UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: destination)
            didFinish = true
            finish(.success(destination))
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard continuation != nil else { return }
        if exceededLimit { finish(.failure(DownloadFileError.tooLarge)) }
        else if let error { finish(.failure(error)) }
        else if !didFinish { finish(.failure(DownloadFileError.missingTemporaryFile)) }
    }

    private func finish(_ result: Result<URL, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        session?.finishTasksAndInvalidate()
        continuation.resume(with: result)
    }
}

@MainActor
final class DownloadManager: ObservableObject {
    @Published private(set) var records: [DownloadRecord] = []
    @Published private(set) var activeIDs: Set<String> = []
    private var tasks: [String: Task<Void, Never>] = [:]
    private var delegates: [String: ProgressDownloadDelegate] = [:]
    private var pendingIDs: [String] = []
    private let maxConcurrentDownloads = 2
    private let maxDownloadBytes: Int64 = 2 * 1024 * 1024 * 1024
    private let key = "downloads_v1"
    private var catalog: CatalogService

    init(catalog: CatalogService) {
        self.catalog = catalog
        records = LocalPersistence.load([DownloadRecord].self, forKey: key, default: [])
        reconcileFiles()
    }

    func updateCatalog(_ catalog: CatalogService) { self.catalog = catalog }

    var completedCount: Int { records.filter { $0.status == .done }.count }
    var totalBytes: Int64 {
        records.compactMap { record in
            guard let fileName = record.fileName else { return nil }
            let url = Self.downloadDirectory.appendingPathComponent(fileName)
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let size = attributes[.size] as? NSNumber else { return nil }
            return size.int64Value
        }.reduce(0, +)
    }

    static var downloadDirectory: URL {
        let url = LocalPersistence.documentsDirectory.appendingPathComponent("downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func enqueue(_ video: Video) {
        guard records.count < 160 || records.contains(where: { $0.id == video.id }),
              !records.contains(where: { $0.id == video.id && $0.status == .done }) else { return }
        if let existing = records.first(where: { $0.id == video.id }), existing.status == .downloading { return }
        let record = DownloadRecord(id: video.id, video: video.withoutStream(), fileName: nil,
                                    status: .queued, progress: 0, errorMessage: nil, addedAt: Date())
        records.removeAll { $0.id == video.id }
        records.insert(record, at: 0)
        persist()
        pendingIDs.removeAll { $0 == video.id }
        pendingIDs.append(video.id)
        pumpQueue()
    }

    private func pumpQueue() {
        while tasks.count < maxConcurrentDownloads, !pendingIDs.isEmpty {
            let id = pendingIDs.removeFirst()
            guard let record = records.first(where: { $0.id == id }),
                  record.status == .queued || record.status == .paused || record.status == .failed else { continue }
            tasks[id] = Task { await perform(record) }
        }
    }

    private func perform(_ record: DownloadRecord) async {
        guard !Task.isCancelled else { return }
        activeIDs.insert(record.id)
        update(record.id) { $0.status = .downloading; $0.errorMessage = nil }
        do {
            let resolved = try await catalog.resolvePlayback(record.video, refresh: false)
            try Task.checkCancellation()
            guard let url = resolved.safeStreamURL else { throw CatalogServiceError.invalidPlayback }
            let downloader = ProgressDownloadDelegate(maxBytes: maxDownloadBytes) { [weak self] fraction in
                self?.update(record.id) { $0.progress = fraction }
            }
            delegates[record.id] = downloader
            let temporary = try await downloader.download(from: url)
            delegates[record.id] = nil
            try Task.checkCancellation()
            let attributes = try FileManager.default.attributesOfItem(atPath: temporary.path)
            let fileSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            guard fileSize > 0, fileSize <= maxDownloadBytes else {
                try? FileManager.default.removeItem(at: temporary)
                throw DownloadFileError.tooLarge
            }
            let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
            let safeName = Self.safeFileToken(record.id) + "." + ext
            let destination = Self.downloadDirectory.appendingPathComponent(safeName)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: temporary, to: destination)
            update(record.id) { $0.status = .done; $0.progress = 1; $0.fileName = safeName; $0.errorMessage = nil }
        } catch is CancellationError {
            update(record.id) { $0.status = .paused }
        } catch DownloadFileError.tooLarge {
            update(record.id) { $0.status = .failed; $0.errorMessage = DownloadFileError.tooLarge.localizedDescription }
        } catch {
            if Task.isCancelled {
                update(record.id) { $0.status = .paused }
            } else {
                update(record.id) { $0.status = .failed; $0.errorMessage = error.localizedDescription }
            }
        }
        delegates[record.id] = nil
        activeIDs.remove(record.id)
        tasks[record.id] = nil
        pumpQueue()
    }

    func pause(_ id: String) {
        pendingIDs.removeAll { $0 == id }
        delegates[id]?.cancel(); delegates[id] = nil
        tasks[id]?.cancel(); tasks[id] = nil
        activeIDs.remove(id)
        update(id) { $0.status = .paused }
        pumpQueue()
    }

    func resume(_ id: String) {
        guard let record = records.first(where: { $0.id == id }), record.status != .done else { return }
        update(id) { $0.status = .queued; $0.errorMessage = nil }
        pendingIDs.removeAll { $0 == id }; pendingIDs.append(id)
        pumpQueue()
    }

    func remove(_ id: String) {
        pendingIDs.removeAll { $0 == id }
        delegates[id]?.cancel(); delegates[id] = nil
        tasks[id]?.cancel(); tasks[id] = nil; activeIDs.remove(id)
        if let record = records.first(where: { $0.id == id }), let name = record.fileName {
            try? FileManager.default.removeItem(at: Self.downloadDirectory.appendingPathComponent(name))
        }
        records.removeAll { $0.id == id }; persist()
    }

    func removeAll() {
        for delegate in delegates.values { delegate.cancel() }
        delegates.removeAll()
        for task in tasks.values { task.cancel() }
        tasks.removeAll(); pendingIDs.removeAll(); activeIDs.removeAll()
        try? FileManager.default.removeItem(at: Self.downloadDirectory)
        try? FileManager.default.createDirectory(at: Self.downloadDirectory, withIntermediateDirectories: true)
        records = []; persist()
    }

    func localURL(for id: String) -> URL? {
        guard let name = records.first(where: { $0.id == id && $0.status == .done })?.fileName else { return nil }
        let url = Self.downloadDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func saveToPhotos(_ id: String) async throws {
        guard let url = localURL(for: id) else { throw CatalogServiceError.invalidPlayback }
        try await PhotoLibraryManager.saveVideo(url: url)
    }

    func downloadAndSaveToPhotos(_ video: Video) async throws {
        enqueue(video)
        for _ in 0..<300 {
            if let record = records.first(where: { $0.id == video.id }) {
                if record.status == .done { try await saveToPhotos(video.id); return }
                if record.status == .failed { throw NSError(domain: "VXTUBE.Download", code: 1, userInfo: [NSLocalizedDescriptionKey: record.errorMessage ?? "Download failed."]) }
            }
            try await Task.sleep(for: .milliseconds(400))
        }
        throw NSError(domain: "VXTUBE.Download", code: 2, userInfo: [NSLocalizedDescriptionKey: "The download is taking too long."])
    }

    func shareURL(_ id: String) -> URL? { localURL(for: id) }

    private func update(_ id: String, _ transform: (inout DownloadRecord) -> Void) {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        transform(&records[index]); persist()
    }

    private func persist() { LocalPersistence.data(forKey: key, value: records) }

    private func reconcileFiles() {
        records = records.map { old in
            var value = old
            if let name = value.fileName,
               FileManager.default.fileExists(atPath: Self.downloadDirectory.appendingPathComponent(name).path) {
                value.status = .done; value.progress = 1
            } else if value.status == .downloading { value.status = .paused }
            return value
        }
        persist()
    }

    private static func safeFileToken(_ value: String) -> String {
        let allowed = CharacterSet.alphanumerics
        let filtered = value.unicodeScalars.filter { allowed.contains($0) }
        let token = String(String.UnicodeScalarView(filtered.prefix(48)))
        return token.isEmpty ? UUID().uuidString : token
    }
}

@MainActor
final class PhotoAlbumManager: ObservableObject {
    @Published private(set) var savingAlbumIDs: Set<String> = []
    @Published private(set) var progress: [String: Double] = [:]

    func save(_ album: AlbumRef, modelName: String?, using catalog: CatalogService,
              appState: AppState) async throws {
        guard !savingAlbumIDs.contains(album.id) else { return }
        savingAlbumIDs.insert(album.id); progress[album.id] = 0
        defer { savingAlbumIDs.remove(album.id); progress[album.id] = nil }
        let remotePhotos = try await catalog.fetchAlbumPhotos(album, offset: 0)
        guard !remotePhotos.isEmpty else { throw CatalogServiceError.badResponse }
        let folderName = "album_" + UUID().uuidString
        let folder = LocalPersistence.documentsDirectory.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var saved: [SavedPhoto] = []
        for (index, photo) in remotePhotos.prefix(120).enumerated() {
            guard let url = photo.safeFullURL else { continue }
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      data.count <= 8 * 1024 * 1024 else { continue }
                let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension
                let fileName = "photo_\(index + 1).\(ext)"
                try data.write(to: folder.appendingPathComponent(fileName), options: .atomic)
                saved.append(SavedPhoto(id: photo.id, fileName: fileName, remoteURL: photo.fullURL))
            } catch { continue }
            progress[album.id] = Double(index + 1) / Double(min(remotePhotos.count, 120))
        }
        guard !saved.isEmpty else {
            try? FileManager.default.removeItem(at: folder)
            throw CatalogServiceError.badResponse
        }
        appState.addSavedAlbum(SavedAlbum(id: album.id, title: album.title, sourceURL: album.url,
                                          modelName: modelName, directoryName: folderName,
                                          photos: saved, savedAt: Date()))
    }
}

enum PhotoLibraryManager {
    static func saveVideo(url: URL) async throws {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let resolved: PHAuthorizationStatus
        if status == .notDetermined {
            resolved = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        } else { resolved = status }
        guard resolved == .authorized || resolved == .limited else {
            throw NSError(domain: "VXTUBE.Photos", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Allow photo-library access in Settings to save this video."])
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
        }
    }

    static func saveImage(data: Data) async throws {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let resolved = status == .notDetermined ? await PHPhotoLibrary.requestAuthorization(for: .addOnly) : status
        guard resolved == .authorized || resolved == .limited else {
            throw NSError(domain: "VXTUBE.Photos", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Allow photo-library access in Settings to save this image."])
        }
        guard let image = UIImage(data: data) else {
            throw NSError(domain: "VXTUBE.Photos", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "The downloaded image could not be decoded."])
        }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        }
    }
}

@MainActor
final class PlaybackManager: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var currentVideo: Video?
    @Published var isFullScreen = false
    @Published var isMiniPlayer = false
    @Published var isMuted = false
    @Published var rate: Float = 1
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var isPlaying = false
    @Published var isBuffering = false
    @Published var lastError: String?
    @Published private(set) var queueVideos: [Video] = []
    @Published private(set) var pictureInPictureSupported = AVPictureInPictureController.isPictureInPictureSupported()
    @Published private(set) var pictureInPictureActive = false

    private var pipController: AVPictureInPictureController?
    private var pipDelegate: PictureInPictureDelegate?
    private weak var pipLayer: AVPlayerLayer?
    private var queue: [Video] = []
    private var queueIndex = 0
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var catalog: CatalogService
    private weak var appState: AppState?

    init(catalog: CatalogService, appState: AppState) {
        self.catalog = catalog; self.appState = appState
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { }
    }

    func updateCatalog(_ service: CatalogService) { catalog = service }

    func play(_ video: Video, queue: [Video] = [], startAt: Double? = nil, mini: Bool = false) async {
        do {
            let resolved = try await catalog.resolvePlayback(video, refresh: false)
            let preferredURL = Video.safeURL(resolved.stream(for: appState?.settings.preferredQuality ?? 0))
            guard let url = preferredURL ?? resolved.safeStreamURL else { throw CatalogServiceError.invalidPlayback }
            tearDownObservers()
            currentVideo = resolved
            self.queue = queue.isEmpty ? [resolved] : queue
            queueVideos = self.queue
            queueIndex = self.queue.firstIndex(where: { $0.id == resolved.id }) ?? 0
            let item = AVPlayerItem(url: url)
            let newPlayer = AVPlayer(playerItem: item)
            newPlayer.isMuted = isMuted
            player = newPlayer
            isMiniPlayer = mini
            isFullScreen = !mini
            lastError = nil
            if let position = startAt, position > 0 {
                newPlayer.seek(to: CMTime(seconds: position, preferredTimescale: 600))
            }
            installObservers(for: newPlayer)
            newPlayer.play()
            isPlaying = true
        } catch { lastError = error.localizedDescription }
    }

    func playLocal(_ video: Video, fileURL: URL, queue: [Video] = []) {
        tearDownObservers()
        currentVideo = video
        self.queue = queue.isEmpty ? [video] : queue
        queueVideos = self.queue
        queueIndex = self.queue.firstIndex(where: { $0.id == video.id }) ?? 0
        let newPlayer = AVPlayer(url: fileURL)
        newPlayer.isMuted = isMuted
        player = newPlayer
        isMiniPlayer = false
        isFullScreen = true
        lastError = nil
        installObservers(for: newPlayer)
        newPlayer.play()
        isPlaying = true
    }

    func setQuality(_ height: Int) {
        guard let currentVideo, let rawURL = currentVideo.stream(for: height),
              let url = Video.safeURL(rawURL), !currentVideo.qualities.isEmpty else { return }
        let position = currentTime
        let wasPlaying = isPlaying
        player?.replaceCurrentItem(with: AVPlayerItem(url: url))
        player?.seek(to: CMTime(seconds: position, preferredTimescale: 600))
        if wasPlaying { player?.playImmediately(atRate: rate) }
    }

    func attachPictureInPictureLayer(_ layer: AVPlayerLayer) {
        guard pictureInPictureSupported else { return }
        guard pipLayer !== layer || pipController == nil else { return }
        pipLayer = layer
        let controller = AVPictureInPictureController(playerLayer: layer)
        let delegate = PictureInPictureDelegate(owner: self)
        controller.delegate = delegate
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        pipDelegate = delegate
        pipController = controller
    }

    func startPictureInPicture() {
        guard pictureInPictureSupported, pipController?.isPictureInPicturePossible == true else { return }
        pipController?.startPictureInPicture()
    }

    fileprivate func pictureInPictureDidStart() { pictureInPictureActive = true }
    fileprivate func pictureInPictureDidStop() { pictureInPictureActive = false }
    fileprivate func restoreAfterPictureInPicture() { openFullScreen() }

    func openFullScreen() { if player != nil { isMiniPlayer = false; isFullScreen = true } }
    func minimize() { guard player != nil else { return }; isFullScreen = false; isMiniPlayer = true }
    func close() {
        if pipController?.isPictureInPictureActive == true { pipController?.stopPictureInPicture() }
        tearDownObservers(); player?.pause(); player = nil; currentVideo = nil
        isFullScreen = false; isMiniPlayer = false; isPlaying = false
        currentTime = 0; duration = 0; rate = 1; queue = []; queueVideos = []
    }

    func togglePlayback() {
        guard let player else { return }
        if player.timeControlStatus == .playing { player.pause(); isPlaying = false }
        else { player.playImmediately(atRate: rate); isPlaying = true }
    }
    func toggleMute() { isMuted.toggle(); player?.isMuted = isMuted }
    func setRate(_ value: Float) { rate = value; if isPlaying { player?.rate = value } }
    func seek(to seconds: Double) {
        guard let player else { return }
        let safe = max(0, min(seconds, duration > 0 ? duration : seconds))
        player.seek(to: CMTime(seconds: safe, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = safe
    }
    func skip(_ seconds: Double) { seek(to: currentTime + seconds) }

    func next() async {
        guard queueIndex + 1 < queue.count else { return }
        queueIndex += 1; await play(queue[queueIndex], queue: queue)
    }
    func previous() async {
        guard queueIndex > 0 else { seek(to: 0); return }
        queueIndex -= 1; await play(queue[queueIndex], queue: queue)
    }

    private func installObservers(for player: AVPlayer) {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                self.currentTime = time.seconds.isFinite ? time.seconds : 0
                self.duration = player.currentItem?.duration.seconds.isFinite == true ? player.currentItem!.duration.seconds : 0
                self.isBuffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                self.isPlaying = player.timeControlStatus == .playing
                if let video = self.currentVideo, self.duration > 0 {
                    self.appState?.recordPlayback(video, position: self.currentTime, duration: self.duration)
                }
            }
        }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.appState?.settings.autoplayNext == true, self.queueIndex + 1 < self.queue.count { await self.next() }
                else { self.appState?.clearProgress(for: self.currentVideo?.id ?? "") }
            }
        }
    }

    private func tearDownObservers() {
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
    }
    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }
}

@MainActor
final class PreviewManager: ObservableObject {
    @Published private(set) var videoID: String?
    @Published private(set) var player: AVPlayer?
    @Published private(set) var isLoading = false

    private var generation = 0
    private var endObserver: NSObjectProtocol?
    private var expiryTask: Task<Void, Never>?

    /// A single shared preview player avoids allocating a decoder for every visible card.
    func start(video: Video, catalog: CatalogService, sound: Bool, playbackIsActive: Bool) async {
        guard !playbackIsActive else { return }
        stop()
        let token = generation
        videoID = video.id
        isLoading = true

        do {
            let target: URL?
            if let preview = video.previewURL, let previewURL = Video.safeURL(preview) {
                target = previewURL
            } else {
                let resolved = try await catalog.resolvePlayback(video, refresh: false)
                target = resolved.safeStreamURL
            }
            guard token == generation else { return }
            guard let target else { stop(); return }

            let item = AVPlayerItem(url: target)
            item.preferredForwardBufferDuration = 3
            let previewPlayer = AVPlayer(playerItem: item)
            previewPlayer.isMuted = !sound
            previewPlayer.actionAtItemEnd = .none
            player = previewPlayer
            isLoading = false
            previewPlayer.play()

            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
            ) { [weak previewPlayer] _ in
                Task { @MainActor in
                    previewPlayer?.seek(to: .zero)
                    previewPlayer?.play()
                }
            }
            expiryTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(30))
                guard let self, self.generation == token else { return }
                self.stop()
            }
        } catch {
            if token == generation { stop() }
        }
    }

    func stop() {
        generation += 1
        expiryTask?.cancel(); expiryTask = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        player?.pause()
        player = nil
        videoID = nil
        isLoading = false
    }
}

enum WidgetSync {
    static func reload() {
        if #available(iOS 14.0, *) { WidgetCenter.shared.reloadAllTimelines() }
    }
}


private final class PictureInPictureDelegate: NSObject, AVPictureInPictureControllerDelegate {
    weak var owner: PlaybackManager?
    init(owner: PlaybackManager) { self.owner = owner }
    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor [weak owner] in owner?.pictureInPictureDidStart() }
    }
    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor [weak owner] in owner?.pictureInPictureDidStop() }
    }
    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        Task { @MainActor [weak owner] in
            owner?.restoreAfterPictureInPicture()
            completionHandler(owner != nil)
        }
    }
}
