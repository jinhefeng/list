import Foundation

public struct JournalMapSpreadCandidateSelection: Sendable {
    public let visibleRecords: [JournalMapRecord]
    public let remainderRecordIDs: [UUID]

    public init(visibleRecords: [JournalMapRecord], remainderRecordIDs: [UUID]) {
        self.visibleRecords = visibleRecords
        self.remainderRecordIDs = remainderRecordIDs
    }
}

public enum JournalMapSpreadCandidateSelector {
    private struct Cell: Hashable, Comparable {
        let x: Int
        let y: Int

        static func < (lhs: Cell, rhs: Cell) -> Bool {
            lhs.y == rhs.y ? lhs.x < rhs.x : lhs.y < rhs.y
        }
    }

    public static func select(
        records: [JournalMapRecord],
        viewport: JournalMapViewport,
        screenSize: JournalMapScreenSize,
        markerSpacing: Double = 48,
        maximumCount: Int = 180,
        maximumPerCell: Int = 180
    ) -> JournalMapSpreadCandidateSelection {
        guard maximumCount > 0, maximumPerCell > 0,
              viewport.width.isFinite, viewport.width > 0,
              viewport.height.isFinite, viewport.height > 0,
              viewport.centerX.isFinite, viewport.centerY.isFinite,
              screenSize.width.isFinite, screenSize.width > 0,
              screenSize.height.isFinite, screenSize.height > 0 else {
            return JournalMapSpreadCandidateSelection(visibleRecords: [], remainderRecordIDs: [])
        }

        let columns = max(1, Int(screenSize.width / max(markerSpacing, 1)))
        let rows = max(1, Int(screenSize.height / max(markerSpacing, 1)))
        let halfWidth = viewport.width / 2
        let halfHeight = viewport.height / 2
        var recordsByCell: [Cell: [JournalMapRecord]] = [:]
        var visibleIDs: [UUID] = []
        var seenIDs: Set<UUID> = []

        for record in records where seenIDs.insert(record.id).inserted {
            guard record.hasValidLocation,
                  let latitude = record.latitude,
                  let longitude = record.longitude else { continue }
            let rawX = (longitude + 180) / 360
            let x = rawX + (viewport.centerX - rawX).rounded()
            let y = projectedY(latitude)
            guard abs(x - viewport.centerX) <= halfWidth * 1.1,
                  abs(y - viewport.centerY) <= halfHeight * 1.1 else { continue }
            let normalizedX = (x - (viewport.centerX - halfWidth)) / viewport.width
            let normalizedY = (y - (viewport.centerY - halfHeight)) / viewport.height
            let cell = Cell(
                x: min(max(Int(floor(normalizedX * Double(columns))), 0), columns - 1),
                y: min(max(Int(floor(normalizedY * Double(rows))), 0), rows - 1)
            )
            if recordsByCell[cell, default: []].count < min(maximumPerCell, maximumCount) {
                recordsByCell[cell, default: []].append(record)
            }
            visibleIDs.append(record.id)
        }

        let orderedCells = recordsByCell.keys.sorted()
        var selected: [JournalMapRecord] = []
        var selectedIDs: Set<UUID> = []
        for depth in 0..<maximumPerCell where selected.count < maximumCount {
            for cell in orderedCells where selected.count < maximumCount {
                guard let cellRecords = recordsByCell[cell], depth < cellRecords.count else { continue }
                let record = cellRecords[depth]
                selected.append(record)
                selectedIDs.insert(record.id)
            }
        }

        return JournalMapSpreadCandidateSelection(
            visibleRecords: selected,
            remainderRecordIDs: visibleIDs.filter { !selectedIDs.contains($0) }
        )
    }

    private static func projectedY(_ latitude: Double) -> Double {
        let clampedLatitude = min(max(latitude, -85.05112878), 85.05112878)
        let radians = clampedLatitude * .pi / 180
        return (1 - log(tan(radians) + 1 / cos(radians)) / .pi) / 2
    }
}

public struct JournalMapScreenPoint: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct JournalMapScreenSize: Equatable, Sendable {
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

public struct JournalMapScreenRect: Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    func contains(_ point: JournalMapScreenPoint) -> Bool {
        point.x >= x && point.x <= x + width
            && point.y >= y && point.y <= y + height
    }

    func intersects(_ other: JournalMapScreenRect) -> Bool {
        x < other.x + other.width && x + width > other.x
            && y < other.y + other.height && y + height > other.y
    }

