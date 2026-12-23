//
//  ClipPlayerView.swift
//  FlickerFindr
//

import AVFoundation
import SwiftUI

/// Plays a saved clip in slow motion, with frame stepping and a scrubber.
struct ClipPlayerView: View {
    let clip: Clip
    @State private var model: ClipPlayerModel
    @State private var scrubTime: Double?

    init(clip: Clip) {
        self.clip = clip
        _model = State(initialValue: ClipPlayerModel(url: clip.url))
    }

    private var displayedTime: Double { scrubTime ?? model.currentTime }

    var body: some View {
        VStack(spacing: 16) {
            PlayerSurface(player: model.player)
                .background(.black)

            VStack(spacing: 4) {
                Slider(
                    value: Binding(
                        get: { displayedTime },
                        set: { newValue in
                            scrubTime = newValue
                            model.seek(to: newValue)
                        }
                    ),
                    in: 0...max(model.duration, 0.001),
                    onEditingChanged: { editing in
                        if editing {
                            model.pause()
                        } else {
                            scrubTime = nil
                        }
                    }
                )

                HStack {
                    Text(timeLabel)
                    Spacer()
                    if let fps = model.info?.captureFrameRate, let scale = model.info?.timeScale {
                        Text(String(format: "%.0f fps · %.0f× slower", fps, scale))
                    }
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal)

            HStack(spacing: 40) {
                Button("Previous Frame", systemImage: "backward.frame.fill") {
                    model.step(by: -1)
                }
                Button(
                    model.isPlaying ? "Pause" : "Play",
                    systemImage: model.isPlaying ? "pause.fill" : "play.fill"
                ) {
                    model.togglePlayback()
                }
                .font(.title)
                Button("Next Frame", systemImage: "forward.frame.fill") {
                    model.step(by: 1)
                }
            }
            .labelStyle(.iconOnly)
            .font(.title2)
            .padding(.bottom)
        }
        .navigationTitle(clip.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Speed", selection: $model.rate) {
                        ForEach(ClipPlayerModel.rates, id: \.self) { rate in
                            Text(rate.formatted() + "×").tag(rate)
                        }
                    }
                } label: {
                    Label("Speed", systemImage: "gauge.with.dots.needle.33percent")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                ShareLink(item: clip.url)
            }
        }
        .task { await model.load() }
        .onDisappear { model.teardown() }
    }

    /// Position in real (capture) time, which is what matters for flicker timing.
    private var timeLabel: String {
        guard let info = model.info else { return "" }
        let now = info.realTime(forMediaTime: displayedTime) * 1000
        let total = info.realDuration * 1000
        return String(format: "%.1f / %.0f ms", now, total)
    }
}

@Observable @MainActor
final class ClipPlayerModel {
    static let rates: [Float] = [0.25, 0.5, 1, 2]

    let player: AVPlayer
    private let url: URL
    private(set) var info: ClipInfo?
    private(set) var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var isPlaying = false
    var rate: Float = 1 {
        didSet { if isPlaying { player.rate = rate } }
    }

    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?

    init(url: URL) {
        self.url = url
        player = AVPlayer(url: url)
        player.actionAtItemEnd = .pause
    }

    func load() async {
        guard timeObserver == nil else { return }
        info = await ClipInfo.load(from: url)
        duration = info?.mediaDuration ?? 0
        // The view may have gone (and torn down) during the load, or another
        // load may have finished first.
        guard !Task.isCancelled, timeObserver == nil else { return }

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 60),
            queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                self?.currentTime = time.seconds
            }
        }
        statusObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) {
            [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            Task { @MainActor in
                self?.isPlaying = playing
            }
        }
    }

    /// Stops playback and releases observers. Call when the view goes away.
    func teardown() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        statusObservation = nil
    }

    func togglePlayback() {
        if isPlaying {
            pause()
        } else {
            if currentTime >= duration - 0.01 {
                player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            }
            player.playImmediately(atRate: rate)
        }
    }

    func pause() {
        player.pause()
    }

    func step(by frames: Int) {
        player.pause()
        player.currentItem?.step(byCount: frames)
    }

    func seek(to seconds: Double) {
        currentTime = seconds
        player.seek(
            to: CMTime(seconds: seconds, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }
}

/// A bare AVPlayerLayer, so the only controls are ours.
private struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerUIView {
        let view = PlayerUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ uiView: PlayerUIView, context: Context) {}

    final class PlayerUIView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
