import Foundation
import XCTest
@testable import GanfanCore

final class JournalMapPhotoLayouterTests: XCTestCase {
    func testShowsTheLastUnplacedRecordAsAPhotoWhenItCanUseTheBadgeSlot() {
        let anchors = (1...3).map { index in
            anchor(
                identifier(index),
                location: "point-\(index)",
                x: 145 + Double(index % 5) * 7,
                y: 145 + Double(index / 5) * 7
            )
        }

        let layout = JournalMapPhotoLayouter.layout(
            anchors: anchors,
            in: JournalMapScreenSize(width: 300, height: 300),
            avoiding: [JournalMapScreenRect(x: 0, y: 0, width: 180, height: 300)]
        )

        XCTAssertEqual(layout.photos.count, anchors.count)
        XCTAssertTrue(layout.overflowMarkers.isEmpty)
        XCTAssertTrue(layout.unplacedRecordIDs.isEmpty)
        assertEveryRecordAppearsOnce(anchors.map(\.id), in: layout)
    }

    func testSpreadCandidateSelectorCaps22ThousandRecordsAndPartitionsVisibleRemainder() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let records = (0..<22_000).map { index in
            JournalMapRecord(
                id: identifier(index + 1),
                kind: index.isMultiple(of: 2) ? "meal" : "drink",
                consumedAt: now.addingTimeInterval(-Double(index)),
                latitude: 31.2304 + Double(index % 11) * 0.00001,
                longitude: 121.4737 + Double(index % 17) * 0.00001,
                title: "记录 \(index)",
                placeName: "",
                photo: nil
            )
        }
        let viewport = JournalMapViewport(centerX: 0.8374, centerY: 0.405, width: 0.02, height: 0.02)

        let result = JournalMapSpreadCandidateSelector.select(
            records: records,
            viewport: viewport,
            screenSize: JournalMapScreenSize(width: 390, height: 800),
            maximumCount: 180
        )