    func expanded(by amount: Double) -> JournalMapScreenRect {
        JournalMapScreenRect(
            x: x - amount,
            y: y - amount,
            width: width + amount * 2,
            height: height + amount * 2
        )
    }

    func insetBy(dx: Double, dy: Double) -> JournalMapScreenRect {
        JournalMapScreenRect(
            x: x + dx,
            y: y + dy,
            width: width - dx * 2,
            height: height - dy * 2
        )
    }
}

public struct JournalMapPhotoAnchor: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let locationKey: String
    public let point: JournalMapScreenPoint
    public let priority: Int

    public init(id: UUID, locationKey: String, point: JournalMapScreenPoint, priority: Int = 0) {
        self.id = id
        self.locationKey = locationKey
        self.point = point
        self.priority = priority
    }
}

public struct JournalMapPhotoPosition: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let anchor: JournalMapScreenPoint
    public let center: JournalMapScreenPoint

    public var recordID: UUID { id }

    public init(id: UUID, anchor: JournalMapScreenPoint, center: JournalMapScreenPoint) {
        self.id = id
        self.anchor = anchor
        self.center = center
    }
}

public struct JournalMapPhotoOverflowMarker: Equatable, Sendable, Identifiable {
    public let id: String
    public let anchor: JournalMapScreenPoint
    public let center: JournalMapScreenPoint
    public let recordIDs: [UUID]

    public init(id: String, anchor: JournalMapScreenPoint, center: JournalMapScreenPoint, recordIDs: [UUID]) {
        self.id = id
        self.anchor = anchor
        self.center = center
        self.recordIDs = recordIDs
    }
}

public struct JournalMapPhotoLayout: Equatable, Sendable {
    public let photos: [JournalMapPhotoPosition]
    public let overflowMarkers: [JournalMapPhotoOverflowMarker]
    public let unplacedRecordIDs: [UUID]

    public init(
        photos: [JournalMapPhotoPosition],
        overflowMarkers: [JournalMapPhotoOverflowMarker],
        unplacedRecordIDs: [UUID]
    ) {
        self.photos = photos
        self.overflowMarkers = overflowMarkers
        self.unplacedRecordIDs = unplacedRecordIDs
    }
}

public enum JournalMapPhotoLayouter {
    private struct Leader {
        let start: JournalMapScreenPoint
        let end: JournalMapScreenPoint
        let locationKey: String
    }

