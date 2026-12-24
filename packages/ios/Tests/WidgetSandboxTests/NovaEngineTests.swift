import XCTest
@testable import WidgetSandbox
@testable import WidgetSandboxNova

/// The Nova engine (packages/nova-engine) behind `QuickJSContext`: its host functions,
/// its answers to the sandbox's own needs, the bundles from source, and a widget rendered by it.
/// A build of the library that does not enforce all three limits (interrupt, memory, stack) is refused.
final class NovaEngineTests: QuickJSTestCase {
    private func context(_ backend: QuickJSBackend, memory: Int = 16 << 20) throws -> QuickJSContext {
        if backend == .nova { try XCTSkipUnless(QuickJSBackend.isNovaAvailable, "the Nova engine is not part of this build") }
        let js = QuickJSContext(memoryLimitBytes: memory, maxStackBytes: JSThread.jsStackLimit, backend: backend)
        XCTAssertNil(js.unavailableReason)
        XCTAssertEqual(js.backend, backend)
        return js
    }

    private func answer(_ js: QuickJSContext, _ code: String) -> String {
        do {
            let r = try js.evaluate(code, filename: "t.js")
            js.executePendingJobs { _ in }
            switch r {
            case .string(let s): return "string:" + s
            case .number(let n): return "number:\(n)"
            case .undefined: return "undefined"
            }
        } catch {
            return "threw:\(error)"
        }
    }

    func testTheEngineSaysWhatItIs() throws {
        let js = try context(.nova)
        XCTAssertTrue(js.engineDescription.hasPrefix("nova_embed "), js.engineDescription)
        XCTAssertNil(js.nativeContext)
    }

    /// Scripts with the first line of quickjs-ng 0.17's answer, recorded before that engine left this package.
    private static let answers: [(script: String, expected: String)] = [
        ("[1, 2, 3].map((x) => x * 2).join('-')", "string:2-4-6"),
        ("6 * 7", "number:42.0"),
        ("0.1 + 0.2", "number:0.30000000000000004"),
        ("-0", "number:-0.0"),
        ("1 / 3", "number:0.3333333333333333"),
        ("1e21", "number:1e+21"),
        ("NaN", "number:nan"),
        ("({})", "undefined"),
        ("undefined", "undefined"),
        ("null", "undefined"),
        ("true", "undefined"),
        ("12345678901234567890n", "undefined"),
        ("'a\\u0000b\\u00e9\\ud83c\\udf89'", "string:a\0bé🎉"),
        ("''", "string:"),
        ("'x'.repeat(100000).length", "number:100000.0"),
        ("throw new RangeError('r')", "threw:RangeError: r"),
        ("throw 'plain'", "threw:plain"),
        ("throw {name: 'N', message: 'm'}", "threw:N: m"),
        ("JSON.stringify({a: [1, {b: null, c: 'x\\u2028y'}], n: 1e21, e: -0})", "string:{\"a\":[1,{\"b\":null,\"c\":\"x\u{2028}y\"}],\"n\":1e+21,\"e\":0}"),
        ("[3, 1, 10, 2].sort().join() + [3, 1, 10, 2].sort((a, b) => a - b).join()", "string:1,10,2,31,2,3,10"),
        ("Array.from(new Uint8Array(new Float64Array([1.5, -0]).buffer)).join()", "string:0,0,0,0,0,0,248,63,0,0,0,0,0,0,0,128"),
        ("new Date(Date.UTC(2026, 10, 12, 22, 21, 5, 123)).toISOString()", "string:2026-11-12T22:21:05.123Z"),
        ("(123.456).toFixed(2) + (255).toString(16) + parseFloat('3.14e-2x')", "string:123.46ff0.0314"),
        ("var log = []; Promise.resolve(1).then((v) => log.push('a' + v)); Promise.reject(new Error('x')).catch((e) => log.push(e.message)); 'sync'", "string:sync"),
        ("log.join()", "string:a1,x"),
        ("function* g(n) { for (let i = 0; i < n; i++) yield i * i; } [...g(5)].join()", "string:0,1,4,9,16"),
        ("class A { #p = 1; get p() { return this.#p; } } new A().p", "number:1.0"),
        ("typeof Atomics + typeof WeakRef + typeof globalThis.os + typeof print", "string:objectfunctionundefinedundefined"),
        ("[] + {}", "string:[object Object]"),
        ("2 ** 53 + 2", "number:9.007199254740994e+15"),
        ("Math.sqrt(2) + Math.floor(-1.5) + Math.abs(-3) + Math.max(1, 2) + Math.round(2.5)", "number:7.414213562373095"),
    ]

