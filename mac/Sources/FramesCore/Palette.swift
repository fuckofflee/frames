import CoreGraphics

public enum PaletteExtractor {
    /// The main colours of an image, or of the part of it given in fractions
    /// of its size. Pixels are grouped into clusters of similar colour; vivid
    /// clusters count for more than dull ones of the same size, so a red flower
    /// on a dark background gives its reds and not only shades of black.
    public static func colors(in image: CGImage, crop: CGRect? = nil, count: Int = 6) -> [HexColor] {
        var source = image
        if let crop, crop.width > 0, crop.height > 0 {
            let pixels = CGRect(x: crop.minX * CGFloat(image.width), y: crop.minY * CGFloat(image.height),
                                width: crop.width * CGFloat(image.width), height: crop.height * CGFloat(image.height)).integral
            source = image.cropping(to: pixels) ?? image
        }
        let side = 96
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return [] }
        var points: [SIMD3<Double>] = []
        points.reserveCapacity(side * side)
        for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] > 127 {
            points.append(SIMD3(Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2])) / 255)
        }
        guard !points.isEmpty else { return [] }

        let clusters = cluster(points, into: min(count * 2, points.count))
        // How colourful: near-greys and near-blacks score close to nothing.
        func chroma(_ c: SIMD3<Double>) -> Double { max(c.x, c.y, c.z) - min(c.x, c.y, c.z) }
        // Size, with vivid colours counting up to three times as much.
        let ranked = clusters.filter { $0.size > 0 }
            .sorted { Double($0.size) * (1 + 2 * chroma($0.centre)) > Double($1.size) * (1 + 2 * chroma($1.centre)) }
        var picked: [HexColor] = []
        for entry in ranked {
            let color = HexColor(red: entry.centre.x, green: entry.centre.y, blue: entry.centre.z)
            let distinct = picked.allSatisfy {
                let (dr, dg, db) = ($0.red - color.red, $0.green - color.green, $0.blue - color.blue)
                return (dr * dr + dg * dg + db * db).squareRoot() > 0.16
            }
            if distinct { picked.append(color) }
            if picked.count == count { break }
        }
        return picked
    }

    /// k-means, started from colours spread through the image so the result is the same every time.
    static func cluster(_ points: [SIMD3<Double>], into k: Int) -> [(centre: SIMD3<Double>, size: Int)] {
        // Farthest-point start: each new centre is the colour least like the ones chosen so far.
        var centres = [points[points.count / 2]]
        var nearest = points.map { distance($0, centres[0]) }
        while centres.count < k {
            guard let far = nearest.indices.max(by: { nearest[$0] < nearest[$1] }), nearest[far] > 0.0004 else { break }
            centres.append(points[far])
            for i in points.indices { nearest[i] = min(nearest[i], distance(points[i], points[far])) }
        }
        var owner = [Int](repeating: 0, count: points.count)
        for _ in 0..<12 {
            var sums = [SIMD3<Double>](repeating: .zero, count: centres.count)
            var sizes = [Int](repeating: 0, count: centres.count)
            for (i, point) in points.enumerated() {
                var best = 0, bestDistance = Double.greatestFiniteMagnitude
                for (c, centre) in centres.enumerated() {
                    let d = distance(point, centre)
                    if d < bestDistance { bestDistance = d; best = c }
                }
                owner[i] = best
                sums[best] += point
                sizes[best] += 1
            }
            var moved = false
            for c in centres.indices where sizes[c] > 0 {
                let next = sums[c] / Double(sizes[c])
                if distance(next, centres[c]) > 1e-6 { moved = true }
                centres[c] = next
            }
            if !moved { break }
        }
        var sizes = [Int](repeating: 0, count: centres.count)
        for o in owner { sizes[o] += 1 }
        return zip(centres, sizes).map { ($0, $1) }
    }

    /// Squared distance, with green counted most, as the eye sees differences.
    private static func distance(_ a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        let d = a - b
        return 0.3 * d.x * d.x + 0.59 * d.y * d.y + 0.11 * d.z * d.z
    }
}
