import AppKit
import Metal
import MidiWatchLayout

/// The names of all octaves side by side, as the shader reads them: how much of each pixel they cover.
enum NameAtlas {

    /// Of one name, in points; it is in the middle.
    static let cell = CGSize(width: 20, height: 12)

    static func font(size: CGFloat = OctaveName.fontSize) -> NSFont { .systemFont(ofSize: size, weight: .semibold) }

    /// Nil when there is no memory for it.
    static func texture(_ device: any MTLDevice, scale: CGFloat) -> (any MTLTexture)? {
        let width = Int((cell.width * scale).rounded()), height = Int((cell.height * scale).rounded())
        guard width > 0, height > 0, let context = CGContext(
            data: nil, width: width * OctaveName.texts.count, height: height, bitsPerComponent: 8,
            bytesPerRow: width * OctaveName.texts.count, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.setShouldSmoothFonts(false)
        let font = font(size: OctaveName.fontSize * scale)
        for (index, text) in OctaveName.texts.enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white]))
            // The bounds are from there.
            context.textPosition = .zero
            let ink = CTLineGetImageBounds(line, context)
            context.textPosition = CGPoint(
                x: CGFloat(index * width) + CGFloat(width) / 2 - ink.midX, y: ((CGFloat(height) - font.capHeight) / 2).rounded()
            )
            CTLineDraw(line, context)
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: context.width, height: height, mipmapped: false
        )
        guard let data = context.data, let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(
            region: MTLRegionMake2D(0, 0, context.width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: context.bytesPerRow
        )
        return texture
    }
}
