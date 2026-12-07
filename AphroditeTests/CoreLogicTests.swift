import XCTest
import simd
@testable import Aphrodite

final class MorphExchangeTests: XCTestCase {
    func testPackageRoundTrip() throws {
        let p = MorphProfile.makeVenus()
        let data = Data("hello".utf8)
        let pkg = MorphPackage(profiles: [.init(profile: p, assets: [.init(name: "ref-1.jpg", role: "reference", sha256: Storage.sha256(data), data: data)])])
        let decoded = try MorphPackage.parse(try pkg.encoded())
        XCTAssertEqual(decoded.profiles.count, 1)
        XCTAssertEqual(decoded.profiles[0].profile.name, "Venus")
        XCTAssertEqual(decoded.profiles[0].profile.hair.length, .long)
        XCTAssertEqual(decoded.profiles[0].assets.first?.data, data)
    }

    func testIntegrityFailureRejected() throws {
        let p = MorphProfile.makeApollo()
        let pkg = MorphPackage(profiles: [.init(profile: p, assets: [.init(name: "x", role: "asset", sha256: "deadbeef", data: Data([1, 2, 3]))])])
        XCTAssertThrowsError(try MorphPackage.parse(try pkg.encoded()))
    }

    func testWindowsMinimalProfileImports() throws {
        let json = ##"{"characterName":"Selene","morphId":"WIN-0001","hair":{"length":"long","texture":"curly","style":"loose","color":"#3A2010","highlightColor":"#AA7744","highlightAmount":0.2,"density":0.8,"hairlineHeight":0.5,"strandWidth":0.5,"gravity":1,"stiffness":0.3,"damping":0.1,"bounce":0.4,"wind":0,"handInteraction":true,"shoulderCollision":true,"physicsEnabled":true}}"##
        let pkg = try MorphPackage.parse(Data(json.utf8))
        let p = pkg.profiles[0].profile
        XCTAssertEqual(p.name, "Selene")
        XCTAssertEqual(p.morphID, "WIN-0001")
        XCTAssertEqual(p.hair.texture, .curly)
        XCTAssertEqual(p.hair.color.hex, "#3A2010")
        XCTAssertEqual(p.body.presentation, .neutral) // defaulted
    }

    func testWindowsCollectionImports() throws {
        let json = #"{"characters":[{"name":"A"},{"name":"B"}]}"#
        XCTAssertEqual(try MorphPackage.parse(Data(json.utf8)).profiles.map { $0.profile.name }, ["A", "B"])
    }

    func testNewerFormatRejected() {
        let json = #"{"format":"aphrodite.morph","formatVersion":99,"profiles":[]}"#
        XCTAssertThrowsError(try MorphPackage.parse(Data(json.utf8)))
    }

    func testGarbageRejected() {
        XCTAssertThrowsError(try MorphPackage.parse(Data("not json".utf8)))
    }
}

final class HairSimulatorTests: XCTestCase {
    private func makeSim(_ mutate: (inout HairSettings) -> Void = { _ in }) -> HairSimulator {
        var s = HairSettings(); s.length = .long; mutate(&s)
        return HairSimulator(config: HairSimulator.Config(settings: s, budget: RenderBudget.forMode(.balanced)))
    }

    func testStrandsGenerated() {
        let sim = makeSim()
        XCTAssertGreaterThan(sim.strands.count, 20)
        XCTAssertTrue(sim.positions.allSatisfy { $0.count == RenderBudget.forMode(.balanced).particlesPerStrand })
    }

    func testSegmentLengthsPreserved() {
        let sim = makeSim()
        for _ in 0..<240 { sim.step(dt: 1.0 / 60, head: matrix_identity_float4x4, colliders: []) }
        for (s, pts) in sim.positions.enumerated() {
            for i in 1..<pts.count {
                XCTAssertEqual(simd_distance(pts[i], pts[i - 1]), sim.strands[s].segment, accuracy: sim.strands[s].segment * 0.35)
            }
        }
    }