    /// By design: the widget build has no Atomics or SharedArrayBuffer.
    private static let engineDifferences = ["typeof Atomics + typeof WeakRef + typeof globalThis.os + typeof print"]

    /// An exception's first line: QuickJS adds the stack after it, Nova has none.
    private func firstLine(_ answer: String) -> String {
        answer.hasPrefix("threw:") ? String(answer.prefix(while: { $0 != "\n" })) : answer
    }

    func testScriptsAnswerAsRecorded() throws {
        let js = try context(.nova)
        for (script, expected) in Self.answers {
            let actual = firstLine(answer(js, script))
            if Self.engineDifferences.contains(script) {
                XCTExpectFailure("no Atomics by design") { XCTAssertEqual(actual, expected, script) }
            } else {
                XCTAssertEqual(actual, expected, script)
            }
        }
    }

    func testSyntaxErrorsAndMissingFunctions() throws {
        let js = try context(.nova)
        XCTAssertTrue(answer(js, "var 1x").hasPrefix("threw:SyntaxError: "), answer(js, "var 1x"))
        XCTAssertThrowsError(try js.call("missing")) { XCTAssertEqual("\($0)", "missing is not a function") }
        XCTAssertTrue(answer(js, "import('x').then(() => 1, (e) => { globalThis.imp = e.name; }); 0").hasPrefix("number:0"))
    }

    func testStringsCrossByLength() throws {
        let js = try context(.nova)
        try js.evaluate("globalThis.echo = (s) => s + '|' + s.length;", filename: "t.js")
        XCTAssertEqual(try js.call("echo", ["a\u{0}b\u{0}é"]).string, "a\u{0}b\u{0}é|5")
        XCTAssertEqual(try js.evaluate("('x\\u0000y')", filename: "u.js").string, "x\u{0}y")
        XCTAssertEqual(try js.call("echo", [""]).string, "|0")
        XCTAssertEqual(try js.call("echo", [String(repeating: "я", count: 300_000)]).string?.hasSuffix("|300000"), true)
    }

    func testCapturedFunctionOutlivesItsGlobal() throws {
        let js = try context(.nova)
        try js.evaluate("globalThis.f = () => 'first';", filename: "t.js")
        XCTAssertTrue(js.captureGlobalFunction("f"))
        XCTAssertFalse(js.captureGlobalFunction("Math"))
        try js.evaluate("delete globalThis.f;", filename: "t.js")
        XCTAssertEqual(try js.call("f").string, "first")
        try js.evaluate("globalThis.f = () => 'second';", filename: "t.js")
        XCTAssertEqual(try js.call("f").string, "first", "the captured one is called")
        XCTAssertTrue(js.captureGlobalFunction("f"))
        XCTAssertEqual(try js.call("f").string, "second")
    }

    func testHostFunctionsSeeTheirArgumentsAsRecorded() throws {
        var seen: [[String]] = []
        let js = try context(.nova)
        js.registerFunction("__h") { args in
            seen.append(args)
            switch args.first {
            case "null": return .null
            case "number": return .number(-1.25)
            case "string": return .string("caf\u{e9} \u{1F389}")
            case "nul": return .string("cut\u{0}here")
            case "empty": return .string("")
            case "bytes": return .arrayBuffer(Data([1, 2, 3, 0, 255]))
            case "nobytes": return .arrayBuffer(Data())
            case "big": return .string(String(repeating: "\u{4E2D}", count: 200_000))
            default: return .undefined
            }
        }
        let answers = answer(js, """
            var out = [];
            out.push(String(__h('x', 'two', 'three')), String(__h('null')), __h('number'), __h('string'), __h('nul'), __h('empty') === '', \
            Array.from(new Uint8Array(__h('bytes'))).join(), __h('nobytes').byteLength, __h('big').length);
            __h(1, 1.5, -0, 1e21, NaN, Infinity, 123456789012345, 1e15);
            __h('a\\u0000b', {}, null, undefined, [1], true, function () {});
            __h();
            __h('\\ud83d lone', '\\u00e9');
            out.join('|')
            """)
        XCTAssertEqual(answers, "string:undefined|null|-1.25|caf\u{e9} \u{1F389}|cut|true|1,2,3,0,255|0|200000")
        XCTAssertEqual(seen, [["x", "two", "three"], ["null"], ["number"], ["string"], ["nul"], ["empty"], ["bytes"], ["nobytes"], ["big"], ["1", "1.5", "0", "1e+21", "nan", "inf", "123456789012345", "1000000000000000.0"], ["a", "", "", "", "", "", ""], [], ["\u{FFFD}\u{FFFD}\u{FFFD} lone", "é"]])
    }

