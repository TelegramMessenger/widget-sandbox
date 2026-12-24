import XCTest
import QuartzCore
import WidgetSandboxProtocol
@testable import WidgetSandbox

final class Widget3DChannelTests: QuickJSTestCase {
    final class FakeSurface: Widget3DSurface {
        var onDiag: ((String, String) -> Void)?
        let lock = NSLock()
        var calls: [String] = []
        var bytes: [Int] = []
        var paused = true
        var stopped: String?
        var laidOut: [CGSize] = []

        func call(_ op: String, _ args: [Widget3DArgument]) -> HostReturn {
            lock.withLock {
                calls.append(op)
                bytes.append(args.reduce(0) { $0 + ($1.bytes?.length ?? 0) })
            }
            if op == "geometry", args.count > 3, args[3].bytes == nil { onDiag?("3d-rejected", "geometry \(args.count > 2 ? args[2].int : 0)") }
            if op == "size" { return .string("100,50,2") }
            return .undefined
        }
        func makeLayer() -> CALayer { CALayer() }
        func layout(_ layer: CALayer, size: CGSize, scale: CGFloat) { lock.withLock { laidOut.append(size) } }
        func setPaused(_ paused: Bool) { lock.withLock { self.paused = paused } }
        func stop(_ reason: String) { lock.withLock { stopped = reason } }
    }

    final class FakeBackend: Widget3DBackend {
        var isAvailable = true
        var adapterSource: String? = """
        (function (h) {
          const keep = h;
          globalThis.gl3d = {
            bind: (t) => keep('bind', t),
            call: (...a) => keep(...a),
          };
        })
        """
        let lock = NSLock()
        var made: [FakeSurface] = []
        func makeSurface() -> Widget3DSurface {
            let s = FakeSurface()
            lock.withLock { made.append(s) }
            return s
        }
    }

    final class SurfaceRenderer: Renderer, SurfaceHostingRenderer {
        let view = PlatformView(frame: CGRect(x: 0, y: 0, width: 300, height: 100))
        var onMessage: ((String) -> Void)?
        var onDiag: ((String, String) -> Void)?
        var surfaceLayer: ((String) -> CALayer?)?
        var surfaceLayout: ((String, CGSize, CGFloat, Bool) -> Void)?
        var layers: [String: CALayer] = [:]

        func load() { onMessage?("{\"type\":\"ready\"}") }

        func send(_ json: String) {
            guard let data = json.data(using: .utf8), let message = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let type = message["type"] as? String else { return }
            if type == "ops" {
                for case let op as [String: Any] in message["ops"] as? [Any] ?? [] {
                    var tokens: [String] = []
                    if op["name"] as? String == "data-tw3d", let v = op["value"] as? String { tokens.append(v) }
                    for case let pair as [Any] in op["attrs"] as? [Any] ?? [] where pair.first as? String == "data-tw3d" {
                        if let v = pair.last as? String { tokens.append(v) }
                    }
                    for token in tokens where layers[token] == nil {
                        if let layer = surfaceLayer?(token) {
                            layers[token] = layer
                            surfaceLayout?(token, CGSize(width: 100, height: 50), 2, true)
                        }
                    }
                }
                onMessage?("{\"type\":\"size\",\"width\":300,\"height\":100}")
            } else if type == "query", let qid = message["qid"] as? Int {
                DispatchQueue.main.async { [weak self] in self?.onMessage?("{\"type\":\"result\",\"qid\":\(qid),\"result\":null}") }
            }
        }

        func setTheme(_ theme: String) {}
        func evaluate(_ script: String, completion: @escaping (String?) -> Void) { completion(nil) }
        func destroy() {}
    }

    private func wait(_ condition: () -> Bool, timeout: TimeInterval = 10) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func host(_ html: String, backend: FakeBackend = FakeBackend(), pools: Bool = false) -> (WidgetHost, SurfaceRenderer, Widget3DChannel) {
        let renderer = SurfaceRenderer()
        let channel = Widget3DChannel(backend: backend)
        var options = WidgetHost.Options()
        options.sideChannels = [{ channel }]
        options.pools = pools
        let host = try! WidgetHost(html: html, theme: WidgetTheme(), width: 300, options: options, rendererFactory: { _, _, _ in renderer })
        return (host, renderer, channel)
    }

