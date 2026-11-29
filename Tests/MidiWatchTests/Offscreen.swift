import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers
@testable import MidiWatch

/// An sRGB pixel.
struct Pixel: Equatable, CustomStringConvertible {
    let red: Int, green: Int, blue: Int

    init(red: Int, green: Int, blue: Int) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(_ color: ThemeColor) {
        self.init(red: Int(color.hex >> 16 & 0xFF), green: Int(color.hex >> 8 & 0xFF), blue: Int(color.hex & 0xFF))
    }

    /// Of a linear colour.
    init(linear: SIMD4<Float>) {
        func byte(_ value: Float) -> Int {
            Int((255 * (value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055)).rounded())
        }
        self.init(red: byte(linear.x), green: byte(linear.y), blue: byte(linear.z))
    }

    var sum: Int { red + green + blue }
    var description: String { "(\(red), \(green), \(blue))" }

    func isClose(to other: Pixel, within tolerance: Int = 2) -> Bool {
        abs(red - other.red) <= tolerance && abs(green - other.green) <= tolerance && abs(blue - other.blue) <= tolerance
    }
}

/// Draws scenes into a texture and reads them back.
final class Offscreen {

    struct Image {
        let width: Int, height: Int
        /// BGRA.
        let bytes: [UInt8]

        subscript(x: Int, y: Int) -> Pixel {
            let i = (y * width + x) * 4
            return Pixel(red: Int(bytes[i + 2]), green: Int(bytes[i + 1]), blue: Int(bytes[i]))
        }

        func alpha(_ x: Int, _ y: Int) -> Int { Int(bytes[(y * width + x) * 4 + 3]) }

        private var cgImage: CGImage {
            let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little)
            let provider = CGDataProvider(data: Data(bytes) as CFData)!
            return CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info, provider: provider,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent
            )!
        }

        func writePNG(_ url: URL) {
            let file = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
            CGImageDestinationAddImage(file, cgImage, nil)
            CGImageDestinationFinalize(file)
        }

        func nsImage(size: CGSize) -> NSImage { NSImage(cgImage: cgImage, size: size) }
    }

    static let device = MTLCreateSystemDefaultDevice()

    let renderer: RollRenderer
    private let queue: any MTLCommandQueue
    /// Of the last drawing.
    private(set) var gpuTime = 0.0

    init() throws {
        renderer = try RollRenderer(device: Self.device!)
        queue = Self.device!.makeCommandQueue()!
    }

    func texture(for scene: RollScene) -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: RollRenderer.pixelFormat, width: Int(scene.size.width * scene.scale),
            height: Int(scene.size.height * scene.scale), mipmapped: false
        )
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        return Self.device!.makeTexture(descriptor: descriptor)!
    }

    func draw(_ scene: RollScene, into texture: any MTLTexture) {
        let buffer = queue.makeCommandBuffer()!
        renderer.draw(scene, into: texture, commandBuffer: buffer)
        buffer.commit()
        buffer.waitUntilCompleted()
        gpuTime = buffer.gpuEndTime - buffer.gpuStartTime
    }

    func image(_ scene: RollScene) -> Image {
        let texture = texture(for: scene)
        draw(scene, into: texture)
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(
            &bytes, bytesPerRow: texture.width * 4,
            from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0
        )
        return Image(width: texture.width, height: texture.height, bytes: bytes)
    }
}