    func testWordsAndOpsFunctions() throws {
        var seen: [String] = []
        let js = try context(.nova)
        js.registerWordsFunction("__w") { number, words, text in
            seen.append("w \(number) \(Array(words)) \(text.unicodeScalars.map { $0.value })")
        }
        js.registerOpsFunction("__o") { words, strings in
            seen.append("o \(Array(words)) \(Array(strings))")
        }
        _ = answer(js, """
            __w(3, new Float64Array([1.5, -2, 1e300]), 'a\\u0000\\u00e9');
            __w(4, new Float64Array(0), '');
            __w(5, new Int32Array(2), 'wrong array type');
            __w('5', new Float64Array(1), 'wrong first argument');
            __w(6, new Float64Array(new ArrayBuffer(32), 8, 2), 'a view');
            __o(new Int32Array([7, 2, -1, 2147483647]), 'str\\u0000ings');
            __o(new Int32Array(new ArrayBuffer(16), 4, 2), '');
            __o(new Float64Array(1), 'wrong array type');
            __o(new Int32Array(1), 5);
            0
            """)
        XCTAssertEqual(seen, ["w 3.0 [1.5, -2.0, 1e+300] [97, 0, 233]", "w 4.0 [] []", "w 6.0 [0.0, 0.0] [97, 32, 118, 105, 101, 119]", "o [7, 2, -1, 2147483647] [115, 116, 114, 0, 105, 110, 103, 115]", "o [0, 0] []"])
    }

    func testPromiseJobErrorsAreReported() throws {
        let js = try context(.nova)
        try js.evaluate("Promise.resolve().then(() => { throw new TypeError('in a job'); }); Promise.resolve().then(() => { globalThis.ran = 1; });", filename: "j.js")
        XCTAssertTrue(js.hasPendingJob)
        var errors: [String] = []
        js.executePendingJobs { errors.append($0.description) }
        XCTAssertFalse(js.hasPendingJob)
        XCTAssertEqual(try js.evaluate("ran", filename: "j.js").number, 1)
        XCTAssertTrue(errors.isEmpty, "a rejection is not a job error: \(errors)")
    }

    func testTheBundlesRunFromSource() throws {
        let r = SandboxResources.shared
        for (name, source) in [("sandbox-bundle.js", r.sandboxBundle), ("validator-bundle.js", r.validatorBundle)] {
            let js = try context(.nova, memory: 256 << 20)
            js.registerFunction("__host") { _ in .undefined }
            js.registerFunction("__hostBinary") { _ in .null }
            js.registerFunction("__twNode") { _ in .string("") }
            js.registerFunction("__diag") { _ in .undefined }
            XCTAssertThrowsError(try js.evaluateBytecode(r.sandboxBytecode ?? Data(), source: source))
            XCTAssertNoThrow(try js.evaluate(source, filename: name), name)
            XCTAssertEqual(try js.evaluate("typeof __twDispatch + typeof __twValidator", filename: "t.js").string, name.hasPrefix("sandbox") ? "functionundefined" : "undefinedobject")
        }
    }

