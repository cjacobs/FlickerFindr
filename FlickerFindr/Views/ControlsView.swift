//
//  ControlsView.swift
//  FlickerFindr
//
//  Created by Charles Jacobs on 10/10/26.
//

import AVFoundation
import SwiftUI

struct ControlsView: View {
    @Bindable var model: FlickerModel
    @Binding var isRunning: Bool
    @State private var cameraSelection: AVCaptureDevice? = nil
    @State private var isShowingClips = false
    @State private var resumeAfterClips = false

    var body: some View {
        Text("Controls")

        HStack {
            Button("pause", systemImage: "pause.circle") {
                model.pause()
            }
            .disabled(!isRunning)
            Spacer()
            if model.isRecordingClip {
                Button("stop", systemImage: "stop.circle.fill") {
                    model.stopClip()
                }
                .tint(.red)
            } else {
                Button("record", systemImage: "record.circle") {
                    model.recordClip()
                }
                .tint(.red)
                .disabled(!isRunning)
            }
            Spacer()
            Button("play", systemImage: "play.circle") {
                model.run()
            }
            .disabled(isRunning)
            Spacer()
            Button("clips", systemImage: "film.stack") {
                showClips()
            }
            .disabled(model.isRecordingClip)
        }
        .controlSize(.regular)
        .fullScreenCover(isPresented: $isShowingClips, onDismiss: {
            if resumeAfterClips { model.run() }
        }) {
            ClipLibraryView()
        }
        if let status = model.clipStatus {
            Text(status)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        Form {
            Section(header: Text("Filtering")) {
                Picker("Filter mode", selection: $model.filterSettings.filterMode) {
                    ForEach(FilterMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                HStack {
                    Text("update period")
                    Slider(
                        value: .convert($model.filterSettings.framesPerUpdate),
                        in: 1...8,
                        step: 1
                    )
                    Text("\(model.filterSettings.framesPerUpdate)")
                        .monospacedDigit()
                }
            }

            switch model.filterSettings.filterMode {
            case .minMax:
                Section(
                    header: Text("Min/Max filter"),
                    footer: Text("Per pixel, over the frames in each update period.")
                ) {
                    Picker("Show", selection: $model.filterSettings.minMaxDisplayType) {
                        ForEach(MinMaxDisplay.allCases) { displayType in
                            Text(displayType.rawValue.capitalized).tag(displayType)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            case .imageDiff:
                Section(
                    header: Text("Image diff filter"),
                    footer: Text("Compares each frame with the previous one. Blur and divisor also affect the difference bars, in every mode.")
                ) {
                    Picker("Mask Display", selection: $model.filterSettings.maskDisplayType) {
                        ForEach(MaskDisplay.allCases) { displayType in
                            Text(displayType.rawValue.capitalized).tag(displayType)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack {
                        Text("blur:")
                        Slider(
                            value: $model.filterSettings.blurRadius,
                            in: 0.0...50.0,
                        )
                    }

                    HStack {
                        Text("divisor:")
                        Slider(value: $model.filterSettings.divisorConstant, in: 0.001...0.9) {
                            Text("divisor")
                        }
                    }
                }
            }

            Section(header: Text("Recording")) {
                Picker("Clip length", selection: $model.clipDuration) {
                    Text("1 s").tag(1.0)
                    Text("2 s").tag(2.0)
                    Text("4 s").tag(4.0)
                }
                .pickerStyle(.segmented)
                .disabled(model.isRecordingClip)
            }

            Section(header: Text("Camera controls"))  // model picker
            {
                HStack {
                    Text("exposure")
                    Slider(
                        value: Bindable(model.camera).exposureBias,
                        in: model.camera.exposureBiasRange
                    )
                    Text("\(model.camera.exposureBias, format: .number.precision(.fractionLength(1))) EV")
                        .monospacedDigit()
                    Button("Reset", systemImage: "arrow.counterclockwise") {
                        model.camera.exposureBias = 0
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(model.camera.exposureBias == 0)
                }
                Toggle("Lock exposure", isOn: Bindable(model.camera).isExposureLocked)

                if !model.camera.availableDeviceMap.isEmpty {
                    Picker(selection: $cameraSelection) {
                        ForEach(
                            Array(model.camera.availableDeviceMap),
                            id: \.key.uniqueID
                        ) {
                            entry in
                            Text(
                                "\(entry.key.localizedName) : \(model.camera.availableDeviceMap[entry.key]!.count)"
                            )
                            .tag(Optional(entry.key.uniqueID))
                        }

                        Text("Device")
                            .tag(Optional<AVCaptureDevice>.none)
                    } label: {
                        Text("Device")
                    }
                    .pickerStyle(.automatic)
                }
            }
        }
        .navigationTitle("Controls")
    }

    /// Opens the clip library, pausing the camera while it's up.
    private func showClips() {
        resumeAfterClips = isRunning
        if isRunning { model.pause() }
        isShowingClips = true
    }
}

extension View {
    fileprivate func compactToggleStyle() -> some View {
        toggleStyle(.switch)
            .controlSize(.mini)
    }
}

#Preview("Image diff") {
    @Previewable @State var isRunning = false
    ControlsView(model: FlickerModel(), isRunning: $isRunning)
}

#Preview("Min/Max") {
    @Previewable @State var isRunning = false
    let model = FlickerModel()
    model.filterSettings.filterMode = .minMax
    return ControlsView(model: model, isRunning: $isRunning)
}
