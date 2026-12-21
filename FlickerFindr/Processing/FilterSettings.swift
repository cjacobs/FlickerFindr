//
//  FilterSettings.swift
//  FlickerFindr
//

import CoreGraphics

/// The two mutually exclusive ways of filtering the displayed frames.
enum FilterMode: String, CaseIterable, Identifiable {
    /// Per-pixel min and/or max over the last `framesPerUpdate` frames.
    case minMax
    /// Compares the current frame with the previous one.
    case imageDiff
    var id: Self { self }

    var label: String {
        switch self {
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
    case masked, colormap, none
    var id: Self { self }
}

/// Everything that controls how `FrameProcessor` filters frames.
struct FilterSettings: Equatable {
    var filterMode: FilterMode = .imageDiff
    var minMaxDisplayType: MinMaxDisplay = .alternating
    var maskDisplayType: MaskDisplay = .none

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
        filterMode == .imageDiff && maskDisplayType != .none
    }
}
