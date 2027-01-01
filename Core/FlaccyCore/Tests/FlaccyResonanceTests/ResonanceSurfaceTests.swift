import CoreGraphics
import Foundation
import Metal
import Testing
@testable import FlaccyResonance

@Suite struct ResonanceCarriedTests {
    @Test func aPartShowsFromItsMomentToTheOneItLeavesAt() {
        var carried = ResonanceCarried()
        #expect(carried.strength(at: 0) == 0 && !carried.hasLeft(at: 1e9))
        carried.take(at: 10)
        #expect(carried.strength(at: 9.999) == 0 && carried.strength(at: 10) == 1 && carried.strength(at: 500) == 1)
        #expect(carried.isToCome(after: 9) && !carried.isToCome(after: 10))
        carried.leave(at: 12)
        #expect(carried.strength(at: 11.999) == 1 && carried.strength(at: 12) == 0 && carried.hasLeft(at: 12))
    }

    /// The views are back half-way between two frames. The frame after that still has all of the part, in case the display is
    /// one behind with them, the next one half of it and the third nothing.
    @Test func itFadesOverTwoFrames() {
        let frame = 1.0 / 64
        var carried = ResonanceCarried()
        carried.take(at: 0)
        carried.leave(at: 10 + frame / 2, fadingFor: 2 * frame)
        #expect([0.5, 1.5, 2.5].map { carried.strength(at: 10 + $0 * frame) } == [1, 0.5, 0])
    }

    @Test func itComesFlatGivesInAndLiesFlatAgainBeforeItLeaves() {
        var carried = ResonanceCarried()
        carried.take(at: 10)
        #expect(carried.looseness(at: 10) == 0)
        #expect(carried.looseness(at: 11) == 1)
        carried.flatten(at: 20)
        #expect(carried.looseness(at: 20) == 1)
        #expect(carried.looseness(at: 20 + ResonanceCarried.flattening) == 0)
    }

    @Test func theSoonestLeavingCountsAndATakingStartsOver() {
        var carried = ResonanceCarried()
        carried.take(at: 1)
        carried.leave(at: 7)
        carried.leave(at: 5)
        carried.leave(at: 8)
        #expect(!carried.hasLeft(at: 4.999) && carried.hasLeft(at: 5))
        carried.take(at: 9)
        #expect(carried.strength(at: 100) == 1)
    }
}

@Suite struct ResonanceGlideTests {
    @Test func aGlideStartsWhereItIsAndEndsWhereItShould() {
        var glide = ResonanceGlide(0)
        glide.go(to: 1, over: 2, at: 10)
        #expect(glide.value(at: 9) == 0 && glide.value(at: 11) == 0.5 && glide.value(at: 12) == 1)
        glide.go(to: 0, over: 1, at: 11)
        #expect(abs(glide.value(at: 11) - 0.5) < 1e-6 && glide.value(at: 12) == 0)
    }

    @Test func aSpringOvershootsAndComesToRestInItsTime() {
        var glide = ResonanceGlide(1)
        glide.go(to: 0.86, over: 0.42, at: 0, .sprung(damping: 0.76))
        let path = (0...420).map { glide.value(at: Double($0) / 1_000) }
        #expect(path.min() ?? 1 < 0.86 && path.min() ?? 0 > 0.85)
        #expect(abs(path[400] - 0.86) < 0.001 && glide.value(at: 0.42) == 0.86)
    }
}

@Suite struct ResonanceSlideTests {
    @Test func aRunningTitleComesBackToItsBeginning() {
        let slide = ResonanceSlide(began: 100, seconds: 8, distance: 240)
        #expect(slide.offset(at: 99) == 0 && slide.offset(at: 100) == 0)
        #expect(abs(slide.offset(at: 104) - 120) < 1e-9)
        #expect(slide.offset(at: 108) < 1e-6 && abs(slide.offset(at: 110) - 60) < 1e-6)
    }
}

@Suite struct ResonanceAreaTests {
    @Test func aRoundCornerIsAQuarterCircleAndAContinuousOneNoLongerThanItsSide() {
        #expect(ResonanceArea(centre: .zero, half: SIMD2(50, 50), radius: 20).corner == SIMD2(20, 2))
        #expect(ResonanceArea(centre: .zero, half: SIMD2(50, 50), radius: 50, isContinuous: true).corner.x == 50)
        #expect(ResonanceArea(centre: .zero, half: SIMD2(160, 160), radius: 20, isContinuous: true).corner.x < 26)
    }

    @Test func halfWayIsHalfWay() {
        let one = ResonanceArea(centre: SIMD2(0, 0), half: SIMD2(10, 10), radius: 4), other = ResonanceArea(centre: SIMD2(100, 20), half: SIMD2(30, 50), radius: 8)
        #expect(one.toward(other, share: 0) == one && one.toward(other, share: 1) == other)
        #expect(one.toward(other, share: 0.5) == ResonanceArea(centre: SIMD2(50, 10), half: SIMD2(20, 30), radius: 6))
    }
}

