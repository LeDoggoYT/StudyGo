import CoreGraphics
import Foundation
import Vision

nonisolated struct ScanRuledPage {
    struct Rule {
        let y: Double
        let slope: Double
        let score: Int
    }

    let cuts: [Double]
    let rules: [Rule]
    let aspect: Double

    init?(image: CGImage, observations: [RecognizedTextObservation]) {
        // Find repeated left edges, independent of whether neighbouring cells are aligned.
        let starts = observations.map { Double($0.boundingBox.cgRect.minX) }
            .filter { (0.025...0.78).contains($0) }
        var peaks: [(x: Double, count: Int)] = []
        for x in starts {
            let neighbours = starts.filter { abs($0 - x) < 0.022 }
            guard neighbours.count >= max(4, starts.count / 15) else { continue }
            peaks.append((neighbours.reduce(0, +) / Double(neighbours.count), neighbours.count))
        }
        var columns: [Double] = []
        for peak in peaks.sorted(by: { $0.count > $1.count }) {
            if columns.allSatisfy({ abs($0 - peak.x) > 0.15 }) { columns.append(peak.x) }
        }
        guard (2...3).contains(columns.count) else { return nil }
        columns.sort()
        let right = min(0.99, (observations.map { Double($0.boundingBox.cgRect.maxX) }.sorted().dropLast(2).last ?? 0.95) + 0.08)
        cuts = [max(0, columns[0] - 0.025)] + columns.dropFirst().map { $0 - 0.014 } + [right]
        aspect = Double(image.width) / Double(image.height)
        rules = Self.findRules(in: image, from: columns[0], to: right, aspect: aspect)
        guard rules.count >= 5 else { return nil }
    }

    func band(x: Double, y: Double) -> Int {
        rules.reduce(0) { index, rule in index + (y > rule.y + (x - 0.5) * rule.slope * aspect ? 1 : 0) }
    }

    private static func findRules(in image: CGImage, from left: Double, to right: Double, aspect: Double) -> [Rule] {
        let width = min(image.width, 520)
        let height = Int(Double(width) / aspect)
        guard width >= 60, (80...1400).contains(height) else { return [] }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let rendered = rgba.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard rendered else { return [] }

        let xMin = max(0, Int(left * Double(width)))
        let xMax = min(width - 1, Int(right * Double(width)))
        let strideX = max(2, (xMax - xMin) / 65)
        let xs = Array(stride(from: xMin, through: xMax, by: strideX))
        let dy = max(2, height / 210)
        var warmRidge = [Bool](repeating: false, count: height * xs.count)
        for y in dy..<(height - dy) {
            for (sample, x) in xs.enumerated() {
                let pixel = (y * width + x) * 4
                let red = Int(rgba[pixel]), green = Int(rgba[pixel + 1]), blue = Int(rgba[pixel + 2])
                let above = Int(rgba[pixel - dy * width * 4 + 1])
                let below = Int(rgba[pixel + dy * width * 4 + 1])
                warmRidge[y * xs.count + sample] = red >= green - 1 && green >= blue + 4 &&
                    min(above, below) >= green + 3
            }
        }
        var candidates: [Rule] = []
        let tolerance = max(1, height / 360)
        for angle in -6...6 {
            let slope = Double(angle) * 0.012
            let offsets = xs.map { Int((Double($0) - Double(width) / 2) * slope) }
            for y in (height / 32)..<(height - height / 45) {
                var score = 0
                var zones = 0
                for (i, offset) in offsets.enumerated() {
                    let line = y + offset
                    guard line > tolerance, line < height - tolerance else { continue }
                    if (-tolerance...tolerance).contains(where: { warmRidge[(line + $0) * xs.count + i] }) {
                        score += 1
                        zones |= 1 << (i * 5 / xs.count)
                    }
                }
                let minimumSupport = abs(slope) > 0.045 && y > height / 9 ? 75 : 52
                if score * 100 >= xs.count * minimumSupport, zones.nonzeroBitCount >= 4 {
                    candidates.append(Rule(y: Double(y) / Double(height), slope: slope, score: score))
                }
            }
        }
        var selected: [Rule] = []
        for candidate in candidates.sorted(by: { $0.score > $1.score }) {
            if selected.allSatisfy({ abs($0.y - candidate.y) > 0.011 }) { selected.append(candidate) }
        }
        return selected.sorted { $0.y < $1.y }
    }
}