    func testGravityPullsTipsDown() {
        let sim = makeSim()
        for _ in 0..<240 { sim.step(dt: 1.0 / 60, head: matrix_identity_float4x4, colliders: []) }
        let avgTipY = sim.positions.map { $0.last!.y }.reduce(0, +) / Float(sim.positions.count)
        let avgRootY = sim.positions.map { $0.first!.y }.reduce(0, +) / Float(sim.positions.count)
        XCTAssertLessThan(avgTipY, avgRootY)
    }

    func testHeadMotionProducesInertia() {
        let sim = makeSim { $0.stiffness = 0.1 }
        for _ in 0..<120 { sim.step(dt: 1.0 / 60, head: matrix_identity_float4x4, colliders: []) }
        let before = sim.positions[0].last!
        let rootBefore = sim.positions[0][0].x
        let moved = simd_float4x4.translation(SIMD3<Float>(0.2, 0, 0))
        sim.step(dt: 1.0 / 60, head: moved, colliders: [])
        let after = sim.positions[0].last!
        let rootShift = sim.positions[0][0].x - rootBefore
        XCTAssertGreaterThan(rootShift, 0.15)
        // Tip lags behind the root (momentum/inertia), it does not teleport with the head.
        XCTAssertLessThan(after.x - before.x, rootShift)
    }

    func testRootsStayPinnedToHead() {
        let sim = makeSim()
        let head = simd_float4x4.rotation(angle: 0.6, axis: SIMD3<Float>(0, 1, 0))
        sim.step(dt: 1.0 / 60, head: head, colliders: [])
        for (s, pts) in sim.positions.enumerated() {
            XCTAssertLessThan(simd_distance(pts[0], head.transformPoint(sim.strands[s].rootLocal)), 1e-4)
        }
    }

    func testParticlesStayOutsideSkull() {
        let sim = makeSim()
        for _ in 0..<200 { sim.step(dt: 1.0 / 60, head: matrix_identity_float4x4, colliders: []) }
        for pts in sim.positions {
            for p in pts.dropFirst(2) {
                XCTAssertGreaterThanOrEqual(simd_distance(p, HairSimulator.skullCenter), HairSimulator.skullRadius - 0.002)
            }
        }
    }

    func testHandColliderPushesHair() {
        let sim = makeSim()
        for _ in 0..<120 { sim.step(dt: 1.0 / 60, head: matrix_identity_float4x4, colliders: []) }
        let target = sim.positions[sim.positions.count / 2][5]
        let hand = SphereCollider(center: target, radius: 0.04, isHand: true)
        for _ in 0..<10 { sim.step(dt: 1.0 / 60, head: matrix_identity_float4x4, colliders: [hand]) }
        let inside = sim.positions.flatMap { $0.dropFirst(2) }.filter { simd_distance($0, hand.center) < hand.radius - 0.001 }
        XCTAssertTrue(inside.isEmpty, "\(inside.count) particles inside the hand collider")
    }

    func testPinchGrabsHair() {
        let sim = makeSim()
        for _ in 0..<60 { sim.step(dt: 1.0 / 60, head: matrix_identity_float4x4, colliders: []) }
        let p = sim.positions[0][4]
        sim.step(dt: 1.0 / 60, head: matrix_identity_float4x4, colliders: [], grabPoint: p)
        XCTAssertGreaterThan(sim.grabbedCount, 0)
        sim.step(dt: 1.0 / 60, head: matrix_identity_float4x4, colliders: [], grabPoint: nil)
        XCTAssertEqual(sim.grabbedCount, 0)
    }

    func testPonytailAndShortStylesBuild() {
        for style in HairStyle.allCases {
            for len in HairLength.allCases {
                let sim = makeSim { $0.style = style; $0.length = len }
                XCTAssertFalse(sim.strands.isEmpty, "\(style) \(len)")
            }
        }
    }
}