/// What is drawn on the water in a view's place has to be that view, dot for dot.
@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) struct ResonancePrintTests {
    private func print(
        over frame: CGRect, window: CGRect? = nil, stiff: [CGRect] = [], slide: ResonanceSlide? = nil, _ draw: (CGContext) -> Void
    ) throws -> ResonancePrint? {
        ResonancePrint(over: frame, window: window, scale: 3, stiff: stiff, slide: slide, device: try #require(MTLCreateSystemDefaultDevice()), draw)
    }

    private func cells(_ print: ResonancePrint) -> [ResonancePrint.Cell] {
        Array(UnsafeBufferPointer(start: print.cells.contents().bindMemory(to: ResonancePrint.Cell.self, capacity: print.count), count: print.count))
    }

    private func pixel(_ print: ResonancePrint, _ x: Int, _ y: Int) -> [UInt8] {
        var pixel: [UInt8] = [9, 9, 9, 9]
        print.picture.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
        return pixel
    }

    @Test func aPictureCoversWholePixelsAndStandsTheRightWayUp() throws {
        let made = try #require(try print(over: CGRect(x: 10.1, y: 20, width: 40, height: 30)) { context in
            context.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!, components: [1, 0, 0, 1])!)
            context.fill(CGRect(x: 10.1, y: 20, width: 40, height: 10))
        })
        #expect(made.picture.width == 121 && made.picture.height == 90)
        #expect(abs(made.corner.x - 10) < 1e-4 && made.corner.y == 20)
        #expect(pixel(made, 60, 5) == [0, 0, 255, 255] && pixel(made, 60, 60) == [0, 0, 0, 0])
    }

    @Test func onlyWhatHasSomethingInItIsDrawn() throws {
        let made = try #require(try print(over: CGRect(x: 0, y: 0, width: 80, height: 80)) { $0.fill(CGRect(x: 1, y: 1, width: 4, height: 4)) })
        #expect(made.count == 1 && cells(made)[0].corner == SIMD2(0, 0) && cells(made)[0].size == SIMD2(24, 24))
        #expect(try print(over: CGRect(x: 0, y: 0, width: 80, height: 80)) { _ in } == nil)
        #expect(try print(over: CGRect(x: 0, y: 0, width: 0, height: 10)) { _ in } == nil)
    }

    @Test func aButtonRidesInOnePieceAndTheWordsBesideItDoNot() throws {
        let button = CGRect(x: 100, y: 200, width: 40, height: 40)
        let made = try #require(try print(over: CGRect(x: 60, y: 200, width: 80, height: 40), stiff: [button]) { $0.fill(CGRect(x: 60, y: 200, width: 80, height: 40)) })
        let found = cells(made)
        #expect(found.count == 50 && found.filter { $0.stiff == 1 }.count == 25 && found.filter { $0.stiff == 0 }.count == 25)
        #expect(made.middles == [SIMD2(120, 220)])
    }

    @Test func aTitleLongerThanItsPlaceShowsOnlyThere() throws {
        let slide = ResonanceSlide(began: 0, seconds: 10, distance: 300)
        let made = try #require(try print(over: CGRect(x: 20, y: 10, width: 600, height: 24), window: CGRect(x: 20, y: 10, width: 200, height: 24), slide: slide) {
            $0.fill(CGRect(x: 20, y: 10, width: 5, height: 5))
        })
        #expect(made.picture.width == 1_800 && made.count == 75)
        let middle = made.uniforms(at: 5, looseness: 1)
        #expect(middle.offset == SIMD2(450, 0) && middle.turn == 900)
    }

    /// The controls step down and come to rest again looking as they did, which is no reason to draw them anew.
    @Test func aPictureCanBeLaidSomewhereElse() throws {
        let button = CGRect(x: 100, y: 200, width: 40, height: 40)
        let made = try #require(try print(over: button, stiff: [button]) { $0.fill(button) })
        let moved = made.moved(byPixels: -6, 333)
        #expect(moved.picture === made.picture && moved.cells === made.cells && moved.count == made.count)
        #expect(moved.corner == SIMD2(98, 311) && moved.middles == [SIMD2(118, 331)])
    }
}

@Suite struct ResonanceFillTests {
    @Test func aPictureFillsTheScreenAroundItsMiddle() {
        let wide = ResonanceScene.fill(2, into: SIMD2(100, 100))
        #expect(wide == SIMD4(0.5, 1, 0.25, 0))
        let tall = ResonanceScene.fill(0.5, into: SIMD2(100, 100))
        #expect(tall == SIMD4(1, 0.5, 0, 0.25))
    }
}

@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil)) struct ResonancePictureTests {
    private func pixel(_ picture: ResonancePicture, _ x: Int, _ y: Int) -> SIMD3<Int> {
        var pixel: [UInt8] = [0, 0, 0, 0]
        picture.texture.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(x, y, 1, 1), mipmapLevel: 0)
        return SIMD3(Int(pixel[2]), Int(pixel[1]), Int(pixel[0]))
    }

    @Test func theColoursOfASongWithoutACoverStandInTheCornersAndRunIntoEachOther() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let picture = try #require(ResonancePicture.colours([SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1), SIMD3(1, 1, 1)], device: device))
        #expect(pixel(picture, 0, 0) == SIMD3(255, 0, 0) && pixel(picture, 63, 0) == SIMD3(0, 255, 0))
        #expect(pixel(picture, 0, 63) == SIMD3(0, 0, 255) && pixel(picture, 63, 63) == SIMD3(255, 255, 255))
        for x in 1..<64 { #expect(abs(pixel(picture, x, 0).x - pixel(picture, x - 1, 0).x) <= 7) }
        #expect(ResonancePicture.colours([], device: device) == nil)
        #expect(ResonancePicture.colours([SIMD3(.nan, 2, -1)], device: device) != nil)
    }
}
