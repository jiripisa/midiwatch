import AppKit
import CoreGraphics
import Foundation
import Metal
import MidiWatchCore
@testable import MidiWatchLayout
import Synchronization
import Testing
@testable import MidiWatch

@Suite("RollRenderer", .enabled(if: Offscreen.device != nil, "there is no Metal device"), .serialized)
struct RollRendererTests {

    private let offscreen: Offscreen

    init() throws {
        offscreen = try Offscreen()
    }

    private func scene(_ width: Double = 100, _ height: Double = 100, scale: CGFloat = 1) -> RollScene {
        RollScene(size: CGSize(width: width, height: height), scale: scale)
    }

    /// Keys of 17.2 points, 110 long, from x 14.7 to 135.3 at the bottom, 10 s in 200 points above them.
    /// The middles of C, C sharp, E, F and G.
    private let c = 23, cSharp = 30, e = 58, f = 75, g = 92
    private func inputs(_ change: (inout RollInputs) -> Void = { _ in }) -> RollInputs {
        var inputs = RollInputs()
        inputs.isRollOpen = true
        inputs.range = .fixed(60...71)
        inputs.window = 10
        inputs.now = 20
        change(&inputs)
        return inputs
    }

    private let size = CGSize(width: 150, height: 318)

    private func image(
        _ spans: [NoteSpan] = [], scale: CGFloat = 1, _ change: (inout RollInputs) -> Void = { _ in }
    ) -> Offscreen.Image {
        offscreen.image(RollScene(inputs(change), spans: spans, size: size, scale: scale))
    }

    private func span(_ note: UInt8, _ start: Double, _ end: Double?, _ velocity: Double = 1, _ channel: ChannelKey = channel1) -> NoteSpan {
        NoteSpan(note: note, channel: channel, velocity: velocity, start: start, end: end)
    }

    // MARK: Setup

    @Test("the target is sRGB, and the shader is compiled only once for a device")
    func setup() throws {
        #expect(RollRenderer.pixelFormat == .bgra8Unorm_srgb)
        let again = try RollRenderer(device: Offscreen.device!)
        #expect(again.pipeline === offscreen.renderer.pipeline)
        #expect(again.commandQueue === offscreen.renderer.commandQueue)
    }

    @Test("a shader that does not compile, or lacks a function, throws", arguments: ["this is no shader", "", "kernel void other() {}"])
    func badShader(source: String) {
        #expect(throws: (any Error).self) { try RollRenderer(device: Offscreen.device!, source: source, pipelines: RollPipelines { _ in }) }
    }

    @Test("no device throws as such")
    func noDevice() {
        #expect(throws: RollRenderer.Failure.noDevice) { try RollRenderer(device: nil) }
    }

    @Test("a failure is prepared and logged once for a device, with the error itself")
    func failureOnce() throws {
        let logged = Mutex<[String]>([])
        let pipelines = RollPipelines { error in logged.withLock { $0.append("\(error)") } }
        var errors: [String] = []
        for _ in 0..<5 {
            do {
                _ = try RollRenderer(device: Offscreen.device!, source: "this is no shader", pipelines: pipelines)
            } catch {
                errors.append("\(error)")
            }
        }
        #expect(errors.count == 5 && Set(errors).count == 1)
        #expect(logged.withLock { $0 } == Array(errors.prefix(1)))
        #expect(pipelines.attempts == 1)
        _ = try RollRenderer(device: Offscreen.device!, pipelines: pipelines)
        #expect(logged.withLock { $0.count } == 1, "what works is not logged")
    }

