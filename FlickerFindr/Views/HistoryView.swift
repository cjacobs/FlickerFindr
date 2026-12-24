//
//  HistoryView.swift
//  FlickerFindr
//
//  Created by Charles Jacobs on 10/15/26.
//

import Charts
import SwiftUI

struct HistoryView: View {
    let threshold: Float = 0.02
    /// Height of the red bar marking a dropped frame.
    let droppedBarHeight = 0.15
    @Binding var datapoints: TimeIntervalFrameList
    let domain = 0.0...1.0

    /// Difference values big enough to show.
    var bars: [TimeEntry<FrameInfo>] {
        datapoints.buffer.filter {
            !$0.value.dropped && $0.value.difference > threshold
        }
    }

    var drops: [TimeEntry<FrameInfo>] {
        datapoints.buffer.filter { $0.value.dropped }
    }

    var body: some View {
        let displayInterval = (domain.upperBound - domain.lowerBound)
        let firstTimeSeconds = datapoints.currentTime.seconds - displayInterval  // (== LHS of graph
        let bars = bars
        let drops = drops

        return GeometryReader { geometry in
            // Each bar is one frame pair, but Charts would widen bars to
            // fill the gaps between them. Keep them narrow so dropped
            // frames, which happen in those gaps, show up between them.
            let slotWidth = geometry.size.width / CGFloat(max(bars.count, 1))
            let barWidth = min(6, max(1, slotWidth * 0.5))

            Chart {
                ForEach(bars.indices, id: \.self) { index in
                    BarMark(
                        x: .value("time", bars[index].time.seconds - firstTimeSeconds),
                        y: .value("diff", bars[index].value.difference),
                        width: .fixed(barWidth)
                    )
                    .foregroundStyle(.blue)
                }
                // Drawn after the bars, so they're on top if they overlap.
                ForEach(drops.indices, id: \.self) { index in
                    BarMark(
                        x: .value("time", drops[index].time.seconds - firstTimeSeconds),
                        yStart: .value("diff", 0),
                        yEnd: .value("diff", droppedBarHeight),
                        width: .fixed(2)
                    )
                    .foregroundStyle(.red)
                }
            }
            .chartXScale(domain: 0.0...1.0)
            .chartYScale(domain: 0.0...1.0)
        }
    }

}

#Preview {
    @Previewable @State var data = sampleFrameDifferences()
    HistoryView(datapoints: $data)
        .frame(height: 80)
        .padding()
}
