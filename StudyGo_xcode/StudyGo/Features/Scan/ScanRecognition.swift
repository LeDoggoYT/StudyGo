import Foundation
import ImageIO
import NaturalLanguage
import UniformTypeIdentifiers
import Vision

nonisolated struct ScanFailure: LocalizedError, Sendable {
    let message: String
    var errorDescription: String? { message }
}

nonisolated enum ScanImage {
    static let inputLimit = 40_000_000
    static let maximumSide = 2200
    // The free OCR.space endpoint accepts at most 1 MB per image.
    static let uploadLimit = 980_000

    static func prepare(_ data: Data) throws -> Data {
        guard data.count <= inputLimit else { throw unreadableImage }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumSide
              ] as CFDictionary) else {
            throw unreadableImage
        }

        // Rendering into a fresh JPEG keeps the orientation and leaves out EXIF metadata.
        for quality in [0.90, 0.75, 0.55, 0.35] {
            let buffer = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(buffer, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw unreadableImage
            }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw unreadableImage }
            if buffer.length <= uploadLimit { return buffer as Data }
        }
        throw ScanFailure(message: "Das Foto ist zu gross. Fotografiere bitte nur das Blatt oder schneide das Foto zu.")
    }

    static func readFile(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= inputLimit else { throw unreadableImage }
        return try Data(contentsOf: url)
    }

    static let unreadableImage = ScanFailure(message: "Das Foto konnte nicht geladen werden. Wähle ein anderes Bild (max. 40 MB).")
}

struct ScanRecognition {
    private static let network = URLSession(configuration: .ephemeral)
    private static let noText = ScanFailure(message: "Kein lesbarer Text erkannt. Fotografiere das Blatt gerade und bei gutem Licht.")

    private let session: URLSession

    init(session: URLSession? = nil) {
        self.session = session ?? Self.network
    }

    func recognize(jpeg: Data, accessToken: String?, vocabularyLayout: Bool = false) async throws -> String {
        try Task.checkCancellation()
        if vocabularyLayout, let text = try? await Self.recognizeOnDevice(jpeg: jpeg, vocabularyLayout: true) {
            return text
        }
        if let accessToken, SupabaseConfig.configured {
            // The cloud service is optional. The same scan works on the device when it is unavailable.
            if let text = try? await recognizeOnline(jpeg: jpeg, accessToken: accessToken) {
                try Task.checkCancellation()
                return text
            }
        }
        try Task.checkCancellation()
        return try await Self.recognizeOnDevice(jpeg: jpeg)
    }

