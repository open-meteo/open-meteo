import Foundation

public extension Double {
    func round(digits: Int) -> Double {
        let mut = Foundation.pow(10, Double(digits))
        return (self * mut).rounded() / mut
    }
}

public extension Float {
    var degreesToRadians: Float {
        return self * .pi / 180
    }

    var radiansToDegrees: Float {
        return self * 180 / .pi
    }
}

private let _pow10: [Int] = [1, 10, 100, 1_000, 10_000, 100_000, 1_000_000, 10_000_000]

public extension Double {
    /// Format to a fixed number of decimal places, using Foundation only outside the integer fast path.
    func formatted(decimals: Int) -> String {
        guard decimals > 0 else {
            guard let rounded = Int(exactly: self.rounded()) else {
                return String(format: "%.0f", self)
            }
            return String(rounded)
        }
        guard decimals < _pow10.count else {
            return String(format: "%.*f", decimals, self)
        }
        let factor = _pow10[decimals]
        let abs_val = self < 0 ? -self : self
        // Scaling can overflow even when the input is finite.
        guard let scaled = Int(exactly: (abs_val * Double(factor)).rounded()) else {
            return String(format: "%.*f", decimals, self)
        }
        let intPart = scaled / factor
        let fracPart = scaled % factor
        return self < 0 ? "-\(intPart).\(fracPart.zeroPadded(len: decimals))" : "\(intPart).\(fracPart.zeroPadded(len: decimals))"
    }
}

public extension Float {
    /// Format to a fixed number of decimal places, using Foundation only outside the integer fast path.
    func formatted(decimals: Int) -> String {
        guard decimals > 0 else {
            guard let rounded = Int(exactly: self.rounded()) else {
                return String(format: "%.0f", Double(self))
            }
            return String(rounded)
        }
        guard decimals < _pow10.count else {
            return String(format: "%.*f", decimals, Double(self))
        }
        let factor = _pow10[decimals]
        let abs_val = self < 0 ? -self : self
        // Scaling can overflow even when the input is finite.
        guard let scaled = Int(exactly: (abs_val * Float(factor)).rounded()) else {
            return String(format: "%.*f", decimals, Double(self))
        }
        let intPart = scaled / factor
        let fracPart = scaled % factor
        return self < 0 ? "-\(intPart).\(fracPart.zeroPadded(len: decimals))" : "\(intPart).\(fracPart.zeroPadded(len: decimals))"
    }
}

public extension Int64 {
    /// Integer division, but round up instead of floor
    @inlinable func divideRoundedUp(divisor: Int64) -> Int64 {
        return (self + divisor - 1) / divisor
    }
}

public extension Int {
    /// Integer division, but round up instead of floor
    @inlinable func divideRoundedUp(divisor: Int) -> Int {
        return (self + divisor - 1) / divisor
    }

    func zeroPadded(len: Int) -> String {
        let s = String(self)
        let pad = len - s.count
        guard pad > 0 else { return s }
        return String(repeating: "0", count: pad) + s
    }

    /// Performs mathematical module keeping the result positive
    @inlinable func moduloPositive(_ devisor: Int) -> Int {
        return((self % devisor) + devisor) % devisor
    }

    /// Divide by a positive divisor and return the floor and a nonnegative fractional part.
    @inlinable func moduloFraction(_ divisor: Int) -> (quotient: Int, fraction: Float) {
        let (quotient, remainder) = quotientAndRemainder(dividingBy: divisor)
        if remainder < 0 {
            return (quotient - 1, Float(remainder + divisor) / Float(divisor))
        }
        return (quotient, Float(remainder) / Float(divisor))
    }

    @inlinable func ceil(to toNearest: Int) -> Int {
        return ((self + toNearest - 1) / toNearest) * toNearest
    }

    @inlinable func floor(to toNearest: Int) -> Int {
        return (self / toNearest) * toNearest
    }
}

public extension Range where Element == Int {
    /// The lower bound uses a regular division, the upper bound uses divideRoundedUp
    func divideRoundedUp(divisor: Int) -> Range<Int> {
        return lowerBound / divisor ..< upperBound.divideRoundedUp(divisor: divisor)
    }

