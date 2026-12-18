//
//  RingBuffer.swift
//  FlickerFindr
//
//  Created by Charles Jacobs on 10/6/26.
//

import Foundation

class RingBuffer<T> {
    private var capacity: Int = 0
    private var buffer: [T?] = []
    private var defaultValue: T? = nil
    private var currentIndex: Int = 0

    init() {
        
    }
    
    init(capacity: Int, defaultValue: T?) {
        self.capacity = capacity
        self.buffer.reserveCapacity(capacity)
        self.buffer = Array<T?>.init(repeating: defaultValue, count: capacity)
        self.defaultValue = defaultValue
    }
    
    func add(_ element: T) {
        guard capacity > 0 else { return }
        // Overwrite the oldest slot; the buffer never grows past `capacity`.
        buffer[currentIndex] = element
        currentIndex = (currentIndex + 1) % capacity
    }

    /// Elements in oldest-to-newest order, skipping empty slots.
    var data: any Collection<T> {
        // concatenate buffer[currentIndex..<capacity]
        // and buffer[0..<currentIndex]
        let ordered = buffer[currentIndex ..< capacity] + buffer[0 ..< currentIndex]
        return ordered.compactMap { $0 }
    }
}