final class ClothSimulatorTests: XCTestCase {
    func testClothHangsAndStaysConnected() {
        let cloth = ClothSimulator(columns: 6, rows: 8, width: 0.4, height: 0.5)
        let top: (Int) -> SIMD3<Float> = { c in SIMD3<Float>(Float(c) * 0.08, 1, 0) }
        for _ in 0..<200 { cloth.step(dt: 1.0 / 60, top: top, down: SIMD3<Float>(0, -1, 0), colliders: []) }
        XCTAssertLessThan(cloth.positions[cloth.index(0, 7)].y, 1)
        XCTAssertEqual(cloth.positions[cloth.index(3, 0)], top(3))
        let d = simd_distance(cloth.positions[cloth.index(2, 3)], cloth.positions[cloth.index(2, 4)])
        XCTAssertEqual(d, 0.5 / 7, accuracy: 0.03)
    }
}

final class GestureTests: XCTestCase {
    private func hand(tips: Float, thumbToIndex: Float) -> HandSkeleton {
        let w = SIMD2<Float>(0, 0)
        let mcpY: Float = -0.1
        let tipY = -tips
        return HandSkeleton(wrist: w, thumbTip: SIMD2<Float>(0.0 + thumbToIndex, tipY), indexTip: SIMD2<Float>(0, tipY),
                            middleTip: SIMD2<Float>(0.02, tipY), ringTip: SIMD2<Float>(0.04, tipY), littleTip: SIMD2<Float>(0.06, tipY),
                            indexMCP: SIMD2<Float>(0, mcpY), middleMCP: SIMD2<Float>(0.02, mcpY), ringMCP: SIMD2<Float>(0.04, mcpY),
                            littleMCP: SIMD2<Float>(0.06, mcpY), confidence: 0.9)
    }
    func testOpenPalm() { XCTAssertEqual(GestureClassifier.classify(hand(tips: 0.2, thumbToIndex: 0.1)), .openPalm) }
    func testFist() { XCTAssertEqual(GestureClassifier.classify(hand(tips: 0.09, thumbToIndex: 0.1)), .fist) }
    func testPinch() { XCTAssertEqual(GestureClassifier.classify(hand(tips: 0.2, thumbToIndex: 0.01)), .pinch) }
    func testLowConfidence() {
        var h = hand(tips: 0.2, thumbToIndex: 0.1); h.confidence = 0.1
        XCTAssertEqual(GestureClassifier.classify(h), HandGesture.none)
    }
}

final class CommunicationsTests: XCTestCase {
    func testCodeExtraction() {
        XCTAssertEqual(CodeExtractor.extract("Your verification code is 482913. Do not share it."), "482913")
        XCTAssertEqual(CodeExtractor.extract("G-551203 is your Google verification code."), "551203")
        XCTAssertEqual(CodeExtractor.extract("Your login code: 123 456"), "123456")
        XCTAssertEqual(CodeExtractor.extract("Use 7731 as your one-time PIN"), "7731")
        XCTAssertNil(CodeExtractor.extract("See you at 7:30 tomorrow!"))
        XCTAssertNil(CodeExtractor.extract("Call me on 2024"))
    }

    func testTwilioMessageParsing() throws {
        let json = #"{"messages":[{"sid":"SM1","from":"+15550001","to":"+15550002","body":"Your code is 123456","date_sent":"Wed, 18 Aug 2010 20:01:40 +0000","direction":"inbound","status":"received"},{"sid":"SM2","from":"+15550002","to":"+15550001","body":"out","date_sent":"Wed, 18 Aug 2010 20:02:40 +0000","direction":"outbound-api","status":"sent"}]}"#
        let m = try TwilioClient.parseMessages(Data(json.utf8))
        XCTAssertEqual(m.count, 1)
        XCTAssertEqual(m[0].id, "SM1")
        XCTAssertEqual(m[0].date.timeIntervalSince1970, 1282161700, accuracy: 1)
        XCTAssertFalse(m[0].isTest)
    }

    func testTwilioNumberParsing() throws {
        let json = #"{"incoming_phone_numbers":[{"sid":"PN1","phone_number":"+15551234567","friendly_name":"(555) 123-4567","capabilities":{"sms":true,"voice":true,"mms":false},"status":"in-use"}]}"#
        let n = try TwilioClient.parseNumbers(Data(json.utf8))
        XCTAssertEqual(n.first?.phoneNumber, "+15551234567")
        XCTAssertEqual(n.first?.sms, true)
    }

