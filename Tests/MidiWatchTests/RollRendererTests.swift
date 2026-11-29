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
        #expect(soft.isClose(to: Pixel(linear: Theme.channels[0].linear * Float(0.2 + 0.8 * pow(0.3, 1.5)))))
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

    @Test("the name of an octave is on its key, dark on ivory, and stays there when the key sounds")
    func keyName() {
        let unlit = image()
        #expect(name(unlit).contains { $0.sum < 400 })
        let lit = name(image { $0.keys = [sounding(60)] })
        #expect(lit.contains { $0.sum < 300 } && lit.contains { $0.isClose(to: Pixel(Theme.channels[0])) })
        // The same pixels are those of the name.
        for (before, after) in zip(name(unlit), lit) where before.sum < 400 { #expect(after.sum < 400) }
        // Nothing of it beside the key, nor on the next one.
        #expect((200..<310).allSatisfy { y in (36..<45).allSatisfy { x in y < 272 || unlit[x, y].isClose(to: Pixel(Theme.whiteKey)) } })
    }

    /// Of WCAG.
    private func contrast(_ a: Pixel, _ b: Pixel) -> Double {
        func luminance(_ pixel: Pixel) -> Double {
            let linear = [pixel.red, pixel.green, pixel.blue].map { value -> Double in
                let part = Double(value) / 255
                return part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        let (dark, light) = (min(luminance(a), luminance(b)), max(luminance(a), luminance(b)))
        return (light + 0.05) / (dark + 0.05)
    }

    @Test("a name is readable on a lit key in every colour and at every velocity", arguments: 0..<16)
    func litName(channel: Int) {
        let key = ChannelKey(group: 0, channel: UInt8(channel))
        for brightness in [0, 0.2, 0.5, 0.8, 1] {
            let image = image(scale: 2) { $0.keys = [sounding(60, key, brightness)] }
            let face = image[c * 2, 280 * 2]
            let darkest = (594..<618).flatMap { y in (34..<60).map { image[$0, y] } }.min { $0.sum < $1.sum }!
            #expect(contrast(face, darkest) >= 4.5, "\(face) \(darkest)")
        }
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

    @Test("a glow fades, ends at its radius, and stays in its area")
    func glow() {
        var scene = scene()
        scene.glow = [RectInstance(
            CGRect(x: 40, y: 40, width: 20, height: 20), color: Theme.accent.linear, glowRadius: 12, glowStrength: 0.6,
            area: CGRect(x: 30, y: 40, width: 60, height: 20)
        )]
        let image = offscreen.image(scene), background = Pixel(Theme.background).sum
        let right = (60..<80).map { image[$0, 50].sum }
        #expect(right[1] > background + 60 && right[1] > right[4] && right[4] > right[8] && right[14] == background)
        #expect(image[38, 50].sum > background + 60)
        // Outside of the area.
        for (x, y) in [(50, 38), (50, 62), (29, 50)] { #expect(image[x, y].sum == background, "\(x) \(y)") }
    }

    /// The pixels of a roll that lie in the second lane, but not in the first one.
    @Test("a note that sounds leaves the lanes of its neighbours as they are", arguments: [(64, 65), (65, 64), (60, 61), (61, 60), (61, 62)], RollOrientation.allCases)
    func neighbours(notes: (UInt8, UInt8), orientation: RollOrientation) {
        var compared = 0
        for range in [RollRange.fixed(48...83), .fixed(KeyboardLayout.full88)] {
            let size = CGSize(width: 426, height: RollFrames.height(width: 426, orientation: orientation, isRollOpen: true, range: range).rounded(.up))
            let inputs = inputs { $0.range = range; $0.orientation = orientation; $0.window = 8 }
            let frames = inputs.frames(size: size), roll = frames.roll!
            func image(_ spans: [NoteSpan], _ keys: [SoundingKey]) -> Offscreen.Image {
                var inputs = inputs
                inputs.keys = keys
                return offscreen.image(RollScene(inputs, spans: spans, size: size, scale: 2))
            }
            let silent = image([], []), sounding = image([span(notes.0, 15, nil)], [MidiWatchTests.sounding(notes.0)])
            func lane(_ note: UInt8) -> CGRect { frames.keyboard.rect(for: note).offsetBy(dx: frames.keys.minX, dy: frames.keys.minY) }
            let (own, other) = (lane(notes.0), lane(notes.1))
            let isRising = orientation == .rising
            let (from, to) = isRising ? (other.minX, other.maxX) : (other.minY, other.maxY)
            for across in Int((from * 2).rounded(.up))..<Int(to * 2) {
                let place = (CGFloat(across) + 0.5) / 2
                // Edges are on whole pixels.
                guard isRising ? place < own.minX - 0.25 || place > own.maxX + 0.25 : place < own.minY - 0.25 || place > own.maxY + 0.25 else { continue }
                for along in stride(from: 0, to: Int((isRising ? roll.height : roll.width) * 2) - 2, by: 3) {
                    let (x, y) = isRising ? (across, Int(roll.minY * 2) + along) : (Int(roll.minX * 2) + 1 + along, across)
                    #expect(sounding[x, y] == silent[x, y], "\(x) \(y)")
                    compared += 1
                }
            }
        }
        #expect(compared > 0)
    }

    @Test("a black key's trail is set off from a white one under it, and from a note that touches it")
    func separated() {
        let image = image([span(60, 12, nil), span(61, 12, 15), span(61, 15, 19)], scale: 2)
        // C ends at 31.9, C sharp is from 25.2 to 35.3; up to 4 s ago.
        let across = (40..<64).map { image[$0, 340].sum }, along = (190..<210).map { image[60, $0].sum }
        let full = Pixel(Theme.channels[0]).sum
        #expect(across.contains { $0 < full / 2 } && across.first! > full - 20 && across.last! > full - 20, "\(across)")
        #expect(along.contains { $0 < full / 2 } && along.first! > full - 20 && along.last! > full - 20, "\(along)")
    }

    /// All with the notes at both its sides, on one channel, over all of the roll.
    @Test("between the trail of a black key and those of its neighbours there is a line on both sides", arguments: [1.0, 2.0], RollOrientation.allCases)
    func blackLines(scale: CGFloat, orientation: RollOrientation) {
        for range in [RollRange.automatic(PlayedOctaves(60...60)), .fixed(KeyboardLayout.full88), .fixed(KeyboardLayout.full128)] {
            for width in [426.0, 876] {
                let height = RollFrames.height(width: width, orientation: orientation, isRollOpen: true, range: range).rounded(.up)
                let size = CGSize(width: width, height: height)
                let inputs = inputs { $0.range = range; $0.orientation = orientation; $0.window = 8 }
                let frames = inputs.frames(size: size), roll = frames.roll!, isRising = orientation == .rising
                let image = offscreen.image(RollScene(inputs, spans: (59...73).map { span($0, 12, 19) }, size: size, scale: scale))
                for note in 60...72 as ClosedRange<UInt8> where KeyboardLayout.isBlack(note) {
                    let lane = frames.keyboard.rect(for: note).offsetBy(dx: frames.keys.minX, dy: frames.keys.minY)
                    let thickness = isRising ? lane.width : lane.height, middle = Int((isRising ? lane.midX : lane.midY) * scale)
                    // Two pixels cannot have a line, a fill and a line.
                    guard (thickness * scale).rounded() >= 3 else {
                        #expect(scale == 1 && !isRising && range == .fixed(KeyboardLayout.full128))
                        continue
                    }
                    let along = Int((isRising ? roll.midY : roll.midX) * scale)
                    let isFilled = (middle - 1...middle + 1).contains { across in
                        (isRising ? image[across, along] : image[along, across]).isClose(to: Pixel(Theme.channels[0]))
                    }
                    #expect(isFilled, "\(note) at \(thickness)")
                    for side in [-1, 1] {
                        let line = (0...Int(thickness * scale / 2) + 2).contains { step in
                            let pixel = isRising ? image[middle + side * step, along] : image[along, middle + side * step]
                            return pixel.isClose(to: Pixel(Theme.background), within: 1)
                        }
                        #expect(line, "\(note) at \(thickness), side \(side)")
                    }
                }
            }
        }
    }

    /// A roll at a quarter and three quarters of its window, when it is full, and later.
    @Test("filling pictures", .enabled(if: Pictures.directory != nil))
    func fillingPictures() throws {
        try FileManager.default.createDirectory(at: Pictures.directory!, withIntermediateDirectories: true)
        let spans = (0..<40).map { i in
            let start = 100 + 0.35 * Double(i)
            return NoteSpan(
                note: UInt8(60 + i * 5 % 17), channel: i % 3 == 0 ? channel2 : channel1, velocity: Double(i * 7 % 10 + 1) / 10, start: start,
                end: start + 0.2 + Double(i % 4) * 0.2
            )
        }
        for (name, now) in [("25", 102.0), ("75", 106), ("100", 108), ("150", 112)] {
            var clock = ClockTracker()
            clock.start(at: 95)
            for tick in 0...Int((now - 95) * 48) { clock.tick(at: 95 + Double(tick) / 48) }
            var inputs = inputs { $0.range = .automatic(PlayedOctaves(60...76)); $0.orientation = .leftToRight; $0.window = 8; $0.origin = 100 }
            inputs.now = now
            inputs.grid = clock
            let played = spans.filter { $0.start <= now }.map { $0.end! > now ? NoteSpan(note: $0.note, channel: $0.channel, velocity: $0.velocity, start: $0.start) : $0 }
            inputs.keys = played.filter { $0.end == nil }.map { sounding($0.note, $0.channel, $0.velocity) }
            offscreen.image(RollScene(inputs, spans: played, size: CGSize(width: 598, height: 260), scale: 2))
                .writePNG(Pictures.directory!.appending(path: "filling-\(name).png"))
        }
    }

    /// An octave of semitones that overlap, on one channel.
    @Test("semitone pictures", .enabled(if: Pictures.directory != nil), arguments: [1.0, 2.0], RollOrientation.allCases)
    func semitonePictures(scale: CGFloat, orientation: RollOrientation) throws {
        for (name, range) in [("auto", RollRange.automatic(PlayedOctaves(60...60))), ("88", .fixed(KeyboardLayout.full88)), ("128", .fixed(KeyboardLayout.full128))] {
            let height = RollFrames.height(width: 426, orientation: orientation, isRollOpen: true, range: range).rounded(.up)
            let inputs = inputs { $0.range = range; $0.orientation = orientation; $0.window = 8 }
            let spans = (60...72).map { NoteSpan(note: $0, channel: channel1, velocity: 0.9, start: 13 + Double($0 - 60) * 0.1, end: 18 + Double($0 % 3) * 0.4) }
            try FileManager.default.createDirectory(at: Pictures.directory!, withIntermediateDirectories: true)
            offscreen.image(RollScene(inputs, spans: spans, size: CGSize(width: 426, height: height), scale: scale))
                .writePNG(Pictures.directory!.appending(path: "semitones-\(orientation)-\(name)-\(Int(scale))x.png"))
        }
    }

    @Test("soft and loud notes are told apart in every colour", arguments: 0..<16)
    func levels(channel: Int) {
        let key = ChannelKey(group: 0, channel: UInt8(channel))
        let image = image([span(60, 12, 18, 20.0 / 127, key), span(62, 12, 18, 64.0 / 127, key), span(64, 12, 18, 127.0 / 127, key)])
        let soft = image[c, 120], medium = image[41, 120], loud = image[e, 120]
        #expect(medium.sum > soft.sum + 60 && loud.sum > medium.sum + 60, "\(soft) \(medium) \(loud)")
        #expect(soft.sum > Pixel(Theme.background).sum + 60)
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

    /// Each channel at eight velocities, held and ended.
    @Test("velocity picture", .enabled(if: Pictures.directory != nil))
    func velocityPicture() {
        var inputs = inputs { $0.range = .fixed(KeyboardLayout.full128); $0.window = 10 }
        inputs.now = 20
        let spans = (0..<128).map { note in
            let key = ChannelKey(group: 0, channel: UInt8(note / 8)), velocity = Double(16 * (note % 8) + 15) / 127
            return NoteSpan(note: UInt8(note), channel: key, velocity: velocity, start: 12, end: note % 2 == 0 ? 19 : nil)
        }
        offscreen.image(RollScene(inputs, spans: spans, size: CGSize(width: 1280, height: 330), scale: 2))
            .writePNG(Pictures.directory!.appending(path: "velocities.png"))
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
        #expect(scene.trails.count { $0.color != scene.background } == 5000)
        let texture = offscreen.texture(for: scene)
        // The GPU may be busy with other things, so it is enough that one of several attempts is within the limit.
        var medians: [Double] = []
        repeat {
            for _ in 0..<5 { offscreen.draw(scene, into: texture) }
            let times = (0..<20).map { _ in
                offscreen.draw(scene, into: texture)
                return offscreen.gpuTime
            }.sorted()
            #expect(times[0] > 0)
            medians.append(times[10])
            if times[10] >= 0.004 { Thread.sleep(forTimeInterval: 0.3) }
        } while medians.last! >= 0.004 && medians.count < 8
        print("5,000 trails: GPU medians \(medians.map { $0 * 1000 }) ms; scene built in \(builds[10]) (median)")
        #expect(medians.last! < 0.004, "\(medians)")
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
