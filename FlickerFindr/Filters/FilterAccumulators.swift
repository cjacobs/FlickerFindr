//
//  MinMaxFilter.swift
//  FlickerFindr
//
//  Created by Charles Jacobs on 10/18/26.
//

import CoreImage
import Foundation
import SwiftUI

// TODO: make a generic version of a CIFilter with 2 inputs, and make min and max be instantiations of that

class FilterAccumulator<FilterType: CIBinaryFilter> {
    private var accumulator: CIImageAccumulator? = nil
    private var shouldClear = true
    let filter: FilterType = FilterType()
    var context: CIContext

    init(context: CIContext) {
        self.context = context
    }

    func reset() {
        accumulator?.clear()
        shouldClear = true
    }

    var outputImage: CIImage? {
        return accumulator?.image()
    }

    // adds a new frame
    func processFrame(frame: CIImage) {
        // Make a new accumulator the first time, and when the camera format
        // changes to a different image size.
        if accumulator?.extent != frame.extent {
            accumulator = CIImageAccumulator(
                extent: frame.extent,
                format: context.workingFormat
            )
            print("init accum")
            shouldClear = true
        }

        guard let accumulator else {
            fatalError("no accumulator!")
        }

        if shouldClear {
            accumulator.setImage(frame)
            shouldClear = false
            return
        }

        filter.inputImage1 = frame
        filter.inputImage2 = accumulator.image()
        guard let output = filter.outputImage else {
            print("failed")
            return
        }
        self.accumulator?.setImage(output)
    }
}

typealias MinFilter = FilterAccumulator<CIMinFilter>
typealias MaxFilter = FilterAccumulator<CIMaxFilter>
typealias SumFilter = FilterAccumulator<CISumFilter>
typealias MinMaxSumFilter = FilterAccumulator<CIMinMaxSumFilter>