    @Test("a texture of another format is left as it is")
    func badTexture() throws {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 8, height: 8, mipmapped: false)
        descriptor.usage = .renderTarget
        descriptor.storageMode = .shared
        let texture = try #require(Offscreen.device?.makeTexture(descriptor: descriptor))
        let before = (0..<256).map { UInt8($0) }
        let all = MTLRegionMake2D(0, 0, 8, 8)
        texture.replace(region: all, mipmapLevel: 0, withBytes: before, bytesPerRow: 32)
        var scene = scene(8, 8)
        scene.trails = [RectInstance(CGRect(x: 0, y: 0, width: 8, height: 8), color: Theme.accent.linear)]
        offscreen.draw(scene, into: texture)
        var after = [UInt8](repeating: 0, count: 256)
        texture.getBytes(&after, bytesPerRow: 32, from: all, mipmapLevel: 0)
        #expect(after == before)
    }

    @Test("a scene without a size is only the background")
    func sceneWithoutSize() throws {
        let texture = offscreen.texture(for: scene(8, 8))
        var empty = scene(0, 0)
        empty.trails = [RectInstance(CGRect(x: 0, y: 0, width: 8, height: 8), color: Theme.accent.linear)]
        offscreen.draw(empty, into: texture)
        var pixel = [UInt8](repeating: 0, count: 4)
        texture.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(4, 4, 1, 1), mipmapLevel: 0)
        #expect(Pixel(red: Int(pixel[2]), green: Int(pixel[1]), blue: Int(pixel[0])).isClose(to: Pixel(Theme.background), within: 1))
    }

    // MARK: Colours

    @Test("the empty scene is the background, opaque")
    func empty() {
        let image = offscreen.image(scene(16, 16))
        for y in 0..<16 {
            for x in 0..<16 {
                #expect(image[x, y].isClose(to: Pixel(red: 0x10, green: 0x15, blue: 0x1B), within: 1))
                #expect(image.alpha(x, y) == 255)
            }
        }
    }

    @Test("a full-velocity trail's centre has its channel's colour", arguments: 0..<16)
    func channelColors(channel: Int) {
        let key = ChannelKey(group: 3, channel: UInt8(channel))
        let image = image([span(64, 15, nil, 1, key)])
        let expected = Pixel(red: Int(readme[channel] >> 16), green: Int(readme[channel] >> 8 & 0xFF), blue: Int(readme[channel] & 0xFF))
        #expect(image[e, 150].isClose(to: expected), "\(image[e, 150]) \(expected)")
    }

    private let readme = [
        0x5DDBBD, 0xF2B85D, 0x69B8FF, 0xF27D97, 0xA6D96A, 0xDF98E8, 0x67D9E8, 0xEE936B,
        0x91A6FF, 0xB7A0FF, 0xD6D36C, 0x82C5A2, 0xEA92C0, 0xB3C4D8, 0xC9A078, 0xF0D7AE,
    ]

    @Test("a soft note's trail is darker than a hard one's, and the softest still visible")
    func velocity() {
        let image = image([span(60, 15, nil, 0), span(64, 15, nil, 0.3), span(67, 15, nil, 1)])
        let softest = image[c, 150], soft = image[e, 150], hard = image[g, 150]
        #expect(softest.sum < soft.sum && soft.sum < hard.sum)
        #expect(softest.sum > image[130, 20].sum + 60)
        #expect(soft.isClose(to: Pixel(linear: Theme.channels[0].linear * 0.3)))
    }

    @Test("a key that does not sound is ivory or black")
    func unlitKeys() {
        let image = image()
        #expect(image[c, 290].isClose(to: Pixel(Theme.whiteKey)))
        #expect(image[cSharp, 220].isClose(to: Pixel(Theme.blackKey)))
    }

    @Test("a sounding key has its channel's colour by its brightness; black keys stay on top of it")
    func litKeys() {
        let image = image { $0.keys = [sounding(60), sounding(64, channel2, 0.5)] }
        #expect(image[c, 290].isClose(to: Pixel(Theme.channels[0])))
        let ivory = Theme.whiteKey.linear
        #expect(image[e, 290].isClose(to: Pixel(linear: ivory + (Theme.channels[1].linear - ivory) * 0.725)))
        // C sharp, over both its neighbours.
        for x in [27, 30, 33] { #expect(image[x, 240].isClose(to: Pixel(Theme.blackKey)), "\(x)") }
    }

    @Test("a soft note on a white key is clearly seen, in every colour, and a harder one more", arguments: 0..<16)
    func softKeys(channel: Int) {
        let key = ChannelKey(group: 0, channel: UInt8(channel))
        func difference(_ brightness: Double) -> Int {
            let lit = image { $0.keys = [sounding(60, key, brightness)] }[c, 290], ivory = Pixel(Theme.whiteKey)
            return abs(lit.red - ivory.red) + abs(lit.green - ivory.green) + abs(lit.blue - ivory.blue)
        }
        #expect(difference(0.2) >= 35, "\(difference(0.2))")
        #expect(difference(0.2) < difference(0.6) && difference(0.6) < difference(1))
    }

    @Test("a sounding black key")
    func litBlackKey() {
        let image = image { $0.keys = [sounding(61)] }
        #expect(image[cSharp, 240].isClose(to: Pixel(Theme.channels[0])))
        // Its rim stays dark, also beside lit white keys.
        for (x, y) in [(25, 240), (34, 240), (30, 269)] { #expect(image[x, y].isClose(to: Pixel(Theme.blackKey)), "\(x) \(y)") }
    }

    @Test("a split key shows both colours", arguments: [60, 61] as [UInt8])
    func stripes(note: UInt8) {
        let image = image { $0.keys = [sounding(note, channel1), sounding(note, channel2)] }
        let (left, right, y) = note == 60 ? (19, 28, 290) : (28, 32, 240)
        #expect(image[left, y].isClose(to: Pixel(Theme.channels[0])))
        #expect(image[right, y].isClose(to: Pixel(Theme.channels[1])))
    }

    /// The pixels of the name on the C key.
    private func name(_ image: Offscreen.Image) -> [Pixel] { (297..<309).flatMap { y in (17..<30).map { image[$0, y] } } }

    @Test("the name of an octave is on its key, dark on ivory; a sounding key covers it")
    func keyName() {
        let unlit = image()
        #expect(name(unlit).contains { $0.sum < 400 })
        let lit = name(image { $0.keys = [sounding(60)] })
        #expect(lit.allSatisfy { $0.isClose(to: Pixel(Theme.channels[0])) })
        // Nothing of it beside the key, nor on the next one.
        #expect((200..<310).allSatisfy { y in (36..<45).allSatisfy { x in y < 272 || unlit[x, y].isClose(to: Pixel(Theme.whiteKey)) } })
    }

    @Test("a name in the roll is muted, and a trail draws over it", arguments: RollOrientation.allCases)
    func rollName(orientation: RollOrientation) throws {
        let size = CGSize(width: 426, height: RollFrames.height(width: 426, orientation: orientation, isRollOpen: true, range: .fixed(KeyboardLayout.full88)))
        let inputs = inputs { $0.range = .fixed(KeyboardLayout.full88); $0.orientation = orientation; $0.window = 2 }
        let frames = inputs.frames(size: size)
        let place = try #require(RollLabels.octaves(frames).first { $0.note == 60 }?.rect)
        let lane = frames.keyboard.rect(for: 60).offsetBy(dx: frames.keys.minX, dy: frames.keys.minY).insetBy(dx: 1, dy: 1)
        func pixels(_ spans: [NoteSpan], in rect: CGRect) -> [Pixel] {
            let image = offscreen.image(RollScene(inputs, spans: spans, size: CGSize(width: 426, height: size.height.rounded(.up)), scale: 1))
            return (Int(rect.minY.rounded(.up))..<Int(rect.maxY)).flatMap { y in (Int(rect.minX.rounded(.up))..<Int(rect.maxX)).map { image[$0, y] } }
        }
        let muted = pixels([], in: place)
        #expect(muted.contains { $0.sum > 250 } && muted.allSatisfy { $0.sum <= Pixel(Theme.gridLine).sum + 6 })
        let covered = orientation == .rising
            ? CGRect(x: lane.minX, y: place.minY, width: lane.width, height: place.height) : CGRect(x: place.minX, y: lane.minY, width: place.width, height: lane.height)
        #expect(pixels([span(60, 0, nil)], in: covered).allSatisfy { $0.isClose(to: Pixel(Theme.channels[0]), within: 3) })
    }

    @Test("only the corners that are given are round")
    func someCorners() {
        var scene = scene()
        scene.trails = [RectInstance(CGRect(x: 20, y: 20, width: 20, height: 20), radius: 10, corners: [.bottomLeft], color: Theme.accent.linear)]
        let image = offscreen.image(scene)
        for (x, y) in [(20, 20), (39, 20), (39, 39)] { #expect(image[x, y].isClose(to: Pixel(Theme.accent)), "\(x) \(y)") }
        #expect(image[20, 39].isClose(to: Pixel(Theme.background), within: 1))
    }

    @Test("the names fit into the sizes the layout counts with, and into their cells")
    func nameSizes() {
        for (index, text) in OctaveName.texts.enumerated() {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NameAtlas.font()]))
            let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            let ink = CTLineGetImageBounds(line, context), size = OctaveName.size(UInt8(index * 12))
            #expect(ink.width <= size.width && ink.height <= size.height, "\(text): \(ink)")
            #expect(size.width + 2 <= NameAtlas.cell.width && size.height + 2 <= NameAtlas.cell.height)
        }
        #expect(OctaveName.texts.first == "C-1" && OctaveName.texts.last == "C9")
    }

    @Test("each name is in the middle of its own cell of the texture", arguments: [1.0, 2.0])
    func atlas(scale: Double) throws {
        let texture = try #require(NameAtlas.texture(Offscreen.device!, scale: scale))
        let width = Int(NameAtlas.cell.width * scale), height = Int(NameAtlas.cell.height * scale)
        #expect(texture.width == width * 11 && texture.height == height)
        var bytes = [UInt8](repeating: 0, count: texture.width * height)
        texture.getBytes(&bytes, bytesPerRow: texture.width, from: MTLRegionMake2D(0, 0, texture.width, height), mipmapLevel: 0)
        for (index, text) in OctaveName.texts.enumerated() {
            let columns = (0..<width).filter { x in (0..<height).contains { bytes[$0 * texture.width + index * width + x] > 60 } }
            let rows = (0..<height).filter { y in (0..<width).contains { bytes[y * texture.width + index * width + $0] > 60 } }
            let (left, right) = try (#require(columns.first), #require(columns.last))
            #expect(abs(Double(left + right + 1) - Double(width)) <= 2.5, "\(text): \(columns)")
            #expect(Double(right - left) <= (OctaveName.size(UInt8(index * 12)).width + 1) * scale, "\(text)")
            #expect(try abs(Double(#require(rows.first) + #require(rows.last) + 1) - Double(height)) <= 2.5, "\(text): \(rows)")
        }
    }

    @Test("a closed roll shows only the keyboard")
    func keyboardOnly() {
        let image = image([span(64, 15, nil)]) { $0.isRollOpen = false; $0.keys = [sounding(60)] }
        #expect(image[e, 80].isClose(to: Pixel(Theme.whiteKey)))
        #expect(image[c, 80].isClose(to: Pixel(Theme.channels[0])))
        #expect(image[e, 150].isClose(to: Pixel(Theme.background), within: 1))
    }

    @Test("grid lines: bars are brighter than beats, both brighter than the background")
    func grid() {
        // 16 s is a bar, 60 points under the top... each second is 20 points; 17 s a beat.
        let image = image()
        let bar = image[70, 120], beat = image[70, 140], none = image[70, 130]
        #expect(none.isClose(to: Pixel(Theme.background), within: 1))
        #expect(bar.sum > beat.sum + 20 && beat.sum > none.sum + 10)
    }

    @Test("dim darkens everything but the background")
    func dim() {
        let spans = [span(64, 15, nil)]
        let image = image(spans) { $0.dim = 0.5; $0.keys = [sounding(60)] }
        #expect(image[e, 150].isClose(to: Pixel(linear: Theme.channels[0].linear * 0.5)))
        #expect(image[g, 290].isClose(to: Pixel(linear: Theme.whiteKey.linear * 0.5)))
        #expect(image[c, 290].isClose(to: Pixel(linear: Theme.channels[0].linear * 0.5)))
        #expect(image[130, 30].isClose(to: Pixel(Theme.background), within: 1))
    }

    // MARK: Shape

    @Test("a rectangle on whole pixels is sharp, with nothing beside it")
    func sharp() {
        var scene = scene()
        scene.trails = [RectInstance(CGRect(x: 20, y: 30, width: 10, height: 10), color: Theme.accent.linear)]
        let image = offscreen.image(scene)
        for (x, y) in [(20, 30), (29, 30), (20, 39), (29, 39)] { #expect(image[x, y].isClose(to: Pixel(Theme.accent))) }
        for (x, y) in [(19, 35), (30, 35), (25, 29), (25, 40)] { #expect(image[x, y].isClose(to: Pixel(Theme.background), within: 1)) }
    }

    @Test("corners are rounded, and a radius over half the size is a circle")
    func corners() {
        var scene = scene()
        scene.trails = [RectInstance(CGRect(x: 20, y: 20, width: 20, height: 20), radius: 500, color: Theme.accent.linear)]
        let image = offscreen.image(scene)
        #expect(image[20, 20].isClose(to: Pixel(Theme.background), within: 1))
        #expect(image[30, 20].isClose(to: Pixel(Theme.accent), within: 12))
        #expect(image[30, 30].isClose(to: Pixel(Theme.accent)))
    }

    @Test("the glow reaches beyond the rectangle, fades, ends at its radius, and is stronger when brighter")
    func glow() {
        func column(_ velocity: Double) -> [Int] {
            let image = image([span(64, 15, nil, velocity)])
            // The trail ends at x 65.4, up from there.
            return (65..<86).map { image[$0, 190].sum }
        }
        let background = Pixel(Theme.background).sum
        let hard = column(1), soft = column(0.3)
        #expect(hard[1] > background + 60)
        #expect(hard[1] > hard[4] && hard[4] > hard[8])
        #expect(abs(hard[20] - background) <= 2)
        #expect(hard[1] > soft[1] && soft[1] > background + 5)
        // It reaches further, too.
        #expect(hard.filter { $0 > background + 5 }.count > soft.filter { $0 > background + 5 }.count)
    }

    @Test("the glow of one note leaves the colour of another as it is")
    func glowBelow() {
        // E and the F beside it, at full brightness.
        let image = image([span(64, 15, nil), span(65, 15, nil, 1, channel2)]) { $0.keys = [sounding(64), sounding(65, channel2)] }
        for x in [52, 58, 64] { #expect(image[x, 150].isClose(to: Pixel(Theme.channels[0])), "\(x)") }
        for x in [69, 75, 81] { #expect(image[x, 150].isClose(to: Pixel(Theme.channels[1])), "\(x)") }
        for x in [52, 58, 64] { #expect(image[x, 290].isClose(to: Pixel(Theme.channels[0])), "\(x)") }
        // The G beside the F does not sound.
        #expect(image[g, 290].isClose(to: Pixel(Theme.whiteKey)))
    }

    @Test("a sounding key glows below its front edge, an unlit one does not")
    func keyGlow() {
        let image = image { $0.keys = [sounding(60)] }
        #expect(image[c, 312].sum > Pixel(Theme.background).sum + 20)
        #expect(image[130, 312].isClose(to: Pixel(Theme.background), within: 1))
    }

    @Test("an instance outside the area does not smear into it")
    func outside() {
        var scene = scene(50, 50)
        for origin in [CGPoint(x: -40, y: 10), CGPoint(x: 60, y: 10), CGPoint(x: 10, y: -40), CGPoint(x: 10, y: 1e6)] {
            scene.trails.append(RectInstance(
                CGRect(origin: origin, size: CGSize(width: 30, height: 30)), color: Theme.accent.linear, glowRadius: 8, glowStrength: 1
            ))
        }
        let image = offscreen.image(scene)
        #expect((0..<50).allSatisfy { y in (0..<50).allSatisfy { image[$0, y].isClose(to: Pixel(Theme.background), within: 1) } })
    }

    @Test("an instance partly outside is cut at the edge, its place inside is the same")
    func partlyOutside() {
        var scene = scene(50, 50)
        scene.trails = [RectInstance(CGRect(x: -10, y: 20, width: 20, height: 10), color: Theme.accent.linear)]
        let image = offscreen.image(scene)
        #expect(image[0, 25].isClose(to: Pixel(Theme.accent)) && image[9, 25].isClose(to: Pixel(Theme.accent)))
        #expect(image[10, 25].isClose(to: Pixel(Theme.background), within: 1) && image[49, 25].isClose(to: Pixel(Theme.background), within: 1))
    }

    @Test("a scale of 2 has twice the pixels, at the same places")
    func retina() {
        let spans = [span(64, 15, nil)]
        let single = image(spans), double = image(spans, scale: 2)
        #expect(double.width == single.width * 2 && double.height == single.height * 2)
        for (x, y) in [(e, 150), (c, 290), (cSharp, 220), (130, 30)] {
            #expect(double[x * 2, y * 2].isClose(to: single[x, y]) && double[x * 2 + 1, y * 2 + 1].isClose(to: single[x, y]))
        }
        // The line of a bar is 1 point: 2 pixels.
        let line = (0..<60).filter { double[260, 210 + $0].sum > Pixel(Theme.background).sum + 60 }
        #expect(line.count == 2, "\(line)")
    }

    // MARK: Many frames

    @Test("frames in flight do not overwrite each other")
    func inFlight() throws {
        let queue = try #require(Offscreen.device?.makeCommandQueue())
        let colors = Theme.channels.prefix(6)
        let frames = colors.map { color in
            var scene = scene(64, 64)
            scene.trails = [RectInstance(CGRect(x: 0, y: 0, width: 64, height: 64), color: color.linear)]
            return (scene, offscreen.texture(for: scene), queue.makeCommandBuffer()!)
        }
        for (scene, texture, buffer) in frames { offscreen.renderer.draw(scene, into: texture, commandBuffer: buffer) }
        for (_, _, buffer) in frames { buffer.commit() }
        for ((_, texture, buffer), color) in zip(frames, colors) {
            buffer.waitUntilCompleted()
            var pixel = [UInt8](repeating: 0, count: 4)
            texture.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(32, 32, 1, 1), mipmapLevel: 0)
            #expect(Pixel(red: Int(pixel[2]), green: Int(pixel[1]), blue: Int(pixel[0])).isClose(to: Pixel(color)))
        }
    }

    @Test("its buffers are used again")
    func buffers() {
        var many = scene(64, 64)
        many.trails = (0..<2000).map { RectInstance(CGRect(x: $0 % 64, y: 0, width: 1, height: 1), color: Theme.accent.linear) }
        for _ in 0..<50 { _ = offscreen.image(many) }
        #expect((1...3).contains(offscreen.renderer.bufferCount))
    }

    /// 4K, the 128 keys, 5,000 notes of 2 s on 16 channels within 32 s.
    static func busyScene() -> (inputs: RollInputs, spans: [NoteSpan]) {
        var inputs = RollInputs()
        inputs.isRollOpen = true
        inputs.range = .fixed(KeyboardLayout.full128)
        inputs.window = 32
        inputs.now = 100
        let spans = (0..<5000).map { i in
            let start = 68.2 + Double(i) * 31.5 / 5000
            let end = start + 2
            return NoteSpan(
                note: UInt8(i * 37 % 128), channel: ChannelKey(group: 0, channel: UInt8(i % 16)),
                velocity: Double(i % 100) / 100, start: start, end: end < 100 ? end : nil
            )
        }
        inputs.keys = spans.filter { $0.end == nil }.map { sounding($0.note, $0.channel, $0.velocity) }
        return (inputs, spans)
    }

    @Test("5,000 trails take under 4 ms of the GPU")
    func gpuTime() throws {
        let (inputs, spans) = Self.busyScene()
        let clock = ContinuousClock()
        let size = CGSize(width: 1920, height: 1080)
        let builds = (0..<20).map { _ in clock.measure { _ = RollScene(inputs, spans: spans, size: size, scale: 2) } }.sorted()
        let scene = RollScene(inputs, spans: spans, size: size, scale: 2)
        #expect(scene.trails.count == 5000)
        let texture = offscreen.texture(for: scene)
        for _ in 0..<5 { offscreen.draw(scene, into: texture) }
        var encodes: [Duration] = []
        let times = (0..<20).map { _ in
            encodes.append(clock.measure { offscreen.draw(scene, into: texture) })
            return offscreen.gpuTime
        }.sorted()
        print("5,000 trails: GPU median \(times[10] * 1000) ms, maximum \(times[19] * 1000) ms; scene built in \(builds[10]) (median)")
        #expect(times[0] > 0)
        #expect(times[10] < 0.004)
    }

    // MARK: Pictures to look at

    @Test("pictures", .enabled(if: ProcessInfo.processInfo.environment["MIDIWATCH_PICTURES"] != nil))
    func pictures() throws {
        let directory = URL(filePath: ProcessInfo.processInfo.environment["MIDIWATCH_PICTURES"]!, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let channels = [0, 1, 9].map { ChannelKey(group: 0, channel: UInt8($0)) }
        let spans = (0..<40).map { i in
            let start = 92.2 + Double(i) * 0.2
            return NoteSpan(
                note: UInt8(48 + i * 7 % 36), channel: channels[i % 3], velocity: Double(i * 13 % 10 + 1) / 10,
                start: start, end: i > 35 ? nil : start + 0.15 + Double(i % 5) * 0.4
            )
        } + [
            NoteSpan(note: 64, channel: channels[0], velocity: 1, start: 98, end: nil),
            NoteSpan(note: 64, channel: channels[1], velocity: 0.8, start: 99, end: nil),
        ]
        var clock = ClockTracker()
        clock.start(at: 90)
        for tick in 0..<480 { clock.tick(at: 90 + Double(tick) / 48) }
        var base = RollInputs()
        base.range = .fixed(48...83)
        base.isRollOpen = true
        base.now = 100
        base.grid = clock
        base.keys = spans.filter { $0.end == nil || $0.end! > 100 }.map { sounding($0.note, $0.channel, $0.velocity) }

        func write(_ name: String, _ size: CGSize, _ change: (inout RollInputs) -> Void = { _ in }) {
            var inputs = base
            change(&inputs)
            offscreen.image(RollScene(inputs, spans: spans, size: size, scale: 2)).writePNG(directory.appending(path: name + ".png"))
        }
        let wide = CGSize(width: 560, height: 380)
        write("rising", wide)
        write("left-to-right", wide) { $0.orientation = .leftToRight }
        write("keyboard", CGSize(width: 560, height: 100)) { $0.isRollOpen = false }
        write("dimmed", wide) { $0.dim = Theme.dimmed }
        write("scrolled-back", wide) { $0.scrollBack = 4; $0.keys = [] }
        write("seconds-88-keys", CGSize(width: 900, height: 300)) { $0.grid = nil; $0.range = .fixed(KeyboardLayout.full88) }
        let busy = Self.busyScene()
        offscreen.image(RollScene(busy.inputs, spans: busy.spans, size: CGSize(width: 1920, height: 1080), scale: 1))
            .writePNG(directory.appending(path: "busy.png"))
    }
}
