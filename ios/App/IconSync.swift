import UIKit

/// Keeps the saved icons in step with Gotify.
enum IconSync {
    static func run(_ apps: [GotifyApp], url: (GotifyApp) -> URL?) async {
        var wanted: [String: URL] = [:]
        for app in apps {
            // An app with no icon of its own gets Gotify's default, and our app icon already covers that.
            guard let image = app.image, !image.isEmpty, !image.hasPrefix("static/"), let url = url(app) else { continue }
            wanted["\(app.id)-\(url.lastPathComponent)"] = url
        }
        let saved = IconStore.saved()
        for file in saved where wanted[file.lastPathComponent] == nil {
            try? FileManager.default.removeItem(at: file)
        }
        let have = Set(saved.map(\.lastPathComponent))
        for (name, url) in wanted where !have.contains(name) {
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = UIImage(data: data), let icon = avatar(image)
            else { continue } // try again at the next refresh
            IconStore.save(icon, as: name)
        }
    }

    /// iOS crops these to a circle. Logos with see-through corners get a white card and some room,
    /// so nothing loses its edges.
    static func avatar(_ image: UIImage) -> Data? {
        let side: CGFloat = 192
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let clear = hasClearCorner(image)
        let square = image.size.width == image.size.height
        let box = side * (clear || !square ? 0.68 : 1)
        let scale = box / max(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
    }

    private static func hasClearCorner(_ image: UIImage) -> Bool {
        guard let corner = image.cgImage?.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)) else { return false }
        var pixel: [UInt8] = [0, 0, 0, 0]
        let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(corner, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return pixel[3] < 250
    }
}