    /// Each bundle is compiled once for the process and every Nova engine evaluates that shared code: the same globals as
    /// evaluating the source, in any number of engines, on any thread.
    func testTheBundlesRunFromCodeCompiledOnce() throws {
        let r = SandboxResources.shared
        for (name, source) in [("sandbox-bundle.js", r.sandboxBundle), ("validator-bundle.js", r.validatorBundle)] {
            var answers: [String] = []
            let lock = NSLock()
            let group = DispatchGroup()
            for _ in 0..<3 {
                group.enter()
                let thread = JSThread(name: "compiled-bundle")
                thread.async {
                    defer { group.leave() }
                    guard let js = try? self.context(.nova, memory: 256 << 20) else { return }
                    js.registerFunction("__host") { _ in .undefined }
                    js.registerFunction("__hostBinary") { _ in .null }
                    js.registerFunction("__twNode") { _ in .string("") }
                    js.registerFunction("__diag") { _ in .undefined }
                    let shared = (try? js.evaluateBundle(source, filename: name)) ?? false
                    let globals = (try? js.evaluate("typeof __twDispatch + typeof __twValidator + typeof atob", filename: "t.js").string) ?? "threw"
                    lock.lock()
                    answers.append("\(shared) \(globals ?? "nil")")
                    lock.unlock()
                }
            }
            XCTAssertEqual(group.wait(timeout: .now() + 60), .success)
            let expected = name.hasPrefix("sandbox") ? "true functionundefinedfunction" : "true undefinedobjectfunction"
            XCTAssertEqual(answers, Array(repeating: expected, count: 3), name)
        }
        XCTAssertGreaterThanOrEqual(NovaCompiledBundles.shared.compiledCount, 2)
    }

    func testABundleThatDoesNotCompileIsEvaluatedFromItsSource() throws {
        let js = try context(.nova)
        XCTAssertNil(NovaCompiledBundles.shared.script(for: "var x = ;", filename: "broken-bundle.js"))
        XCTAssertThrowsError(try js.evaluateBundle("var x = ;", filename: "broken-bundle.js")) { error in
            XCTAssertTrue("\(error)".contains("SyntaxError"), "\(error)")
        }
        XCTAssertTrue(try js.evaluateBundle("globalThis.fromBundle = 'yes'", filename: "small-bundle.js"))
        XCTAssertEqual(try js.evaluate("globalThis.fromBundle", filename: "t.js").string, "yes")
    }

    func testCpuDeadlineInterruptsTheEngine() throws {
        try XCTSkipUnless(QuickJSBackend.isNovaAvailable)
        let js = try context(.nova)
        js.cpuDeadline = QuickJSContext.threadCPUTime() + 0.05
        let t0 = QuickJSContext.threadCPUTime()
        XCTAssertThrowsError(try js.evaluate("for (;;) { try { for (;;) {} } catch (e) {} finally { } }", filename: "spin.js")) { XCTAssertTrue("\($0)".contains("interrupted"), "\($0)") }
        XCTAssertTrue(js.interrupted)
        XCTAssertLessThan(QuickJSContext.threadCPUTime() - t0, 0.5)
        js.interrupted = false
        js.cpuDeadline = .infinity
        XCTAssertEqual(try js.evaluate("1 + 1", filename: "t.js").number, 2)
        js.registerFunction("__h") { _ in
            js.cpuDeadline = -.infinity
            return .undefined
        }
        XCTAssertThrowsError(try js.evaluate("__h(); for (;;) {}", filename: "t.js"))
        XCTAssertTrue(js.interrupted)
    }

    /// Recursion in JavaScript and in the engine's own native code (bound functions, proxies, JSON, the parser) ends with
    /// a catchable error or a termination on an engine thread, never a stack overflow.
    func testRunawayRecursionIsARangeErrorOnAnEngineThread() throws {
        try XCTSkipUnless(QuickJSBackend.isNovaAvailable)
        let probes = [
            "var d = 0; function f() { d++; f(); } try { f(); } catch (e) { e.name + ':' + (d > 1000) }",
            "var d = 0; function g() { d++; [1].forEach(g); } try { g(); } catch (e) { e.name + ':' + (d > 300) }",
            "var f = function () {}; for (var i = 0; i < 1e5; i++) f = f.bind(null); try { f(); 'ran' } catch (e) { e.name }",
            "var p = { x: 1 }; for (var i = 0; i < 1e5; i++) p = new Proxy(p, {}); try { p.x } catch (e) { e.name }",
            "var a = []; for (var i = 0; i < 1e5; i++) a = [a]; try { JSON.stringify(a) } catch (e) { e.name }",
            "try { eval('['.repeat(1e5) + ']'.repeat(1e5)) } catch (e) { e.name }",
        ]
        let thread = JSThread(name: "nova.recursion")
        defer { thread.stop() }
        let answers: [String] = thread.sync {
            probes.map { probe in
                let js = QuickJSContext(memoryLimitBytes: 64 << 20, maxStackBytes: JSThread.jsStackLimit, backend: .nova)
                do {
                    let r = try js.evaluate(probe, filename: "r.js")
                    return r.string ?? "\(r)"
                } catch {
                    return "threw:\(error)"
                }
            }
        }
        XCTAssertEqual(answers[0], "RangeError:true")
        XCTAssertEqual(answers[1], "RangeError:true")
        for (probe, answer) in zip(probes.dropFirst(2), answers.dropFirst(2)) {
            XCTAssertTrue(["RangeError", "SyntaxError", "InternalError", "threw:InternalError: out of memory"].contains(answer), "\(probe): \(answer)")
        }
    }