    private func recognizeOnline(jpeg: Data, accessToken: String) async throws -> String? {
        guard let url = URL(string: SupabaseConfig.projectURL + "/functions/v1/scan-text") else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        request.setValue(SupabaseConfig.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        // Check readiness without sending a photo while no provider key is configured.
        let (_, readiness) = try await session.data(for: request)
        guard (readiness as? HTTPURLResponse)?.statusCode == 204 else { return nil }
        try Task.checkCancellation()

        request.httpMethod = "POST"
        request.timeoutInterval = 35
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        request.httpBody = jpeg

        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let result = try JSONDecoder().decode(OnlineResult.self, from: data)
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private struct OnlineResult: Decodable {
        let text: String
    }

    nonisolated struct Fragment: Sendable {
        let text: String
        let y: Double
        let height: Double
    }

    static func recognizeOnDevice(jpeg: Data, vocabularyLayout: Bool = false) async throws -> String {
        var request = RecognizeTextRequest()
        request.automaticallyDetectsLanguage = true
        let observations = try await request.perform(on: jpeg)
        try Task.checkCancellation()
        if vocabularyLayout, let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
           let page = ScanRuledPage(image: image, observations: observations),
           let table = try? await readRuledTable(image, page: page, observations: observations) {
            try Task.checkCancellation()
            return table
        }
        try Task.checkCancellation()
        let text = textInRows(observations)
        guard !text.isEmpty else { throw noText }
        return text
    }

    private static func readRuledTable(
        _ image: CGImage, page: ScanRuledPage, observations: [RecognizedTextObservation]
    ) async throws -> String? {
        let columnCount = page.cuts.count - 1
        let leftText = observations.filter {
            let x = $0.boundingBox.cgRect.minX
            return x >= page.cuts[0] && x < page.cuts[1]
        }.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.french, .english]
        recognizer.processString(leftText)
        let english = recognizer.dominantLanguage == .english
        let foreign = english ? "en" : "fr"

        var columns = try await withThrowingTaskGroup(of: (Int, [Int: [Fragment]]).self) { group in
            for column in 0..<columnCount {
                let language = column == 1 ? "de" : foreign
                group.addTask {
                    let cells = try await readColumn(image, page: page, column: column, language: language)
                    return (column, cells)
                }
            }
            var result = Array(repeating: [Int: [Fragment]](), count: columnCount)
            for try await (index, cells) in group { result[index] = cells }
            return result
        }
        let bands = Set(columns.flatMap { $0.keys }).sorted()
        alignWrappedCells(&columns, bands: bands)
        if columnCount == 3 {
            // A spurious divider can isolate the first line of an example.
            // Reunite it with the neighbouring entry whose first line is closest.
            for band in bands where columns[0][band] == nil && columns[1][band] == nil {
                guard let example = columns[2][band], let first = example.first else { continue }
                let neighbours = [band - 1, band + 1].compactMap { neighbour -> (Int, Double)? in
                    guard let anchor = columns[1][neighbour]?.first ?? columns[0][neighbour]?.first else { return nil }
                    return (neighbour, abs(first.y - anchor.y))
                }
                if let (owner, distance) = neighbours.min(by: { $0.1 < $1.1 }), distance < first.height * 1.5 {
                    columns[2][owner] = ((columns[2][owner] ?? []) + example).sorted { $0.y < $1.y }
                    columns[2][band] = nil
                }
            }
            var previousExample: Int?
            for band in bands {
                guard let fragments = columns[2][band], let first = fragments.first else { continue }
                if let previous = previousExample, band <= previous + 1,
                   let last = columns[2][previous]?.last,
                   last.text.last.map({ !".!?".contains($0) }) == true,
                   first.text.first?.isLowercase == true {
                    columns[2][previous, default: []].append(first)
                    columns[2][band] = fragments.count > 1 ? Array(fragments.dropFirst()) : nil
                }
                if columns[2][band] != nil { previousExample = band }
            }
        }
        let rows = bands.compactMap { band -> String? in
            var cells = columns.map { Self.joinFragments($0[band] ?? []) }
            guard !cells[0].isEmpty || !cells[1].isEmpty else { return nil }
            if cells.count == 2 { cells.append("") }
            // Pipes preserve empty cells, including the first and last columns.
            return "| " + cells.map { $0.replacingOccurrences(of: "|", with: " ") }.joined(separator: " | ") + " |"
        }
        guard rows.count >= 3,
              bands.filter({ columns[0][$0] != nil && columns[1][$0] != nil }).count >= 3 else { return nil }
        let header = english ? "| English | Deutsch | Beispiel |" : "| Français | Deutsch | Beispiel |"
        return "Voci\n" + header + "\n" + rows.joined(separator: "\n")
    }

    nonisolated static func alignWrappedCells(_ columns: inout [[Int: [Fragment]]], bands: [Int]) {
        for (previous, current) in zip(bands, bands.dropFirst()) where current == previous + 1 {
            for column in 0..<2 {
                guard let otherPrevious = columns[1 - column][previous],
                      let oldAnchor = otherPrevious.first,
                      let newAnchor = columns[1 - column][current]?.first,
                      let fragments = columns[column][current], fragments.count >= 2 else { continue }

                // Column baselines can be offset on a curved or tilted page.
                // Estimate the local offset from the previous bilingual pair.
                let preceding = columns[column][previous] ?? []
                let offset = preceding.first.map { $0.y - oldAnchor.y } ?? 0
                let expectedStart = newAnchor.y + offset
                guard let start = fragments.indices.min(by: {
                    abs(fragments[$0].y - expectedStart) < abs(fragments[$1].y - expectedStart)
                }), start > 0 else { continue }

                let first = fragments[0]
                let tolerance = max(first.height, newAnchor.height) * 0.85
                guard abs(fragments[start].y - expectedStart) < tolerance,
                      expectedStart - first.y > tolerance else { continue }
                if let last = preceding.last {
                    // A lowercase continuation or a measurement can finish an
                    // unfinished phrase. Require it to align with the translation
                    // above or to end the sentence before the next headword.
                    let beginsContinuation = first.text.first.map { $0.isLowercase || $0.isNumber } == true
                    let endsSentence = fragments[start - 1].text.last.map { ".!?".contains($0) } == true
                    let previousComplete = last.text.last.map { ".!?".contains($0) } == true
                    let alignedAbove = otherPrevious.contains { abs($0.y + offset - first.y) < tolerance }
                    guard !previousComplete, last.text.hasSuffix("-") || beginsContinuation || alignedAbove,
                          alignedAbove || endsSentence || last.text.hasSuffix("-"),
                          first.y - last.y <= max(first.height, last.height) * 2.2 else { continue }
                } else if abs(first.y - oldAnchor.y) >= tolerance {
                    continue
                }
                columns[column][previous, default: []].append(contentsOf: fragments[..<start])
                columns[column][current] = Array(fragments[start...])
            }
        }
    }

    private nonisolated static func readColumn(
        _ image: CGImage, page: ScanRuledPage, column: Int, language: String
    ) async throws -> [Int: [Fragment]] {
        let start = max(0, Int(page.cuts[column] * Double(image.width)))
        let end = min(image.width, Int(page.cuts[column + 1] * Double(image.width)))
        guard let crop = image.cropping(to: CGRect(x: start, y: 0, width: end - start, height: image.height)) else { return [:] }
        let factor = min(3, max(1, 1500 / image.height))
        let enlarged = CGContext(data: nil, width: crop.width * factor, height: crop.height * factor,
                                 bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        enlarged?.interpolationQuality = .high
        enlarged?.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width * factor, height: crop.height * factor))
        var request = RecognizeTextRequest()
        request.recognitionLanguages = [Locale.Language(identifier: language)]
        request.minimumTextHeightFraction = 0.008
        let lines = try await request.perform(on: enlarged?.makeImage() ?? crop)
        var cells: [Int: [Fragment]] = [:]
        for line in lines.sorted(by: { $0.boundingBox.cgRect.midY > $1.boundingBox.cgRect.midY }) {
            let box = line.boundingBox.cgRect
            guard var text = line.topCandidates(1).first?.string, !text.isEmpty else { continue }
            if column == 0, box.midY > 0.92 {
                text = text.replacingOccurrences(of: #"^\s*Lernziel\s*\d+\s*"#, with: "",
                                                 options: [.regularExpression, .caseInsensitive])
                if text.isEmpty { continue }
            }
            let x = (Double(start) + box.midX * Double(end - start)) / Double(image.width)
            let y = 1 - box.midY
            cells[page.band(x: x, y: y), default: []].append(Fragment(text: text, y: y, height: box.height))
        }
        return cells
    }

