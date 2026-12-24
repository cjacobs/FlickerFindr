//
//  ContentView.swift
//  FlickerFindr
//
//  Created by Charles Jacobs on 1/22/24.
//

import AVFoundation
import SwiftUI

struct ContentView: View {
    @State private var model = FlickerModel()
    @State private var isShowingControls = true
    @AppStorage("showGraphs") private var showGraphs = true

    var body: some View {

        NavigationStack {
            VStack {
                LiveFrameView(model: model)
                    .onAppear { model.start() }
                    .overlay {
                        if let message = model.camera.errorMessage {
                            Text(message)
                                .multilineTextAlignment(.center)
                                .foregroundStyle(.white)
                                .padding()
                        }
                    }
            }
            .overlay(alignment: .top) {
                if showGraphs {
                    InfoView(model: model)
                        .background(
                            .white.opacity(0.5),
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                        .foregroundStyle(.white)
                }
            }
            .sheet(isPresented: $isShowingControls) {
                ControlsView(model: model, isRunning: Bindable(model.camera).isRunning)
                    .background(
                        .white.opacity(0.5)
                    )
                    .padding()
                    .presentationDetents([.height(80), .medium, .large])
                    .presentationDragIndicator(.visible)
                    .interactiveDismissDisabled()
                    .presentationBackground(alignment: .bottomTrailing) {Color.blue}
            }

        }
    }
}

/// Shows the latest camera frame.
///
/// `model.frame` changes many times a second. Reading it here, not in
/// `ContentView`, means only this view is updated for each frame. Otherwise
/// `ContentView` updates its controls sheet every time too, and taps on the
/// sheet's pickers often don't register.
private struct LiveFrameView: View {
    let model: FlickerModel

    var body: some View {
        FrameView(image: model.frame)
    }
}

#Preview {
    ContentView()
}