    func testLocalTimeIsTheSystemTimeZone() throws {
        let js = try context(.nova)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        for (month, day, hour, minute) in [(1, 15, 12, 0), (7, 15, 12, 0), (3, 29, 12, 30), (10, 25, 12, 30)] {
            let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute)))
            XCTAssertEqual(answer(js, "new Date(2026, \(month - 1), \(day), \(hour), \(minute)).getTime()"), "number:\(date.timeIntervalSince1970 * 1000)")
            XCTAssertEqual(answer(js, "new Date(2026, \(month - 1), \(day), \(hour), \(minute)).getTimezoneOffset()"), "number:\(-Double(calendar.timeZone.secondsFromGMT(for: date)) / 60 + 0)")
        }
    }

    func testLimitsStopAWidget() throws {
        try XCTSkipUnless(QuickJSBackend.isNovaAvailable)
        let spin = try run("<p>x</p><script>for (;;) { try { for (;;) {} } catch (e) {} }</script>", engine: .nova).0
        XCTAssertTrue(spin.dead?.hasPrefix("CPU limit exceeded") == true, String(describing: spin.dead))
        let regexp = try run("<p>x</p><script>var s = 'a'.repeat(40) + 'b'; for (;;) { try { /(a+)+$/.test(s); } catch (e) {} }</script>", engine: .nova).0
        XCTAssertTrue(regexp.dead?.hasPrefix("CPU limit exceeded") == true, String(describing: regexp.dead))
        let hog = try run("<p>x</p><script>var keep = []; for (;;) keep.push(new Uint8Array(1 << 20).fill(1));</script>", engine: .nova).0
        XCTAssertTrue(hog.dead?.hasPrefix("Memory limit exceeded") == true, String(describing: hog.dead))
        let deep = try run("<p id=o>x</p><script>function f() { f(); } try { f(); } catch (e) { document.getElementById('o').textContent = e.name; }</script>", engine: .nova)
        XCTAssertNil(deep.0.dead)
        XCTAssertTrue(deep.1.joined().contains("RangeError"))
    }

    func testMemoryLimitStopsTheHeap() throws {
        try XCTSkipUnless(QuickJSBackend.isNovaAvailable)
        let js = try context(.nova, memory: 8 << 20)
        XCTAssertThrowsError(try js.evaluate("globalThis.keep = []; for (var n = 0; n < 200; n++) keep.push(new Uint8Array(1 << 20).fill(1));", filename: "m.js")) {
            XCTAssertTrue("\($0)".lowercased().contains("out of memory"), "\($0)")
        }
        XCTAssertGreaterThan(js.memoryUsed, 0)
    }

    // MARK: the engine and the host on Nova

    private func run(_ html: String, engine: QuickJSBackend, features: Set<String> = [], pools: Bool = false) throws -> (WidgetDiagnostics, [String]) {
        let renderer = RecordingRenderer()
        var options = WidgetHost.Options()
        options.engine = engine
        options.features = features
        options.pools = pools
        let host = try WidgetHost(html: html, theme: WidgetTheme(), width: 300, options: options, rendererFactory: { _, _, _ in renderer })
        let deadline = Date().addingTimeInterval(5)
        while !(host.diagnostics.rendered || host.diagnostics.dead != nil) && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let diagnostics = host.diagnostics
        host.destroy()
        return (diagnostics, renderer.messages)
    }

    private static let widget = """
        <style>.c { color: red }</style><div class="c" id="out">…</div><canvas id="cv" width="40" height="20"></canvas><script>
        var c = document.getElementById('cv').getContext('2d'); c.fillStyle = '#123456'; c.fillRect(1, 2, 3, 4);
        document.getElementById('out').textContent = 'sum ' + [1, 2, 3].reduce(function (a, b) { return a + b; }) + ' ' + JSON.stringify({ok: true});
        var p = document.createElement('p'); p.textContent = String(new Date(Date.UTC(2026, 0, 2)).getUTCDay()); document.body.appendChild(p);
        setTimeout(function () { p.setAttribute('data-late', 'yes'); }, 5);
        </script>
        """

    func testAWidgetRendersOnNova() throws {
        try XCTSkipUnless(QuickJSBackend.isNovaAvailable)
        for features in [Set<String>(), ["binaryOps", "canvasWords"]] {
            let (nova, novaMessages) = try run(Self.widget, engine: .nova, features: features)
            XCTAssertNil(nova.dead)
            XCTAssertTrue(nova.rendered)
            XCTAssertGreaterThan(novaMessages.count, 4)
            XCTAssertTrue(novaMessages.joined().contains("data-late"))
            XCTAssertTrue(novaMessages.joined().contains("sum 6 {\\\"ok\\\":true}"), "features \(features.sorted())")
            XCTAssertTrue(nova.diags["engine"]?.details.first?.hasPrefix("nova_embed ") == true, String(describing: nova.diags["engine"]))
            XCTAssertTrue(nova.diags["boot"]?.details.first?.contains("(compiled once") == true, String(describing: nova.diags["boot"]))
            XCTAssertNil(nova.diags["bytecode"], "no fallback diag: Nova never tries the .qbc")
        }
    }

    /// An engine this process has not registered never becomes another one: the widget stops.
    func testAnEngineThatIsNotRegisteredFailsClosed() throws {
        XCTAssertFalse(QuickJSBackend.isNativeAvailable || QuickJSBackend.isBoxedAvailable)
        for backend in [QuickJSBackend.native, .boxed] {
            let js = QuickJSContext(memoryLimitBytes: 8 << 20, backend: backend)
            let reason = try XCTUnwrap(js.unavailableReason)
            XCTAssertTrue(reason.hasSuffix("is not part of this build"), reason)
            XCTAssertThrowsError(try js.evaluate("1", filename: "t.js")) { XCTAssertEqual("\($0)", "engine fault: \(reason)") }
            XCTAssertThrowsError(try js.call("f"))
            XCTAssertFalse(js.captureGlobalFunction("f"))
            let (diagnostics, messages) = try run("<p>never</p><script>document.body.textContent = 'ran';</script>", engine: backend)
            XCTAssertEqual(diagnostics.dead, "Engine fault: \(reason)")
            XCTAssertFalse(messages.joined().contains("ran") || messages.joined().contains("never"))
        }
    }

    func testNovaIsTheDefault() {
        XCTAssertTrue(QuickJSBackend.isNovaAvailable, "the package links Nova on macOS")
        XCTAssertEqual([QuickJSBackend.default, .validatorDefault, WidgetHost.Options().engine, SandboxEngine().backend, EnginePool.shared.backend], Array(repeating: .nova, count: 5))
    }

    func testTheValidatorRunsOnNova() throws {
        try XCTSkipUnless(QuickJSBackend.isNovaAvailable)
        let saved = QuickJSBackend.validatorDefault
        defer { QuickJSBackend.validatorDefault = saved }
        QuickJSBackend.validatorDefault = .nova
        let (nova, messages) = try run(Self.widget, engine: .nova)
        XCTAssertNil(nova.dead)
        XCTAssertTrue(messages.joined().contains("sum 6"))
    }

    func testThePoolHandsOutOnlyTheBackendThatWasAskedFor() throws {
        try XCTSkipUnless(QuickJSBackend.isNovaAvailable)
        let pool = EnginePool.shared
        let (size, backend) = (pool.targetSize, pool.backend)
        defer { pool.backend = backend; pool.targetSize = size; pool.drain() }
        pool.backend = .nova
        pool.targetSize = 2
        XCTAssertNil(pool.take(features: [], backend: .native))
        let nova = try XCTUnwrap(pool.take(features: [], backend: .nova))
        XCTAssertEqual(nova.backend, .nova)
        nova.terminate()
        let (diagnostics, messages) = try run(Self.widget, engine: .nova, pools: true)
        XCTAssertNil(diagnostics.dead)
        XCTAssertTrue(messages.joined().contains("sum 6"))
    }
}