    public static func layout(
        anchors: [JournalMapPhotoAnchor],
        in size: JournalMapScreenSize,
        avoiding reservedRects: [JournalMapScreenRect] = [],
        markerDiameter: Double = 44,
        minimumSpacing: Double = 44,
        preferredPositions: [UUID: JournalMapScreenPoint] = [:]
    ) -> JournalMapPhotoLayout {
        guard size.width.isFinite, size.height.isFinite,
              size.width >= markerDiameter, size.height >= markerDiameter,
              markerDiameter.isFinite, markerDiameter > 0,
              minimumSpacing.isFinite, minimumSpacing >= markerDiameter else {
            return JournalMapPhotoLayout(
                photos: [],
                overflowMarkers: [],
                unplacedRecordIDs: stableUniqueIDs(anchors.map(\.id))
            )
        }

        var seenIDs: Set<UUID> = []
        let uniqueAnchors = anchors.filter { seenIDs.insert($0.id).inserted }
        let validAnchors = uniqueAnchors.filter { isUsable($0.point) }
        var remaining = uniqueAnchors.filter { !isUsable($0.point) }.map(\.id)
        let locationCounts = Dictionary(grouping: validAnchors, by: \.locationKey).mapValues(\.count)
        let radius = markerDiameter / 2
        let safeRects = reservedRects.map { $0.expanded(by: radius) }
        let maximumRadius = min(max(size.width, size.height) * 0.35, 220)
        let locationKeyByID = Dictionary(uniqueKeysWithValues: validAnchors.map { ($0.id, $0.locationKey) })

        let orderedAnchors = validAnchors.sorted {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            return $0.id.uuidString < $1.id.uuidString
        }
        var photos: [JournalMapPhotoPosition] = []
        var overflowByLocation: [String: [JournalMapPhotoAnchor]] = [:]
        var leaders: [Leader] = []

        for anchor in orderedAnchors {
            let sharesLocation = (locationCounts[anchor.locationKey] ?? 0) > 1
            let candidates = candidatePoints(
                around: anchor.point,
                sharesLocation: sharesLocation,
                maximumRadius: maximumRadius,
                preferred: preferredPositions[anchor.id]
            )
            guard let center = candidates.first(where: { candidate in
                isPhotoPositionSafe(
                    candidate,
                    for: anchor,
                    size: size,
                    radius: radius,
                    minimumSpacing: minimumSpacing,
                    reservedRects: safeRects,
                    anchors: validAnchors,
                    locationKeyByID: locationKeyByID,
                    photos: photos,
                    leaders: leaders
                )
            }) else {
                overflowByLocation[anchor.locationKey, default: []].append(anchor)
                continue
            }

            photos.append(JournalMapPhotoPosition(id: anchor.id, anchor: anchor.point, center: center))
            if distance(anchor.point, center) > radius {
                leaders.append(Leader(start: anchor.point, end: center, locationKey: anchor.locationKey))
            }
        }

        var overflowMarkers: [JournalMapPhotoOverflowMarker] = []
        let overflowRadius = markerDiameter / 2
        let overflowSpacing = max(markerDiameter, minimumSpacing)
        for locationKey in overflowByLocation.keys.sorted() {
            guard let members = overflowByLocation[locationKey], let first = members.first else { continue }
            let anchorPoint = averagePoint(members.map(\.point))
            let candidates = candidatePoints(
                around: anchorPoint,
                sharesLocation: true,
                maximumRadius: maximumRadius,
                preferred: nil
            )
            guard let center = candidates.first(where: { candidate in
                isOverflowPositionSafe(
                    candidate,
                    anchor: anchorPoint,
                    locationKey: locationKey,
                    size: size,
                    radius: overflowRadius,
                    minimumSpacing: overflowSpacing,
                    reservedRects: safeRects,
                    anchors: validAnchors,
                    photos: photos,
                    overflowMarkers: overflowMarkers
                )
            }) else {
                remaining.append(contentsOf: members.map(\.id))
                continue
            }

            if members.count == 1 {
                // A lone record has more value as its own photo than as a “+1” counter.
                photos.append(JournalMapPhotoPosition(id: first.id, anchor: first.point, center: center))
                if distance(first.point, center) > overflowRadius {
                    leaders.append(Leader(start: first.point, end: center, locationKey: first.locationKey))
                }
                continue
            }

            let ids = members.map(\.id).sorted { $0.uuidString < $1.uuidString }
            overflowMarkers.append(JournalMapPhotoOverflowMarker(
                id: locationKey,
                anchor: anchorPoint,
                center: center,
                recordIDs: ids
            ))
            if distance(anchorPoint, center) > overflowRadius {
                leaders.append(Leader(start: anchorPoint, end: center, locationKey: first.locationKey))
            }
        }

        return JournalMapPhotoLayout(
            photos: photos,
            overflowMarkers: overflowMarkers,
            unplacedRecordIDs: stableUniqueIDs(remaining)
        )
    }

    private static func candidatePoints(
        around anchor: JournalMapScreenPoint,
        sharesLocation: Bool,
        maximumRadius: Double,
        preferred: JournalMapScreenPoint?
    ) -> [JournalMapScreenPoint] {
        var candidates: [JournalMapScreenPoint] = []
        // If the real location can hold a unique marker again, return it there
        // before considering a stale offset retained from an earlier crowded layout.
        if !sharesLocation {
            candidates.append(anchor)
        }
        if let preferred, isUsable(preferred) {
            candidates.append(preferred)
        }

        let minimumRadius = sharesLocation ? 36.0 : 34.0
        guard minimumRadius <= maximumRadius else { return candidates }
        var radius = minimumRadius
        while radius <= maximumRadius {
            for angleIndex in 0..<24 {
                let angle = -Double.pi / 2 + Double(angleIndex) * Double.pi / 12
                candidates.append(JournalMapScreenPoint(
                    x: anchor.x + cos(angle) * radius,
                    y: anchor.y + sin(angle) * radius
                ))
            }
            radius += 24
        }
        return candidates
    }

