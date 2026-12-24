//
//  TimeIntervalList.swift
//  FlickerFindr
//
//  Created by Charles Jacobs on 10/7/26.
//

import Foundation
import AVFoundation

struct TimeEntry<T> {
    let time: CMTime
    let value: T
    typealias ElementType = T
}

class TimeIntervalList<T> {
    var buffer: [TimeEntry<T>] = []
    private var span: TimeInterval
    typealias ElementType = T
    
    private var _currentTime:CMTime = .zero
    var currentTime:CMTime {
        get {
            _currentTime
        }
        set {
            _currentTime = newValue
            compact()
        }
    }
    
    var count: Int {
        return buffer.count
    }
    
    var isEmpty : Bool {
        count == 0
    }
    
    var data: [T] {
        return buffer.map { $0.value }
    }
    
    init(span: TimeInterval) {
        self.span = span
    }
    
    func append(_ newElement: T, t: CMTime) {
        currentTime = t
        compact()
        buffer.append(TimeEntry(time: t, value: newElement))
    }
    
    func removeAll() {
        buffer.removeAll()
    }
    
    private func compact(asOf t:CMTime) {
        buffer.removeAll { entry in
            (t-entry.time).seconds > span
        }}
    
    private func compact() {
        buffer.removeAll { entry in
            (currentTime-entry.time).seconds > span
        }}
    
}


#if DEBUG
/// Made-up difference values covering one second, for SwiftUI previews.
///
/// Models a light whose brightness varies as a sine wave at `flickerFrequency`,
/// filmed at 240 fps. Like the app with its default update period, it keeps a
/// value for every 8th frame, worked out like the real mask: the change in
/// brightness since the previous frame, divided by the brighter of the two
/// plus `divisorConstant`. One frame between two kept ones is dropped.
///
/// With a 60 Hz light, the light goes through exactly one cycle every 4
/// frames, so every kept value is the same.
func sampleFrameDifferences(
    flickerFrequency: Double = 60,
    divisorConstant: Double = 0.2
) -> TimeIntervalFrameList {
    let captureFrameRate = 240.0
    let framesPerUpdate = 8
    let droppedFrame = 140

    func brightness(atFrame n: Int) -> Double {
        let t = Double(n) / captureFrameRate
        return 0.5 + 0.5 * sin(2 * Double.pi * flickerFrequency * t)
    }

    func maskValue(atFrame n: Int) -> Float {
        let current = brightness(atFrame: n)
        let previous = brightness(atFrame: n - 1)
        return Float(abs(current - previous) / (max(current, previous) + divisorConstant))
    }

    func time(atFrame n: Int) -> CMTime {
        CMTime(seconds: Double(n) / captureFrameRate, preferredTimescale: 2400)
    }

    let list = TimeIntervalFrameList(span: 1.0)
    for n in 1..<Int(captureFrameRate) {
        if n == droppedFrame {
            list.append((difference: 0, frame: nil, dropped: true), t: time(atFrame: n))
        } else if n.isMultiple(of: framesPerUpdate) {
            list.append(
                (difference: maskValue(atFrame: n), frame: nil, dropped: false),
                t: time(atFrame: n)
            )
        }
    }
    return list
}
#endif