    private nonisolated static func joinFragments(_ fragments: [Fragment]) -> String {
        fragments.reduce("") { joined, fragment in
            let next = fragment.text
            if joined.isEmpty { return next }
            if joined.hasSuffix("-"), next.first?.isLowercase == true { return String(joined.dropLast()) + next }
            return joined + " " + next
        }
    }

    private static func textInRows(_ observations: [RecognizedTextObservation]) -> String {
        struct Block {
            let text: String
            let bounds: CGRect
        }
        let blocks = observations.compactMap { observation -> Block? in
            guard let text = observation.topCandidates(1).first?.string, !text.isEmpty else { return nil }
            return Block(text: text, bounds: observation.boundingBox.cgRect)
        }.sorted { $0.bounds.midY > $1.bounds.midY }

        // Vision can return the two cells of a vocabulary row as separate observations.
        // Align them vertically before reading the row from left to right.
        var rows: [[Block]] = []
        for block in blocks {
            if let anchor = rows.last?.first?.bounds {
                let overlap = min(anchor.maxY, block.bounds.maxY) - max(anchor.minY, block.bounds.minY)
                if overlap >= min(anchor.height, block.bounds.height) * 0.5 {
                    rows[rows.count - 1].append(block)
                    continue
                }
            }
            rows.append([block])
        }
        return rows.map { row in
            row.sorted { $0.bounds.minX < $1.bounds.minX }.map(\.text).joined(separator: "\t")
        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
