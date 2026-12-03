import Foundation
import XCTest
@testable import GanfanCore

final class JournalMapClustererTests: XCTestCase {
    func testClustersNearbyRecordsCountsMembersAndKeepsNewestAsRepresentative() throws {
        let newest = mapRecord(
            id: "31000000-0000-0000-0000-000000000001",
            consumedAt: 20,
            latitude: 30.25,
            longitude: 120.17
        )
        let older = mapRecord(
            id: "31000000-0000-0000-0000-000000000002",
            consumedAt: 10,
            latitude: 30.25001,
            longitude: 120.17001
        )
        let distant = mapRecord(
            id: "31000000-0000-0000-0000-000000000003",
            consumedAt: 5,
            latitude: 30.35,
            longitude: 120.3
        )
        let missing = mapRecord(
            id: "31000000-0000-0000-0000-000000000004",
            consumedAt: 1,
            latitude: nil,
            longitude: nil
        )

        let clusters = JournalMapClusterer.cluster(
            records: [newest, older, distant, missing],
            viewport: JournalMapViewport(centerX: 0.834, centerY: 0.412, width: 0.08, height: 0.08),
            cellWidth: 0.0001,
            maximumClusterCount: 60
        )

        XCTAssertEqual(clusters.count, 2)
        let nearby = try XCTUnwrap(clusters.first(where: { $0.recordCount == 2 }))
        XCTAssertEqual(nearby.recordIDs, [newest.id, older.id])
        XCTAssertEqual(nearby.representativeRecordID, newest.id)
        XCTAssertEqual(Set(clusters.flatMap(\.recordIDs)), [newest.id, older.id, distant.id])
    }

    func testTreatsCoordinatesAcrossTheAntimeridianAsNeighbors() {
        let east = mapRecord(
            id: "32000000-0000-0000-0000-000000000001",
            consumedAt: 2,
            latitude: 10,
            longitude: 179.999
        )
        let west = mapRecord(
            id: "32000000-0000-0000-0000-000000000002",
            consumedAt: 1,
            latitude: 10,
            longitude: -179.999
        )

        let clusters = JournalMapClusterer.cluster(
            records: [east, west],
            viewport: JournalMapViewport(centerX: 1, centerY: 0.472, width: 0.02, height: 0.02),
            cellWidth: 0.004,
            maximumClusterCount: 60
        )

        XCTAssertEqual(clusters.count, 1)
        XCTAssertEqual(clusters[0].recordIDs, [east.id, west.id])
    }

    func testReducesDenseViewsToTheConfiguredClusterCountWithoutLosingRecords() {
        let records = (0..<100).map { index in
            JournalMapRecord(
                id: UUID(uuidString: String(format: "33000000-0000-0000-0000-%012d", index))!,
                kind: index.isMultiple(of: 2) ? "drink" : "meal",
                consumedAt: Date(timeIntervalSince1970: TimeInterval(index)),
                latitude: 30,
                longitude: 120 + Double(index) / 100,
                title: "样本 \(index)",
                placeName: "杭州",
                photo: nil
            )
        }

        let clusters = JournalMapClusterer.cluster(
            records: records,
            viewport: JournalMapViewport(centerX: 0.834, centerY: 0.413, width: 0.08, height: 0.08),
            cellWidth: 0.00001,
            maximumClusterCount: 8
        )

        XCTAssertLessThanOrEqual(clusters.count, 8)
        XCTAssertEqual(clusters.reduce(0) { $0 + $1.recordCount }, 100)
        XCTAssertEqual(Set(clusters.flatMap(\.recordIDs)).count, 100)
    }

    private func mapRecord(
        id: String,
        consumedAt: TimeInterval,
        latitude: Double?,
        longitude: Double?
    ) -> JournalMapRecord {
        JournalMapRecord(
            id: UUID(uuidString: id)!,
            kind: "drink",
            consumedAt: Date(timeIntervalSince1970: consumedAt),
            latitude: latitude,
            longitude: longitude,
            title: "咖啡",
            placeName: "杭州",
            photo: nil
        )
    }
}
