import CoreGraphics
import Foundation
import Testing
@testable import FitMe

/// Picking the piece among the things lifted from a photo, and how far it leans.
struct SubjectInstancesTests {
    private static let side = 100

    /// A mask set inside `rect`.
    private func mask(_ rect: CGRect) -> [UInt8] {
        (0 ..< Self.side * Self.side).map { index in
            rect.contains(CGPoint(x: Double(index % Self.side) + 0.5, y: Double(index / Self.side) + 0.5)) ? 255 : 0
        }
    }

    private func instances(_ rects: [CGRect]) -> SubjectInstances {
        SubjectInstances(width: Self.side, height: Self.side, masks: rects.map(mask))
    }

    /// The jacket on the bed, the feet of whoever took the photo at the top, a bra in a corner.
    private let scene = [
        CGRect(x: 0, y: 0, width: 40, height: 18), // feet, at the edge
        CGRect(x: 25, y: 25, width: 50, height: 55), // the jacket, in the middle
        CGRect(x: 80, y: 80, width: 20, height: 20), // the bra
    ]

    @Test func beforeTaggingTheLargestThingNearTheMiddleIsThePiece() {
        #expect(instances(scene).mostLikelyItem == 1)
    }

    @Test func aBigThingAtTheEdgeLosesToASlightlySmallerOneInTheMiddle() {
        let edge = CGRect(x: 0, y: 0, width: 45, height: 45)
        let middle = CGRect(x: 30, y: 30, width: 40, height: 40)
        #expect(instances([edge, middle]).mostLikelyItem == 1)
    }

    @Test func theTaggersBoxPicksThePiece() {
        let found = instances(scene)
        #expect(found.best(for: CGRect(x: 78, y: 78, width: 22, height: 22)) == 2)
        #expect(found.best(for: CGRect(x: 22, y: 22, width: 56, height: 60)) == 1)
        #expect(found.best(for: CGRect(x: 90, y: 0, width: 10, height: 10)) == nil, "a box over nothing")
    }

    /// Both shoes of a pair are in the box; a person wearing a top reaches far beyond its box, and is still the piece;
    /// the bra in the corner, mostly outside the jacket's box, is left out.
    @Test func everythingMostlyInsideTheBoxIsThePiece() {
        let shoes = instances([
            CGRect(x: 10, y: 40, width: 35, height: 20),
            CGRect(x: 55, y: 40, width: 35, height: 20),
        ])
        #expect(shoes.pieces(in: CGRect(x: 5, y: 35, width: 90, height: 30)) == [0, 1])

        let person = instances([CGRect(x: 35, y: 0, width: 30, height: 100)])
        #expect(person.pieces(in: CGRect(x: 30, y: 20, width: 40, height: 30)) == [0])

        let jacketAndBra = instances([
            CGRect(x: 25, y: 25, width: 50, height: 50),
            CGRect(x: 70, y: 70, width: 30, height: 30),
        ])
        #expect(jacketAndBra.pieces(in: CGRect(x: 22, y: 22, width: 56, height: 56)) == [0])
        #expect(jacketAndBra.pieces(in: CGRect(x: 0, y: 0, width: 10, height: 10)).isEmpty)
    }

    /// Without the tagger's box (Claude off), a pair of shoes is two things alike in size and side by side: both are
    /// the piece. The feet at the edge and the bra in the corner are smaller or far, and are left out.
    @Test func withoutABoxThingsLikeTheLikeliestOneAreKeptWithIt() {
        let pair = instances([CGRect(x: 10, y: 40, width: 35, height: 20), CGRect(x: 55, y: 40, width: 35, height: 20)])
        #expect(pair.likelyPiece == [0, 1] || pair.likelyPiece == [1, 0])
        #expect(instances(scene).likelyPiece == [1])
        let far = instances([CGRect(x: 30, y: 30, width: 30, height: 30), CGRect(x: 0, y: 95, width: 30, height: 5)])
        #expect(far.likelyPiece == [0])
    }

    @Test func theUnionHoldsEverything() {
        let union = instances(scene).union
        #expect(union[5 * Self.side + 5] == 1)
        #expect(union[50 * Self.side + 50] == 1)
        #expect(union[90 * Self.side + 90] == 1)
        #expect(union[50 * Self.side + 90] == 0)
    }

    @Test func coverageSaysHowMuchOfTheBoxTheCutoutFound() {
        let jacket = instances(scene).mask(1)
        let box = CGRect(x: 25, y: 25, width: 50, height: 55)
        #expect(SubjectInstances.coverage(of: jacket, in: box, width: Self.side, height: Self.side) == 1)
        let wider = CGRect(x: 0, y: 25, width: 100, height: 55)
        #expect(SubjectInstances.coverage(of: jacket, in: wider, width: Self.side, height: Self.side) == 0.5)
    }

    // MARK: Tilt

    /// A 60 by 20 bar turned `degrees` clockwise on screen around the middle.
    private func bar(turnedBy degrees: Double, width: Double = 60, height: Double = 20) -> [Float] {
        let radians = degrees * .pi / 180
        return (0 ..< Self.side * Self.side).map { index in
            let x = Double(index % Self.side) - 50, y = Double(index / Self.side) - 50
            // Turn the point back to see whether it falls in the upright bar.
            let u = x * cos(radians) + y * sin(radians), v = -x * sin(radians) + y * cos(radians)
            return abs(u) <= width / 2 && abs(v) <= height / 2 ? 1 : 0
        }
    }

    @Test(arguments: [8.0, -12.0])
    func aCrookedPieceLeansByItsAngle(degrees: Double) throws {
        let lean = try #require(SubjectTilt.degrees(of: bar(turnedBy: degrees), width: Self.side))
        #expect(abs(lean - degrees) < 1)
    }

    @Test func anUprightPieceLeansByAnAngleFromTheVertical() throws {
        let lean = try #require(SubjectTilt.degrees(of: bar(turnedBy: 96), width: Self.side))
        #expect(abs(lean - 6) < 1)
    }

    @Test func straightRoundOrDiagonalPiecesAreLeftAlone() {
        #expect(SubjectTilt.degrees(of: bar(turnedBy: 0), width: Self.side) == nil)
        #expect(SubjectTilt.degrees(of: bar(turnedBy: 30), width: Self.side) == nil, "laid out that way")
        #expect(SubjectTilt.degrees(of: bar(turnedBy: 10, width: 40, height: 38), width: Self.side) == nil, "no axis")
    }
}
