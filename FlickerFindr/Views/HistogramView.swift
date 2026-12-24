//
//  HistogramView.swift
//  FlickerFindr
//
//  Created by Charles Jacobs on 10/6/26.
//

import Charts
import Foundation
import SwiftUI

struct HistogramView: View {
    @Binding var data: TimeIntervalFrameList

    var rawData: [Float] {
        // Dropped frames have no difference value.
        return data.data.filter { !$0.dropped }.map { element in
            element.difference
        }
    }

    // https://nilcoalescing.com/blog/PlottingDataDistributionsWithSwiftCharts/
    var body: some View {
        VStack {
            // TODO: find better defaults for range and numBins
            // TODO: use a moving average of max value for range upper bound
            let domain = 0.0...1.0 // TODO: allow clamping to smaller range (e.g. 0.0...0.2)
            let numBins = 20
            let histogram = Histogram<Float>(
                data: rawData,
                domain: domain,
                numBins: numBins
            )
            histogram.setup()
            let binWidth = histogram.binWidth

            // TODO: use NumberBins for histogram (if we're only using it for display)

            return Chart(histogram.counts.enumerated(), id: \.offset) { value in
                return BarMark(
                    x: .value(
                        "Image Diff",
                        domain.lowerBound + Double(value.offset) * binWidth
                    ),
                    y: .value("Count", value.element)
                )
            }
        }
    }
}

#Preview {
    @Previewable @State var data = sampleFrameDifferences()
    HistogramView(data: $data)
        .frame(height: 80)
        .padding()
}
