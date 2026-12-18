//
//  ClipStore.swift
//  FlickerFindr
//

import AVFoundation
import Foundation

/// A saved clip on disk.
struct Clip: Identifiable, Hashable {
    let url: URL
    let creationDate: Date

    var id: URL { url }
    var title: String {
        creationDate.formatted(date: .abbreviated, time: .standard)
    }
}

/// The app's library of saved clips, stored as .mov files in Documents/Clips.
@Observable final class ClipStore {
    private(set) var clips: [Clip] = []

    static var directory: URL {
        URL.documentsDirectory.appending(path: "Clips", directoryHint: .isDirectory)
    }

    /// A fresh, unused file URL for a new clip, e.g. "Flicker 2026-12-17 at 14.03.22.mov".
    static func newClipURL(date: Date = .now) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let stem = "Flicker \(formatter.string(from: date))"

        var url = directory.appending(path: "\(stem).mov")
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            url = directory.appending(path: "\(stem) \(counter).mov")
            counter += 1
        }
        return url
    }

    func refresh() {
        let keys: [URLResourceKey] = [.creationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: Self.directory,
            includingPropertiesForKeys: keys,
            options: .skipsHiddenFiles
        )) ?? []

        clips = urls
            .filter { $0.pathExtension.lowercased() == "mov" }
            .map { url in
                let date = (try? url.resourceValues(forKeys: Set(keys)))?.creationDate ?? .distantPast
                return Clip(url: url, creationDate: date)
            }
            .sorted { $0.creationDate > $1.creationDate }
    }

    func delete(_ clip: Clip) {
        try? FileManager.default.removeItem(at: clip.url)
        refresh()
    }
}

/// Timing facts about a saved clip, read from the movie file.
struct ClipInfo {
    /// Length of the movie as it plays back (slowed down), in seconds.
    var mediaDuration: Double
    /// Frame rate the clip was captured at, if recorded in the file.
    var captureFrameRate: Double?
    /// Movie seconds per real (capture) second; 1 if the file doesn't say.
    var timeScale: Double
    /// Average movie frame rate.
    var nominalFrameRate: Double

    var realDuration: Double { mediaDuration / timeScale }
    var approximateFrameCount: Int { Int((mediaDuration * nominalFrameRate).rounded()) }

    func realTime(forMediaTime t: Double) -> Double { t / timeScale }

    static func load(from url: URL) async -> ClipInfo? {
        let asset = AVURLAsset(url: url)
        guard
            let duration = try? await asset.load(.duration),
            let track = try? await asset.loadTracks(withMediaType: .video).first,
            let fps = try? await track.load(.nominalFrameRate)
        else { return nil }

        let metadata = (try? await asset.load(.metadata)) ?? []
        let captureFrameRate = await number(forKey: ClipRecorder.captureFrameRateKey, in: metadata)
        let timeScale = await number(forKey: ClipRecorder.timeScaleKey, in: metadata)

        return ClipInfo(
            mediaDuration: duration.seconds,
            captureFrameRate: captureFrameRate,
            timeScale: max(1, timeScale ?? 1),
            nominalFrameRate: Double(fps)
        )
    }

    private static func number(forKey key: String, in metadata: [AVMetadataItem]) async -> Double? {
        guard
            let identifier = AVMetadataItem.identifier(forKey: key, keySpace: .quickTimeMetadata),
            let item = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: identifier).first
        else { return nil }
        return (try? await item.load(.numberValue))?.doubleValue
    }
}