    /// What a script's `__tw3d(op, token, ...)` would ask of the channel. No engine of this package hands typed arrays
    /// over in place, so the tests ask it themselves.
    @discardableResult private func call(_ channel: Widget3DChannel, _ op: String, _ token: Double, _ buffers: [UInt8]..., then: Widget3DArgument...) -> String {
        let pointers = buffers.map { buffer in
            let pointer = UnsafeMutableRawBufferPointer.allocate(byteCount: buffer.count, alignment: 16)
            pointer.copyBytes(from: buffer)
            return pointer
        }
        defer { pointers.forEach { $0.deallocate() } }
        let bytes = pointers.map { Widget3DArgument.bytes(Widget3DBytes(borrowedPointer: UnsafeRawPointer($0.baseAddress!), length: $0.count, kind: .other)) }
        switch channel.call([.string(op), .number(token)] + then + bytes) {
        case let .number(value): return String(Int(value))
        case let .string(value): return value
        default: return ""
        }
    }

    func testSurfaceReachesTheRenderer() {
        let backend = FakeBackend(), renderer = SurfaceRenderer()
        let channel = Widget3DChannel(backend: backend)
        channel.connect(renderer)
        XCTAssertEqual(call(channel, "bind", 1), "1")
        renderer.send(#"{"type":"ops","ops":[{"name":"data-tw3d","value":"1"}]}"#)
        call(channel, "frame", 1, [UInt8](repeating: 0, count: 64))
        XCTAssertEqual(call(channel, "size", 1), "100,50,2")
        XCTAssertEqual(channel.surfaceCount, 1)
        XCTAssertNotNil(renderer.layers["1"])
        let surface = backend.made.first
        XCTAssertEqual(surface?.calls, ["frame", "size"])
        XCTAssertEqual(surface?.bytes.first, 64)
        XCTAssertEqual(surface?.laidOut, [CGSize(width: 100, height: 50)])
        XCTAssertEqual(surface?.paused, false)
        channel.destroy()
    }

    func testSurfacesAreCappedAndForgedTokensGetNoLayer() {
        let renderer = SurfaceRenderer()
        let channel = Widget3DChannel(backend: FakeBackend())
        channel.connect(renderer)
        XCTAssertEqual((1 ... 40).filter { call(channel, "bind", Double($0)) == "1" }.count, Widget3DChannel.defaultMaxSurfaces)
        for token in [0, -1, 2_000_000, Double.nan, .infinity] {
            XCTAssertEqual(call(channel, "bind", token), "", "\(token)")
        }
        if case .undefined = channel.call([.string("bind"), .string("1")]) {} else { XCTFail("a text is no token") }
        XCTAssertEqual(channel.surfaceCount, Widget3DChannel.defaultMaxSurfaces)
        for forged in ["999", "0", "-1", "01", "1e0", " 1", "1 ", "+1", "", "99999999"] {
            XCTAssertNil(renderer.surfaceLayer?(forged), forged)
        }
        XCTAssertNotNil(renderer.surfaceLayer?("1"))
        channel.destroy()
    }

    func testHugeBuffersAreRejected() {
        let backend = FakeBackend()
        let channel = Widget3DChannel(backend: backend, maxBytesPerCall: 1 << 20)
        var rejected: [String] = []
        channel.onDiag = { if $0 == "3d-rejected" { rejected.append($1) } }
        call(channel, "bind", 1)
        let big = [UInt8](repeating: 0, count: 1 << 20)
        call(channel, "geometry", 1, big, big, then: .number(1))
        call(channel, "geometry", 1, [UInt8](repeating: 0, count: 36), then: .number(2))
        call(channel, "geometry", 1, then: .number(3), .string("not bytes"))
        XCTAssertEqual(backend.made.first?.calls, ["geometry", "geometry"])
        XCTAssertEqual(backend.made.first?.bytes, [36, 0])
        XCTAssertEqual(rejected, ["geometry: 2097152 bytes in one call", "geometry 3"])
        channel.destroy()
    }

    func testCallsAfterDestroyDoNothingAndTheRendererIsReleased() {
        let backend = FakeBackend(), renderer = SurfaceRenderer()
        let channel = Widget3DChannel(backend: backend)
        channel.connect(renderer)
        call(channel, "bind", 1)
        channel.destroy()
        XCTAssertTrue(channel.isDestroyed)
        XCTAssertEqual(channel.surfaceCount, 0)
        XCTAssertEqual(backend.made.first?.stopped, "destroyed")
        XCTAssertNil(renderer.surfaceLayer)
        XCTAssertNil(renderer.surfaceLayout)
        XCTAssertEqual(call(channel, "bind", 2), "0")
        XCTAssertEqual(call(channel, "frame", 1, [0, 0, 0, 0]) + call(channel, "size", 1), "")
        channel.connect(renderer)
        XCTAssertNil(renderer.surfaceLayer)
        XCTAssertEqual(backend.made.count, 1)
        XCTAssertEqual(backend.made.first?.calls, [])
    }

    func testPooledHostsGetAFreshChannelEachTime() {
        EnginePool.shared.prewarm(2)
        defer { EnginePool.shared.targetSize = 0 }
        var previous: Widget3DChannel?
        for round in 0 ..< 3 {
            let (host, _, channel) = host("<p>\(round)</p>", pools: true)
            wait { host.diagnostics.rendered }
            XCTAssertNil(host.diagnostics.dead)
            XCTAssertFalse(channel === previous)
            host.destroy()
            wait { channel.isDestroyed }
            XCTAssertTrue(channel.isDestroyed)
            previous = channel
        }
    }

    func testHostTeardownDestroysTheChannel() {
        let (host, renderer, channel) = host("<p>x</p>")
        wait { renderer.surfaceLayer != nil && host.diagnostics.rendered }
        XCTAssertEqual(call(channel, "bind", 1), "1")
        host.destroy()
        wait { channel.isDestroyed && renderer.surfaceLayer == nil }
        XCTAssertTrue(channel.isDestroyed)
        XCTAssertNil(renderer.surfaceLayer)
        XCTAssertEqual(channel.surfaceCount, 0)
    }

    func testCallsBeforeConnectWorkAndLayersComeAfterConnect() {
        let backend = FakeBackend()
        let channel = Widget3DChannel(backend: backend)
        XCTAssertEqual(call(channel, "bind", 3) + call(channel, "size", 3), "1100,50,2")
        XCTAssertEqual(channel.surfaceCount, 1)
        let renderer = SurfaceRenderer()
        XCTAssertNil(renderer.surfaceLayer?("3"))
        channel.connect(renderer)
        XCTAssertNotNil(renderer.surfaceLayer?("3"))
        renderer.surfaceLayout?("3", CGSize(width: CGFloat.infinity, height: 10), 2, true)
        renderer.surfaceLayout?("3", CGSize(width: 10, height: 10), CGFloat.nan, true)
        let surface = backend.made.first
        XCTAssertEqual(surface?.laidOut, [])
        XCTAssertEqual(surface?.paused, true)
        channel.setVisible(false)
        renderer.surfaceLayout?("3", CGSize(width: 10, height: 10), 2, true)
        XCTAssertEqual(surface?.paused, true)
        channel.setVisible(true)
        renderer.surfaceLayout?("3", CGSize(width: 10, height: 10), 2, true)
        XCTAssertEqual(surface?.paused, false)
        channel.destroy()
    }

    func testBorrowedBytesCopyAndPerChannelLimits() {
        let values: [UInt8] = [1, 2, 3, 4]
        let copied = values.withUnsafeBytes { Widget3DBytes(borrowedPointer: $0.baseAddress!, length: $0.count, kind: .other).copy() }
        XCTAssertEqual(Array(copied), values)
        let channel = Widget3DChannel(backend: FakeBackend(), maxSurfaces: 1000, maxBytesPerCall: Int.max)
        XCTAssertEqual(channel.maxSurfaces, Widget3DChannel.defaultMaxSurfaces * 4)
        XCTAssertEqual(channel.maxBytesPerCall, Widget3DChannel.defaultMaxBytesPerCall)
    }

    /// Nova copies typed arrays, so the channel installs nothing there, says so, and the widget goes on.
    func testNovaGetsNoChannel() {
        let backend = FakeBackend()
        let (host, _, _) = host("<p>x</p><script>console.log('r:' + typeof gl3d + typeof __tw3d);</script>", backend: backend)
        wait { host.diagnostics.rendered && !host.diagnostics.logs.isEmpty }
        XCTAssertNil(host.diagnostics.dead)
        XCTAssertEqual(host.diagnostics.logs.map { $0.text }, ["r:undefinedundefined"])
        XCTAssertEqual(host.diagnostics.diags["3d"]?.details.first, "not available on Nova")
        XCTAssertTrue(backend.made.isEmpty)
        host.destroy()
    }

    func testUnavailableBackendInstallsNothing() {
        let backend = FakeBackend()
        backend.isAvailable = false
        let channel = Widget3DChannel(backend: backend)
        channel.onDiag = { XCTFail("\($0) \($1)") }
        let js = QuickJSContext(memoryLimitBytes: 8 << 20)
        channel.install(in: js)
        XCTAssertEqual((try? js.evaluate("typeof gl3d + typeof __tw3d", filename: "t.js"))?.string, "undefinedundefined")
        XCTAssertEqual(call(channel, "bind", 1), "0")
        channel.destroy()
    }
}
