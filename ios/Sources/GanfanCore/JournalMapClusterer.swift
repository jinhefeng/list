import Foundation

public enum JournalMapClusterer {
    private struct Cell: Hashable {
        let x: Int
        let y: Int
    }

    private struct ProjectedRecord {
        let record: JournalMapRecord
        let x: Double
        let y: Double
    }

    private static let maximumLatitude = 85.05112878

    public static func cluster(
        records: [JournalMapRecord],
        viewport: JournalMapViewport,
        cellWidth: Double,
        maximumClusterCount: Int = 60
    ) -> [JournalMapCluster] {
        guard maximumClusterCount > 0,
              viewport.width.isFinite, viewport.width > 0,
              viewport.height.isFinite, viewport.height > 0,
              viewport.centerX.isFinite, viewport.centerY.isFinite else { return [] }

        let initialCellWidth = max(cellWidth.isFinite ? cellWidth : 0, 0.0000001)
        let visible = records.compactMap { record -> ProjectedRecord? in
            guard record.hasValidLocation,
                  let latitude = record.latitude,
                  let longitude = record.longitude else { return nil }
            let x = (longitude + 180) / 360
            let wrappedX = x + (viewport.centerX - x).rounded()
            let y = projectedY(latitude)
            guard abs(wrappedX - viewport.centerX) <= viewport.width / 2 + initialCellWidth,
                  abs(y - viewport.centerY) <= viewport.height / 2 + initialCellWidth else { return nil }
            return ProjectedRecord(record: record, x: wrappedX, y: y)
        }
        guard !visible.isEmpty else { return [] }

        var groupingWidth = initialCellWidth
        var originX = 0.0
        var originY = 0.0
        var buckets: [Cell: [ProjectedRecord]] = [:]
        for _ in 0..<12 {
            originX = floor((viewport.centerX - viewport.width / 2) / groupingWidth) * groupingWidth - groupingWidth / 2
            originY = floor((viewport.centerY - viewport.height / 2) / groupingWidth) * groupingWidth
            buckets.removeAll(keepingCapacity: true)
            for item in visible {
                let cell = Cell(
                    x: Int(floor((item.x - originX) / groupingWidth)),
                    y: Int(floor((item.y - originY) / groupingWidth))
                )
                buckets[cell, default: []].append(item)
            }
            guard buckets.count > maximumClusterCount else { break }
            groupingWidth *= sqrt(Double(buckets.count) / Double(maximumClusterCount)) * 1.05
        }

        return buckets.map { cell, items in
            let sortedItems = items.sorted {
                if $0.record.consumedAt != $1.record.consumedAt {
                    return $0.record.consumedAt > $1.record.consumedAt
                }
                return $0.record.id.uuidString < $1.record.id.uuidString
            }
            let averageX = sortedItems.reduce(0) { $0 + $1.x } / Double(sortedItems.count)
            let averageY = sortedItems.reduce(0) { $0 + $1.y } / Double(sortedItems.count)
            let wrappedX = averageX - floor(averageX)
            let coordinate = CLLocationCoordinate(latitude: latitude(from: averageY), longitude: wrappedX * 360 - 180)
            return JournalMapCluster(
                id: "\(cell.x):\(cell.y)",
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                recordIDs: sortedItems.map(\.record.id),
                representativeRecordID: sortedItems[0].record.id
            )
        }
        .sorted { $0.id < $1.id }
    }

    private static func projectedY(_ latitude: Double) -> Double {
        let clampedLatitude = min(max(latitude, -maximumLatitude), maximumLatitude)
        let radians = clampedLatitude * .pi / 180
        return (1 - log(tan(radians) + 1 / cos(radians)) / .pi) / 2
    }

    private static func latitude(from projectedY: Double) -> Double {
        atan(sinh(.pi * (1 - 2 * projectedY))) * 180 / .pi
    }

    private struct CLLocationCoordinate {
        let latitude: Double
        let longitude: Double
    }
}