    private static func isPhotoPositionSafe(
        _ point: JournalMapScreenPoint,
        for anchor: JournalMapPhotoAnchor,
        size: JournalMapScreenSize,
        radius: Double,
        minimumSpacing: Double,
        reservedRects: [JournalMapScreenRect],
        anchors: [JournalMapPhotoAnchor],
        locationKeyByID: [UUID: String],
        photos: [JournalMapPhotoPosition],
        leaders: [Leader]
    ) -> Bool {
        guard point.x >= radius, point.x <= size.width - radius,
              point.y >= radius, point.y <= size.height - radius,
              !reservedRects.contains(where: { $0.contains(point) }),
              !photos.contains(where: { distance(point, $0.center) < minimumSpacing }) else { return false }

        for other in anchors where other.locationKey != anchor.locationKey {
            guard distance(point, other.point) >= radius + 4 else { return false }
        }

        guard distance(anchor.point, point) > radius else { return true }
        for photo in photos where photo.id != anchor.id && locationKeyByID[photo.id] != anchor.locationKey {
            if segmentDistance(anchor.point, point, photo.center) < radius + 2 { return false }
        }
        let candidateLeader = Leader(start: anchor.point, end: point, locationKey: anchor.locationKey)
        return !leaders.contains(where: { existing in
            existing.locationKey != anchor.locationKey
                && segmentsIntersect(candidateLeader.start, candidateLeader.end, existing.start, existing.end)
        })
    }

    private static func isOverflowPositionSafe(
        _ point: JournalMapScreenPoint,
        anchor: JournalMapScreenPoint,
        locationKey: String,
        size: JournalMapScreenSize,
        radius: Double,
        minimumSpacing: Double,
        reservedRects: [JournalMapScreenRect],
        anchors: [JournalMapPhotoAnchor],
        photos: [JournalMapPhotoPosition],
        overflowMarkers: [JournalMapPhotoOverflowMarker]
    ) -> Bool {
        guard point.x >= radius, point.x <= size.width - radius,
              point.y >= radius, point.y <= size.height - radius,
              !reservedRects.contains(where: { $0.contains(point) }),
              !photos.contains(where: { distance(point, $0.center) < minimumSpacing }),
              !overflowMarkers.contains(where: { distance(point, $0.center) < minimumSpacing }) else { return false }
        for other in anchors where other.locationKey != locationKey {
            guard distance(point, other.point) >= radius + 4 else { return false }
        }
        return true
    }

    private static func averagePoint(_ points: [JournalMapScreenPoint]) -> JournalMapScreenPoint {
        guard !points.isEmpty else { return JournalMapScreenPoint(x: 0, y: 0) }
        return JournalMapScreenPoint(
            x: points.reduce(0) { $0 + $1.x } / Double(points.count),
            y: points.reduce(0) { $0 + $1.y } / Double(points.count)
        )
    }

    private static func distance(_ lhs: JournalMapScreenPoint, _ rhs: JournalMapScreenPoint) -> Double {
        hypot(lhs.x - rhs.x, lhs.y - rhs.y)
    }

    private static func segmentDistance(
        _ start: JournalMapScreenPoint,
        _ end: JournalMapScreenPoint,
        _ point: JournalMapScreenPoint
    ) -> Double {
        let dx = end.x - start.x
        let dy = end.y - start.y
        guard dx != 0 || dy != 0 else { return distance(start, point) }
        let projection = min(max(((point.x - start.x) * dx + (point.y - start.y) * dy) / (dx * dx + dy * dy), 0), 1)
        return distance(point, JournalMapScreenPoint(x: start.x + projection * dx, y: start.y + projection * dy))
    }

    private static func segmentsIntersect(
        _ firstStart: JournalMapScreenPoint,
        _ firstEnd: JournalMapScreenPoint,
        _ secondStart: JournalMapScreenPoint,
        _ secondEnd: JournalMapScreenPoint
    ) -> Bool {
        func cross(_ first: JournalMapScreenPoint, _ second: JournalMapScreenPoint, _ third: JournalMapScreenPoint) -> Double {
            (second.x - first.x) * (third.y - first.y) - (second.y - first.y) * (third.x - first.x)
        }
        return cross(firstStart, firstEnd, secondStart) * cross(firstStart, firstEnd, secondEnd) < 0
            && cross(secondStart, secondEnd, firstStart) * cross(secondStart, secondEnd, firstEnd) < 0
    }

    private static func isUsable(_ point: JournalMapScreenPoint) -> Bool {
        point.x.isFinite && point.y.isFinite
    }

    private static func stableUniqueIDs(_ ids: [UUID]) -> [UUID] {
        var seen: Set<UUID> = []
        return ids.filter { seen.insert($0).inserted }
    }
}