    /// Return the intersect position between 2 ranges
    func intersect(fileTime: Range<Int>) -> (file: CountableRange<Int>, array: CountableRange<Int>)? {
        let fileLower = fileTime.lowerBound
        let fileUpper = fileTime.upperBound
        let arrayLower = self.lowerBound
        let arrayUpper = self.upperBound

        let arrayStart = Swift.max(0, fileLower - arrayLower)
        let arrayEnd = Swift.min(fileUpper - arrayLower, arrayUpper - arrayLower)

        if arrayStart >= arrayEnd {
            return nil
        }

        let array = arrayStart ..< arrayEnd
        if array.count == 0 {
            return nil
        }

        let fileEnd = Swift.min(arrayUpper - fileLower, fileUpper - fileLower)
        let fileStart = fileEnd - array.count
        let file = fileStart ..< fileEnd
        assert(file.count == array.count, "Offsets missmatch file=\(file.count), array=\(array.count)")
        return (file, array)
    }

    @inlinable func add(_ offset: Int) -> Range<Int> {
        return lowerBound + offset ..< upperBound + offset
    }

    @inlinable func multiply(_ by: Int) -> Range<Int> {
        return lowerBound * by ..< upperBound * by
    }
}

public extension Range where Bound == Float {
    /// Interpolate between lower and upper bound
    func interpolated(atFraction at: Float) -> Float {
        let value = lowerBound + (upperBound - lowerBound) * at
        return Swift.min(Swift.max(value, lowerBound), upperBound)
    }

    /// Return the fraction of wheever the value is. limited to to 0...1
    func fraction(of value: Float) -> Float {
        let limited = Swift.min(Swift.max(value, lowerBound), upperBound)
        return (limited - lowerBound) / (upperBound - lowerBound)
    }
}

public extension RandomAccessCollection where Element == Float, Index == Int {
    /// Calculate linear interpolation. Index and fraction are kept apart, because of floating point inprecisions
    @inlinable func interpolateLinear(_ i: Int, _ fraction: Float) -> Float {
        assert(self.count != 0)
        assert(0 <= fraction && fraction <= 1)
        if i < startIndex {
            return self.first!
        }
        if i >= endIndex - 1 {
            return self.last!
        }
        let leftVal = self[i]
        if fraction < 0.001 {
            return leftVal
        }
        let rightVal = self[i + 1]
        if fraction > 0.999 {
            return rightVal
        }
        return leftVal * (1 - fraction) + rightVal * fraction
    }

    /// Assume data is organised in a ring. E,g, the right hand side border will interpolate with the left side.
    @inlinable func interpolateLinearRing(_ i: Int, _ fraction: Float) -> Float {
        assert(self.count != 0)
        assert(0 <= fraction && fraction <= 1)
        let leftVal = self[i % count]
        if fraction < 0.001 {
            return leftVal
        }
        let rightVal = self[(i + 1) % count]
        if fraction > 0.999 {
            return rightVal
        }
        return leftVal * (1 - fraction) + rightVal * fraction
    }

    /// Assume data is organised in a ring. E,g, the right hand side border will interpolate with the left side.
    @inlinable func interpolateHermiteRing(_ i: Int, _ fraction: Float) -> Float {
        assert(self.count != 0)
        assert(0 <= fraction && fraction <= 1)

        // Solar lookups already supply an index in the ring. Only wrap the neighbours
        // that actually cross its boundary.
        let current = (0..<count).contains(i) ? i : i.moduloPositive(count)
        if fraction == 0 { return self[current] }
        let next = current + 1 == count ? 0 : current + 1
        if fraction == 1 { return self[next] }
        let A = self[current == 0 ? count - 1 : current - 1]
        let B = self[current]
        let C = self[next]
        let D = self[next + 1 == count ? 0 : next + 1]

        let a = -A / 2.0 + (3.0 * B) / 2.0 - (3.0 * C) / 2.0 + D / 2.0
        let b = A - (5.0 * B) / 2.0 + 2.0 * C - D / 2.0
        let c = -A / 2.0 + C / 2.0
        let d = B
        return (a * fraction * fraction * fraction + b * fraction * fraction + c * fraction + d)
    }
}
