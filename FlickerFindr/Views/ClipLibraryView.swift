//
//  ClipLibraryView.swift
//  FlickerFindr
//

import AVFoundation
import SwiftUI

/// Lists saved clips; tap one to flip through it, or share it from its row.
struct ClipLibraryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = ClipStore()

    var body: some View {
        NavigationStack {
            Group {
                if store.clips.isEmpty {
                    ContentUnavailableView(
                        "No Clips",
                        systemImage: "film",
                        description: Text("Tap Record in the controls to capture a short slow-motion clip.")
                    )
                } else {
                    List {
                        ForEach(store.clips) { clip in
                            NavigationLink(value: clip) {
                                ClipRow(clip: clip)
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    store.delete(clip)
                                }
                            }
                            .contextMenu {
                                ShareLink(item: clip.url)
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    store.delete(clip)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Clips")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Clip.self) { clip in
                ClipPlayerView(clip: clip)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear { store.refresh() }
        }
    }
}

private struct ClipRow: View {
    let clip: Clip
    @State private var thumbnail: CGImage?
    @State private var info: ClipInfo?

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Color.secondary.opacity(0.2)
                }
            }
            .frame(width: 48, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(clip.title)
                    .font(.body)
                if let info {
                    Text(summary(info))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .task(id: clip.url) {
            info = await ClipInfo.load(from: clip.url)
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: clip.url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 160, height: 160)
            thumbnail = try? await generator.image(at: .zero).image
        }
    }

    private func summary(_ info: ClipInfo) -> String {
        var parts = [String(format: "%.1f s", info.realDuration)]
        if let fps = info.captureFrameRate {
            parts.append(String(format: "%.0f fps", fps))
        }
        parts.append("\(info.approximateFrameCount) frames")
        return parts.joined(separator: " · ")
    }
}
