//
//  FilterSettings.swift
//  FlickerFindr
//

import CoreGraphics

/// How the displayed frames are filtered.
enum FilterMode: String, CaseIterable, Identifiable {
    /// Shows the camera frames unfiltered.
    case none
    /// Per-pixel min and/or max over the last `framesPerUpdate` frames.
    case minMax
    /// Compares the current frame with the previous one.
    case imageDiff
    var id: Self { self }

    var label: String {
        switch self {
        case .none: "None"
        case .minMax: "Min/Max"
        case .imageDiff: "Image Diff"
        }
    }
}

/// What to show in min/max mode.
enum MinMaxDisplay: String, CaseIterable, Identifiable {
    /// The darkest value of each pixel.
    case min
    /// The brightest value of each pixel.
    case max
    /// The min and max images in turn.
    case alternating
    /// The difference between the min and max images.
    case diff
    var id: Self { self }
}

/// What to show in image diff mode.
enum MaskDisplay: String, CaseIterable, Identifiable {
    case masked, colormap
    var id: Self { self }
}

/// Everything that controls how `FrameProcessor` filters frames.
struct FilterSettings: Equatable {
    var filterMode: FilterMode = .none
    var minMaxDisplayType: MinMaxDisplay = .alternating
    var maskDisplayType: MaskDisplay = .masked

    /// How much to blur frames before comparing them.
    var blurRadius: Double = 20
    /// Added to the mask's divisor, to avoid huge ratios in dark areas.
    var divisorConstant: CGFloat = 0.2
    /// How many captured frames go into each displayed frame.
    var framesPerUpdate = 8

    var useMinFilter: Bool {
        filterMode == .minMax && minMaxDisplayType != .max
    }
    var useMaxFilter: Bool {
        filterMode == .minMax && minMaxDisplayType != .min
    }
    var useMask: Bool {
        filterMode == .imageDiff
    }
}