    func testMalformedProviderResponse() {
        XCTAssertThrowsError(try TwilioClient.parseMessages(Data("{}".utf8)))
    }
}

final class MiscLogicTests: XCTestCase {
    func testGovernorThermalCaps() {
        XCTAssertEqual(PerformanceGovernor.effectiveMode(requested: .aaaLive, thermal: .nominal, recentMemoryWarning: false, lowPower: false, adaptive: true).mode, .aaaLive)
        XCTAssertEqual(PerformanceGovernor.effectiveMode(requested: .aaaLive, thermal: .serious, recentMemoryWarning: false, lowPower: false, adaptive: true).mode, .lite)
        XCTAssertTrue(PerformanceGovernor.effectiveMode(requested: .balanced, thermal: .critical, recentMemoryWarning: false, lowPower: false, adaptive: true).pause)
        XCTAssertEqual(PerformanceGovernor.effectiveMode(requested: .aaaLive, thermal: .nominal, recentMemoryWarning: true, lowPower: false, adaptive: true).mode, .lite)
        XCTAssertEqual(PerformanceGovernor.effectiveMode(requested: .aaaLive, thermal: .nominal, recentMemoryWarning: false, lowPower: true, adaptive: true).mode, .balanced)
        XCTAssertEqual(PerformanceGovernor.effectiveMode(requested: .lite, thermal: .fair, recentMemoryWarning: false, lowPower: false, adaptive: true).mode, .lite)
    }

    func testAddressResolution() {
        let s = "https://duckduckgo.com/?q="
        XCTAssertEqual(BrowserModel.resolve("tinder.com", searchEngine: s)?.absoluteString, "https://tinder.com")
        XCTAssertEqual(BrowserModel.resolve("https://example.org/a", searchEngine: s)?.absoluteString, "https://example.org/a")
        XCTAssertEqual(BrowserModel.resolve("best coffee", searchEngine: s)?.absoluteString, "https://duckduckgo.com/?q=best%20coffee")
        XCTAssertNil(BrowserModel.resolve("   ", searchEngine: s))
    }

    func testVoicePresets() {
        let fem = VoiceDSP.parameters(for: .preset(.customizedFeminine))
        let masc = VoiceDSP.parameters(for: .preset(.customizedMasculine))
        XCTAssertGreaterThan(fem.pitchCents, 0)
        XCTAssertLessThan(masc.pitchCents, 0)
        XCTAssertTrue(VoiceDSP.parameters(for: VoiceSettings()).bands.isEmpty)
        var extreme = VoiceSettings(); extreme.mode = .custom; extreme.pitchCents = 9999
        XCTAssertEqual(VoiceDSP.parameters(for: extreme).pitchCents, 1200)
    }

    func testScamDetector() {
        XCTAssertFalse(ScamDetector.analyze("Can you buy me a gift card? It's urgent, I'm at the hospital and need money").isEmpty)
        XCTAssertTrue(ScamDetector.analyze("Want to grab coffee on Saturday?").isEmpty)
    }

    func testFaceDeformation() {
        var f = FaceSettings(); f.jawWidth = 1.2
        let jaw = SIMD3<Float>(0.05, -0.08, 0.02)
        XCTAssertGreaterThan(FaceRig.deform(jaw, f).x, jaw.x)
        let brow = SIMD3<Float>(0.05, 0.04, 0.05)
        XCTAssertEqual(FaceRig.deform(brow, f).x, brow.x, accuracy: 1e-5)
    }

    func testColorHex() {
        XCTAssertEqual(RGBAColor(hex: "#FF8000")?.hex, "#FF8000")
        XCTAssertNil(RGBAColor(hex: "zz"))
    }

    func testCloneModeVoiceRules() {
        let lib = MorphLibrary()
        lib.cloneMode = .full
        if let venus = lib.profiles.first(where: { $0.name == "Venus" }) {
            lib.selectedAppearanceID = venus.id
            XCTAssertEqual(lib.effectiveVoice.mode, .customizedFeminine)
        }
        lib.cloneMode = .original
        XCTAssertEqual(lib.effectiveVoice.mode, .natural)
    }
}