        XCTAssertEqual(result.visibleRecords.count, 180)
        XCTAssertEqual(result.visibleRecords.count + result.remainderRecordIDs.count, records.count)
        XCTAssertEqual(Set(result.visibleRecords.map(\.id)).count, result.visibleRecords.count)
        let selectedIDs = Set(result.visibleRecords.map(\.id))
        XCTAssertTrue(result.remainderRecordIDs.allSatisfy { !selectedIDs.contains($0) })
    }

    func testKeepsAnUnobstructedSinglePhotoAtItsRealLocation() throws {
        let recordID = identifier(1)

        let layout = JournalMapPhotoLayouter.layout(
            anchors: [anchor(recordID, location: "one", x: 120, y: 160)],
            in: JournalMapScreenSize(width: 300, height: 400)
        )

        let marker = try XCTUnwrap(layout.photos.first)
        XCTAssertEqual(marker.recordID, recordID)
        XCTAssertEqual(marker.center, marker.anchor)
        XCTAssertTrue(layout.overflowMarkers.isEmpty)
        XCTAssertTrue(layout.unplacedRecordIDs.isEmpty)
    }

    func testReturnsPhotoToItsAnchorWhenAPreviouslyDisplacedPositionIsNoLongerNeeded() throws {
        let recordID = identifier(1)
        let realLocation = JournalMapScreenPoint(x: 150, y: 180)
        let oldDisplacedCenter = JournalMapScreenPoint(x: 150, y: 144)

        let layout = JournalMapPhotoLayouter.layout(
            anchors: [anchor(recordID, location: "one", x: realLocation.x, y: realLocation.y)],
            in: JournalMapScreenSize(width: 360, height: 420),
            preferredPositions: [recordID: oldDisplacedCenter]
        )

        let marker = try XCTUnwrap(layout.photos.first)
        XCTAssertEqual(marker.anchor, realLocation)
        XCTAssertEqual(marker.center, realLocation)
    }

    func testKeepsPreviousOffsetWhileTheRealAnchorIsStillBlocked() throws {
        let firstID = identifier(1)
        let secondID = identifier(2)
        let previousSafePosition = JournalMapScreenPoint(x: 180, y: 100)

        let layout = JournalMapPhotoLayouter.layout(
            anchors: [
                anchor(firstID, location: "first", x: 100, y: 100, priority: 10),
                anchor(secondID, location: "second", x: 130, y: 100)
            ],
            in: JournalMapScreenSize(width: 300, height: 240),
            preferredPositions: [secondID: previousSafePosition]
        )

        let secondMarker = try XCTUnwrap(layout.photos.first { $0.recordID == secondID })
        XCTAssertEqual(secondMarker.center, previousSafePosition)
    }

    func testSpreadsRecordsAtTheSameLocationAndKeepsTheirSharedAnchor() throws {
        let anchors = (1...6).map {
            anchor(identifier($0), location: "same", x: 150, y: 180)
        }

        let layout = JournalMapPhotoLayouter.layout(
            anchors: anchors,
            in: JournalMapScreenSize(width: 360, height: 420)
        )

        XCTAssertEqual(layout.photos.count, anchors.count)
        XCTAssertTrue(layout.overflowMarkers.isEmpty)
        XCTAssertTrue(layout.unplacedRecordIDs.isEmpty)
        XCTAssertTrue(layout.photos.allSatisfy { $0.anchor == JournalMapScreenPoint(x: 150, y: 180) })
        XCTAssertTrue(layout.photos.allSatisfy { $0.center != $0.anchor })
        assertNoOverlappingPhotos(layout.photos, minimumSpacing: 44)
    }

    func testAvoidsReservedControlsAndKeepsPhotoTouchTargetsOnScreen() {
        let anchors = (1...5).map {
            anchor(identifier($0), location: "shared", x: 150, y: 150)
        }
        let control = JournalMapScreenRect(x: 105, y: 105, width: 90, height: 90)

        let layout = JournalMapPhotoLayouter.layout(
            anchors: anchors,
            in: JournalMapScreenSize(width: 300, height: 300),
            avoiding: [control]
        )

        for marker in layout.photos {
            XCTAssertGreaterThanOrEqual(marker.center.x, 22)
            XCTAssertLessThanOrEqual(marker.center.x, 278)
            XCTAssertGreaterThanOrEqual(marker.center.y, 22)
            XCTAssertLessThanOrEqual(marker.center.y, 278)
            XCTAssertFalse(control.insetBy(dx: -22, dy: -22).contains(marker.center))
        }
        assertNoOverlappingPhotos(layout.photos, minimumSpacing: 44)
        assertEveryRecordAppearsOnce(anchors.map(\.id), in: layout)
    }

    func testPreservesPreviouslyValidPositionsAcrossAStableCameraLayout() throws {
        let anchors = [
            anchor(identifier(1), location: "same", x: 150, y: 180),
            anchor(identifier(2), location: "same", x: 150, y: 180),
            anchor(identifier(3), location: "nearby", x: 200, y: 180)
        ]
        let size = JournalMapScreenSize(width: 360, height: 420)
        let first = JournalMapPhotoLayouter.layout(anchors: anchors, in: size)
        let preferred = Dictionary(uniqueKeysWithValues: first.photos.map { ($0.recordID, $0.center) })

        let second = JournalMapPhotoLayouter.layout(
            anchors: anchors,
            in: size,
            preferredPositions: preferred
        )

        XCTAssertEqual(
            Dictionary(uniqueKeysWithValues: second.photos.map { ($0.recordID, $0.center) }),
            preferred
        )
    }

    func testPartitionsCrowdedRecordsBetweenPhotosLocalOverflowAndRemainder() {
        let anchors = (1...24).map {
            anchor(identifier($0), location: "crowded", x: 160, y: 140)
        }

        let control = JournalMapScreenRect(x: 0, y: 0, width: 120, height: 230)
        let layout = JournalMapPhotoLayouter.layout(
            anchors: anchors,
            in: JournalMapScreenSize(width: 250, height: 230),
            avoiding: [control]
        )

        XCTAssertTrue(!layout.overflowMarkers.isEmpty || !layout.unplacedRecordIDs.isEmpty)
        XCTAssertTrue(layout.overflowMarkers.allSatisfy { $0.recordIDs.count >= 2 })
        for marker in layout.overflowMarkers {
            XCTAssertGreaterThanOrEqual(marker.center.x, 22)
            XCTAssertLessThanOrEqual(marker.center.x, 228)
            XCTAssertGreaterThanOrEqual(marker.center.y, 22)
            XCTAssertLessThanOrEqual(marker.center.y, 208)
            XCTAssertFalse(control.insetBy(dx: -22, dy: -22).contains(marker.center))
            for photo in layout.photos {
                XCTAssertGreaterThanOrEqual(
                    hypot(marker.center.x - photo.center.x, marker.center.y - photo.center.y),
                    44
                )
            }
        }
        for firstIndex in layout.overflowMarkers.indices {
            for secondIndex in layout.overflowMarkers.indices where secondIndex > firstIndex {
                let first = layout.overflowMarkers[firstIndex].center
                let second = layout.overflowMarkers[secondIndex].center
                XCTAssertGreaterThanOrEqual(hypot(first.x - second.x, first.y - second.y), 44)
            }
        }
        assertEveryRecordAppearsOnce(anchors.map(\.id), in: layout)
    }

    func testLayoutsTheMaximumScreenCandidateCountWithoutDroppingRecords() {
        let anchors = (1...180).map {
            anchor(identifier($0), location: "hotspot", x: 190, y: 320)
        }

        let layout = JournalMapPhotoLayouter.layout(
            anchors: anchors,
            in: JournalMapScreenSize(width: 390, height: 844),
            avoiding: [
                JournalMapScreenRect(x: 0, y: 0, width: 210, height: 56),
                JournalMapScreenRect(x: 328, y: 0, width: 62, height: 56),
                JournalMapScreenRect(x: 328, y: 782, width: 50, height: 50),
                JournalMapScreenRect(x: 0, y: 786, width: 164, height: 58)
            ]
        )

        XCTAssertGreaterThan(layout.photos.count, 20)
        XCTAssertTrue(!layout.overflowMarkers.isEmpty || !layout.unplacedRecordIDs.isEmpty)
        XCTAssertTrue(layout.overflowMarkers.allSatisfy { $0.recordIDs.count >= 2 })
        assertNoOverlappingPhotos(layout.photos, minimumSpacing: 44)
        assertEveryRecordAppearsOnce(anchors.map(\.id), in: layout)
    }

    private func anchor(
        _ id: UUID,
        location: String,
        x: Double,
        y: Double,
        priority: Int = 0
    ) -> JournalMapPhotoAnchor {
        JournalMapPhotoAnchor(
            id: id,
            locationKey: location,
            point: JournalMapScreenPoint(x: x, y: y),
            priority: priority
        )
    }

    private func identifier(_ value: Int) -> UUID {
        let normalized = ((value - 1) % 999_999_999_999) + 1
        return UUID(uuidString: String(format: "81000000-0000-0000-0000-%012d", normalized))!
    }

    private func assertNoOverlappingPhotos(
        _ photos: [JournalMapPhotoPosition],
        minimumSpacing: Double,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for firstIndex in photos.indices {
            for secondIndex in photos.indices where secondIndex > firstIndex {
                let first = photos[firstIndex].center
                let second = photos[secondIndex].center
                XCTAssertGreaterThanOrEqual(
                    hypot(first.x - second.x, first.y - second.y),
                    minimumSpacing,
                    file: file,
                    line: line
                )
            }
        }
    }

    private func assertEveryRecordAppearsOnce(
        _ expectedIDs: [UUID],
        in layout: JournalMapPhotoLayout,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let shownIDs = layout.photos.map(\.recordID)
        let localOverflowIDs = layout.overflowMarkers.flatMap(\.recordIDs)
        let allIDs = shownIDs + localOverflowIDs + layout.unplacedRecordIDs
        XCTAssertEqual(Set(allIDs), Set(expectedIDs), file: file, line: line)
        XCTAssertEqual(allIDs.count, expectedIDs.count, file: file, line: line)
    }
}
