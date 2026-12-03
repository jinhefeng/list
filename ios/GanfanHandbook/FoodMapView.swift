import MapKit
import SwiftUI

private struct FoodMapQueryRequest: Equatable {
    let startDate: Date?
    let endDate: Date?
    let recordTypes: [String]
    let searchText: String
    let databaseGeneration: Int
    let restorationGeneration: Int
    let timeZoneIdentifier: String

    var query: JournalHistoryQuery {
        JournalHistoryQuery(
            startDate: startDate,
            endDate: endDate,
            recordTypes: Set(recordTypes),
            searchText: searchText
        )
    }

    init(query: JournalHistoryQuery, revision: JournalRecordsRevision, timeZone: TimeZone) {
        startDate = query.startDate
        endDate = query.endDate
        recordTypes = query.recordTypes.sorted()
        searchText = query.searchText
        databaseGeneration = revision.databaseGeneration
        restorationGeneration = revision.restorationGeneration
        timeZoneIdentifier = timeZone.identifier
    }
}

private struct FoodMapData: Sendable {
    let locatedRecords: [JournalMapRecord]
    let recordsWithoutLocation: [JournalMapRecord]
    let recordsByID: [UUID: JournalMapRecord]

    init(records: [JournalMapRecord]) {
        locatedRecords = records.filter(\.hasValidLocation)
        recordsWithoutLocation = records.filter { !$0.hasValidLocation }
        recordsByID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
    }
}

private struct FoodMapCamera: Equatable {
    let viewport: JournalMapViewport
    let cellWidth: Double
}

private struct FoodMapClusteringRequest: Equatable {
    let camera: FoodMapCamera
    let request: FoodMapQueryRequest
    let hasLoadedData: Bool
}

private struct FoodMapSpreadSelectionRequest: Equatable {
    let camera: FoodMapCamera
    let request: FoodMapQueryRequest
    let width: Double
    let height: Double
}

private struct FoodMapSpreadLayoutKey: Equatable {
    let isEnabled: Bool
    let camera: FoodMapCamera?
    let width: Double
    let height: Double
    let candidateGeneration: Int
}

private struct FoodMapThumbnail {
    let sha256: String
    let image: UIImage
}

private struct FoodMapRenderedSpreadPhoto: Identifiable {
    let position: JournalMapPhotoPosition
    let record: JournalMapRecord
    let anchor: CGPoint
    let center: CGPoint

    var id: UUID { position.recordID }
}

private struct FoodMapRenderedOverflow: Identifiable {
    let marker: JournalMapPhotoOverflowMarker
    let anchor: CGPoint
    let center: CGPoint

    var id: String { marker.id }
}

private enum FoodMapSheetMode {
    case cluster(JournalMapCluster)
    case missingLocations
    case photoOverflow([UUID])
    case screenRemainder([UUID])
}

private struct FoodMapSheetSelection: Identifiable {
    let id = UUID()
    let mode: FoodMapSheetMode
}

struct FoodMapView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let isActive: Bool
    let library: JournalSQLiteStore?
    let query: JournalHistoryQuery?
    let revision: JournalRecordsRevision?
    let timeZone: TimeZone
    let onOpenRecord: (UUID) -> Void

    @State private var mapData: FoodMapData?
    @State private var requestError: String?
    @State private var isLoading = false
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var camera: FoodMapCamera?
    @State private var clusters: [JournalMapCluster] = []
    @State private var spreadCandidates: [JournalMapRecord] = []
    @State private var spreadCandidatesCamera: FoodMapCamera?
    @State private var spreadRemainderRecordIDs: [UUID] = []
    @State private var spreadUnprojectedRecordIDs: [UUID] = []
    @State private var spreadCandidateGeneration = 0
    @State private var spreadLayout = JournalMapPhotoLayout(photos: [], overflowMarkers: [], unplacedRecordIDs: [])
    @State private var cameraMotionRevision = 0
    @State private var lastMapProjectionUpdateAt = Date.distantPast
    @State private var thumbnailImages: [UUID: FoodMapThumbnail] = [:]
    @State private var sheetSelection: FoodMapSheetSelection?
    @State private var didSetInitialRegion = false
    @State private var currentMapSize: CGSize = .zero

    @AppStorage("foodMap.photoSpreadEnabled") private var isPhotoSpreadEnabled = false

    private var request: FoodMapQueryRequest? {
        guard let query, let revision else { return nil }
        return FoodMapQueryRequest(query: query, revision: revision, timeZone: timeZone)
    }

    private var clusteringRequest: FoodMapClusteringRequest? {
        guard isActive, !isPhotoSpreadEnabled, let camera, let request else { return nil }
        return FoodMapClusteringRequest(camera: camera, request: request, hasLoadedData: mapData != nil)
    }

    private var spreadSelectionRequest: FoodMapSpreadSelectionRequest? {
        guard isActive, isPhotoSpreadEnabled, mapData != nil, let camera, let request,
              currentMapSize.width > 0, currentMapSize.height > 0 else { return nil }
        return FoodMapSpreadSelectionRequest(
            camera: camera,
            request: request,
            width: Double(currentMapSize.width),
            height: Double(currentMapSize.height)
        )
    }

    private var spreadLayoutKey: FoodMapSpreadLayoutKey {
        FoodMapSpreadLayoutKey(
            isEnabled: isPhotoSpreadEnabled,
            camera: camera,
            width: Double(currentMapSize.width),
            height: Double(currentMapSize.height),
            candidateGeneration: spreadCandidateGeneration
        )
    }

    private var currentSpreadRemainderIDs: [UUID] {
        guard spreadCandidatesCamera == camera else { return [] }
        return spreadRemainderRecordIDs + spreadUnprojectedRecordIDs + spreadLayout.unplacedRecordIDs
    }

    private var currentSpreadRemainderCount: Int {
        guard spreadCandidatesCamera == camera else { return 0 }
        return spreadRemainderRecordIDs.count + spreadUnprojectedRecordIDs.count + spreadLayout.unplacedRecordIDs.count
    }

    private var thumbnailTaskKey: String? {
        guard isActive, let mapData else { return nil }
        let recordIDs = isPhotoSpreadEnabled
            ? spreadLayout.photos.map(\.recordID)
            : clusters.map(\.representativeRecordID)
        let keys = recordIDs.compactMap { id -> String? in
            guard let photo = mapData.recordsByID[id]?.photo else { return nil }
            return "\(id.uuidString):\(photo.id.uuidString):\(photo.sha256)"
        }.joined(separator: ",")
        return "\(isPhotoSpreadEnabled):\(revision?.databaseGeneration ?? 0):\(keys)"
    }

    var body: some View {
        Group {
            if isActive {
                GeometryReader { geometry in
                    mapCanvas(size: geometry.size)
                }
            } else {
                Color.clear
            }
        }
        .task(id: isActive ? request : nil) {
            guard isActive, let request, let library else { return }
            await loadMapData(request, from: library)
        }
        .task(id: clusteringRequest) {
            guard let request = clusteringRequest, let mapData else { return }
            let records = mapData.locatedRecords
            let camera = request.camera
            let result = await Task.detached(priority: .userInitiated) {
                JournalMapClusterer.cluster(
                    records: records,
                    viewport: camera.viewport,
                    cellWidth: camera.cellWidth,
                    maximumClusterCount: 60
                )
            }.value
            guard !Task.isCancelled else { return }
            clusters = result
        }
        .task(id: spreadSelectionRequest) {
            guard let request = spreadSelectionRequest, let mapData else { return }
            let records = mapData.locatedRecords
            let selection = await Task.detached(priority: .userInitiated) {
                JournalMapSpreadCandidateSelector.select(
                    records: records,
                    viewport: request.camera.viewport,
                    screenSize: JournalMapScreenSize(width: request.width, height: request.height),
                    maximumCount: 180
                )
            }.value
            guard !Task.isCancelled, spreadSelectionRequest == request else { return }
            spreadCandidates = selection.visibleRecords
            spreadCandidatesCamera = request.camera
            spreadRemainderRecordIDs = selection.remainderRecordIDs
            spreadUnprojectedRecordIDs = []
            spreadCandidateGeneration += 1
        }
        .task(id: thumbnailTaskKey) {
            await loadVisibleThumbnails()
        }
        .sheet(item: $sheetSelection) { selection in
            mapListSheet(selection)
        }
    }

    @ViewBuilder
    private func mapCanvas(size: CGSize) -> some View {
        MapReader { proxy in
            Map(position: $cameraPosition, interactionModes: [.pan, .zoom]) {
                if !isPhotoSpreadEnabled {
                    ForEach(clusters) { cluster in
                        Annotation(
                            markerAccessibilityLabel(for: cluster),
                            coordinate: CLLocationCoordinate2D(latitude: cluster.latitude, longitude: cluster.longitude),
                            anchor: .bottom
                        ) {
                            Button {
                                if cluster.recordCount == 1, let id = cluster.recordIDs.first {
                                    onOpenRecord(id)
                                } else {
                                    sheetSelection = FoodMapSheetSelection(mode: .cluster(cluster))
                                }
                            } label: {
                                FoodMapMarker(
                                    cluster: cluster,
                                    kind: mapData?.recordsByID[cluster.representativeRecordID]?.kind ?? "meal",
                                    image: thumbnailImages[cluster.representativeRecordID]?.image
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(markerAccessibilityLabel(for: cluster))
                            .accessibilityHint(cluster.recordCount == 1 ? "打开记录详情" : "查看此区域的记录")
                        }
                    }
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll, showsTraffic: false))
            .mapControls { MapScaleView() }
            .onMapCameraChange(frequency: .continuous) { _ in
                guard isPhotoSpreadEnabled else { return }
                let now = Date()
                guard now.timeIntervalSince(lastMapProjectionUpdateAt) >= 1.0 / 24 else { return }
                lastMapProjectionUpdateAt = now
                cameraMotionRevision &+= 1
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                guard size.width > 0 else { return }
                let rect = context.rect
                let world = MKMapSize.world
                let viewport = JournalMapViewport(
                    centerX: rect.midX / world.width,
                    centerY: rect.midY / world.height,
                    width: rect.width / world.width,
                    height: rect.height / world.height
                )
                let cellWidth = rect.width / Double(size.width) * 64 / world.width
                camera = FoodMapCamera(viewport: viewport, cellWidth: cellWidth)
            }
            .overlay(alignment: .topLeading) {
                mapControls(size: size)
            }
            .overlay {
                if isPhotoSpreadEnabled {
                    spreadMapOverlay(proxy: proxy, size: size)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                photoSpreadToggle
                    .frame(width: 44, height: 44)
                    .padding(.trailing, 12)
                    .padding(.bottom, 12)
            }
            .overlay(alignment: .topTrailing) {
                if isPhotoSpreadEnabled, currentSpreadRemainderCount > 0 {
                    Button {
                        sheetSelection = FoodMapSheetSelection(mode: .screenRemainder(currentSpreadRemainderIDs))
                    } label: {
                        Label("本屏其余 \(currentSpreadRemainderCount)", systemImage: "plus.circle")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .buttonStyle(FoodMapControlButtonStyle())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("本屏其余 \(currentSpreadRemainderCount) 条记录")
                    .accessibilityHint("查看当前视野内尚未单独展开的记录")
                    .padding(12)
                }
            }
            .overlay {
                if isLoading && mapData == nil {
                    ProgressView("正在读取饮食地图")
                        .padding(14)
                        .foodMapSurface()
                } else if let requestError {
                    VStack(spacing: 10) {
                        Text("地图记录读取失败")
                            .font(.headline)
                        Text(requestError)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("重试") {
                            guard let request, let library else { return }
                            Task { await loadMapData(request, from: library) }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(GanfanPalette.forest)
                    }
                    .padding(18)
                    .foodMapSurface()
                    .padding(28)
                } else if let mapData, mapData.locatedRecords.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "map")
                            .font(.title2)
                        Text(mapData.recordsWithoutLocation.isEmpty ? "没有匹配的记录" : "匹配的记录都没有地图位置")
                            .font(.headline)
                        if !mapData.recordsWithoutLocation.isEmpty {
                            Button("查看无地图位置的记录") {
                                sheetSelection = FoodMapSheetSelection(mode: .missingLocations)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(GanfanPalette.forest)
                        }
                    }
                    .padding(16)
                    .foodMapSurface()
                } else if mapData != nil, camera != nil,
                          isPhotoSpreadEnabled
                            ? spreadLayout.photos.isEmpty && currentSpreadRemainderCount == 0
                            : clusters.isEmpty {
                    Text("当前区域没有记录")
                        .font(.headline)
                        .padding(16)
                        .foodMapSurface()
                }
            }
            .task(id: spreadLayoutKey) {
                guard isPhotoSpreadEnabled, let camera,
                      spreadCandidatesCamera == camera else { return }
                guard !spreadCandidates.isEmpty else {
                    spreadLayout = JournalMapPhotoLayout(photos: [], overflowMarkers: [], unplacedRecordIDs: [])
                    spreadUnprojectedRecordIDs = []
                    return
                }
                let candidateRecords = spreadCandidates
                let anchors = candidateRecords.enumerated().compactMap { index, record -> JournalMapPhotoAnchor? in
                    guard let latitude = record.latitude, let longitude = record.longitude else { return nil }
                    let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
                    guard let point = proxy.convert(coordinate, to: .local),
                          point.x.isFinite, point.y.isFinite else { return nil }
                    let priority = (record.photo == nil ? 0 : 100_000) - index
                    return JournalMapPhotoAnchor(
                        id: record.id,
                        locationKey: locationKey(latitude: latitude, longitude: longitude),
                        point: JournalMapScreenPoint(x: Double(point.x), y: Double(point.y)),
                        priority: priority
                    )
                }
                let previous = Dictionary(uniqueKeysWithValues: spreadLayout.photos.map { ($0.recordID, $0) })
                let preferred = Dictionary(uniqueKeysWithValues: anchors.compactMap { anchor -> (UUID, JournalMapScreenPoint)? in
                    guard let previous = previous[anchor.id] else { return nil }
                    return (anchor.id, JournalMapScreenPoint(
                        x: previous.center.x + anchor.point.x - previous.anchor.x,
                        y: previous.center.y + anchor.point.y - previous.anchor.y
                    ))
                })
                let anchoredIDs = Set(anchors.map(\.id))
                let unprojectedIDs = candidateRecords.map(\.id).filter { !anchoredIDs.contains($0) }
                let reserved = spreadAvoidanceRects(for: size)
                let layout = await Task.detached(priority: .userInitiated) {
                    JournalMapPhotoLayouter.layout(
                        anchors: anchors,
                        in: JournalMapScreenSize(width: Double(size.width), height: Double(size.height)),
                        avoiding: reserved,
                        preferredPositions: preferred
                    )
                }.value
                guard !Task.isCancelled, self.spreadLayoutKey == spreadLayoutKey,
                      self.camera == camera, self.isPhotoSpreadEnabled else { return }
                spreadLayout = layout
                spreadUnprojectedRecordIDs = unprojectedIDs
            }
            .onAppear {
                currentMapSize = size
                setInitialCameraIfNeeded(for: mapData?.locatedRecords ?? [], in: size)
            }
            .onChange(of: size) { _, newSize in
                currentMapSize = newSize
                setInitialCameraIfNeeded(for: mapData?.locatedRecords ?? [], in: newSize)
            }
        }
    }

    private func mapControls(size: CGSize) -> some View {
        HStack(spacing: 8) {
            if let mapData, !mapData.locatedRecords.isEmpty {
                Button { fitAllRecords(in: size) } label: {
                    ZStack {
                        Circle()
                            .fill(.thinMaterial)
                            .frame(width: 34, height: 34)
                        Circle()
                            .stroke(GanfanPalette.card.opacity(0.8), lineWidth: 1)
                            .frame(width: 34, height: 34)
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .accessibilityLabel("查看全部记录")
                .accessibilityHint("重新显示当前筛选的所有地点")
            }
            if let mapData, !mapData.recordsWithoutLocation.isEmpty {
                Button {
                    sheetSelection = FoodMapSheetSelection(mode: .missingLocations)
                } label: {
                    Label(mapData.recordsWithoutLocation.count.formatted(), systemImage: "mappin.slash")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(.thinMaterial, in: Capsule())
                        .overlay(Capsule().stroke(GanfanPalette.card.opacity(0.8), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityLabel("无地图位置 \(mapData.recordsWithoutLocation.count) 条")
                .accessibilityHint("查看没有地图坐标的记录")
            }
        }
        .padding(12)
    }

    private var photoSpreadToggle: some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                isPhotoSpreadEnabled.toggle()
            }
        } label: {
            Image(systemName: isPhotoSpreadEnabled ? "square.grid.2x2.fill" : "photo")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isPhotoSpreadEnabled ? GanfanPalette.forest : GanfanPalette.ink)
                .frame(width: 34, height: 34)
                .background(.thinMaterial, in: Circle())
                .overlay(Circle().stroke(GanfanPalette.card.opacity(0.9), lineWidth: 1))
                .shadow(color: .black.opacity(0.10), radius: 4, y: 2)
        }
        .buttonStyle(.plain)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
        .accessibilityLabel(isPhotoSpreadEnabled ? "切换到聚合模式" : "切换到照片展开模式")
        .accessibilityValue(isPhotoSpreadEnabled ? "当前为照片展开模式" : "当前为聚合模式")
        .accessibilityHint(isPhotoSpreadEnabled ? "关闭照片展开并恢复地图聚合" : "尽量在地图上展开每条记录的照片")
    }

    private func spreadMapOverlay(proxy: MapProxy, size: CGSize) -> some View {
        let motionRevision = cameraMotionRevision
        return GeometryReader { _ in
            let _ = motionRevision
            let photos = spreadLayout.photos.compactMap { renderedPhoto(for: $0, proxy: proxy) }
            let overflowMarkers = spreadLayout.overflowMarkers.compactMap { renderedOverflow(for: $0, proxy: proxy) }
            ZStack {
                Canvas { context, _ in
                    for photo in photos where hypot(photo.center.x - photo.anchor.x, photo.center.y - photo.anchor.y) > 24 {
                        var line = Path()
                        line.move(to: photo.anchor)
                        line.addLine(to: photo.center)
                        context.stroke(line, with: .color(GanfanPalette.forest.opacity(0.62)), lineWidth: 1.25)

                        let dot = CGRect(x: photo.anchor.x - 3, y: photo.anchor.y - 3, width: 6, height: 6)
                        context.fill(Path(ellipseIn: dot), with: .color(GanfanPalette.forest))
                    }
                    for marker in overflowMarkers {
                        let dot = CGRect(x: marker.anchor.x - 3, y: marker.anchor.y - 3, width: 6, height: 6)
                        context.fill(Path(ellipseIn: dot), with: .color(GanfanPalette.forest.opacity(0.8)))
                    }
                }
                .allowsHitTesting(false)

                ForEach(photos) { photo in
                    Button {
                        onOpenRecord(photo.record.id)
                    } label: {
                        FoodMapSpreadPhotoMarker(
                            kind: photo.record.kind,
                            image: thumbnailImages[photo.record.id]?.image
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(photo.record.kind == "drink" ? "饮品" : "用餐")：\(photo.record.title)")
                    .accessibilityHint("打开记录详情")
                    .position(photo.center)
                }

                ForEach(overflowMarkers) { rendered in
                    Button {
                        sheetSelection = FoodMapSheetSelection(mode: .photoOverflow(rendered.marker.recordIDs))
                    } label: {
                        FoodMapPhotoOverflowBadge(count: rendered.marker.recordIDs.count)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("此处还有 \(rendered.marker.recordIDs.count) 条未展开记录")
                    .accessibilityHint("查看这些记录")
                    .position(rendered.center)
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .allowsHitTesting(true)
    }

    private func renderedPhoto(
        for position: JournalMapPhotoPosition,
        proxy: MapProxy
    ) -> FoodMapRenderedSpreadPhoto? {
        guard let record = mapData?.recordsByID[position.recordID],
              let latitude = record.latitude, let longitude = record.longitude,
              let point = proxy.convert(CLLocationCoordinate2D(latitude: latitude, longitude: longitude), to: .local),
              point.x.isFinite, point.y.isFinite else { return nil }
        let dx = point.x - position.anchor.x
        let dy = point.y - position.anchor.y
        return FoodMapRenderedSpreadPhoto(
            position: position,
            record: record,
            anchor: point,
            center: CGPoint(x: position.center.x + dx, y: position.center.y + dy)
        )
    }

    private func renderedOverflow(
        for marker: JournalMapPhotoOverflowMarker,
        proxy: MapProxy
    ) -> FoodMapRenderedOverflow? {
        guard let firstID = marker.recordIDs.first,
              let record = mapData?.recordsByID[firstID],
              let latitude = record.latitude, let longitude = record.longitude,
              let point = proxy.convert(CLLocationCoordinate2D(latitude: latitude, longitude: longitude), to: .local),
              point.x.isFinite, point.y.isFinite else { return nil }
        let dx = point.x - marker.anchor.x
        let dy = point.y - marker.anchor.y
        return FoodMapRenderedOverflow(
            marker: marker,
            anchor: point,
            center: CGPoint(x: marker.center.x + dx, y: marker.center.y + dy)
        )
    }

    private func spreadAvoidanceRects(for size: CGSize) -> [JournalMapScreenRect] {
        var rects: [JournalMapScreenRect] = []
        if let mapData, !mapData.locatedRecords.isEmpty || !mapData.recordsWithoutLocation.isEmpty {
            rects.append(JournalMapScreenRect(x: 0, y: 0, width: min(Double(size.width) * 0.68, 230), height: 56))
        }
        if currentSpreadRemainderCount > 0 {
            let width = min(Double(size.width) * 0.58, 205)
            rects.append(JournalMapScreenRect(x: Double(size.width) - width, y: 0, width: width, height: 56))
        }
        rects.append(JournalMapScreenRect(
            x: Double(size.width) - 62,
            y: Double(size.height) - 62,
            width: 50,
            height: 50
        ))
        rects.append(JournalMapScreenRect(x: 0, y: Double(size.height) - 58, width: 164, height: 58))
        return rects
    }

    private func locationKey(latitude: Double, longitude: Double) -> String {
        "\(Int64((latitude * 100_000).rounded())):\(Int64((longitude * 100_000).rounded()))"
    }

    private func loadMapData(_ request: FoodMapQueryRequest, from library: JournalSQLiteStore) async {
        guard !Task.isCancelled else { return }
        isLoading = true
        requestError = nil
        mapData = nil
        clusters = []
        spreadCandidates = []
        spreadCandidatesCamera = nil
        spreadRemainderRecordIDs = []
        spreadUnprojectedRecordIDs = []
        spreadLayout = JournalMapPhotoLayout(photos: [], overflowMarkers: [], unplacedRecordIDs: [])
        thumbnailImages = [:]
        defer {
            if self.request == request {
                isLoading = false
            }
        }

        do {
            let result = try await Task.detached(priority: .userInitiated) {
                FoodMapData(records: try library.mapRecords(matching: request.query))
            }.value
            guard !Task.isCancelled else { return }
            mapData = result
            setInitialCameraIfNeeded(for: result.locatedRecords, in: currentMapSize)
        } catch {
            guard !Task.isCancelled else { return }
            requestError = error.localizedDescription
        }
    }

    private func loadVisibleThumbnails() async {
        guard let mapData else { return }
        let recordIDs = isPhotoSpreadEnabled
            ? spreadLayout.photos.map(\.recordID)
            : clusters.map(\.representativeRecordID)
        let visibleIDs = Set(recordIDs)
        thumbnailImages = thumbnailImages.filter { id, loaded in
            guard visibleIDs.contains(id), let photo = mapData.recordsByID[id]?.photo else { return false }
            return loaded.sha256 == photo.sha256
        }
        var pendingThumbnails: [UUID: FoodMapThumbnail] = [:]
        for recordID in recordIDs {
            guard !Task.isCancelled else { return }
            guard let photo = mapData.recordsByID[recordID]?.photo else { continue }
            if let thumbnail = thumbnailImages[recordID], thumbnail.sha256 == photo.sha256 {
                continue
            }
            let key = GanfanThumbnailLoader.Key(resource: "food-map:\(photo.id.uuidString):\(photo.sha256)", dimension: 42, scale: 2)
            let asset = photo
            let photoStore = AppStoragePaths.photoStore
            let image = await GanfanThumbnailLoader.load(key) { try? photoStore.load(asset) }
            guard !Task.isCancelled else { return }
            if let image {
                pendingThumbnails[recordID] = FoodMapThumbnail(sha256: photo.sha256, image: image)
                if pendingThumbnails.count == 8 {
                    thumbnailImages.merge(pendingThumbnails, uniquingKeysWith: { _, new in new })
                    pendingThumbnails.removeAll(keepingCapacity: true)
                }
            }
        }
        if !pendingThumbnails.isEmpty {
            thumbnailImages.merge(pendingThumbnails, uniquingKeysWith: { _, new in new })
        }
    }

    private func mapListSheet(_ selection: FoodMapSheetSelection) -> some View {
        let title: String
        let records: [JournalMapRecord]
        switch selection.mode {
        case .cluster(let cluster):
            title = "附近的记录"
            records = cluster.recordIDs.compactMap { mapData?.recordsByID[$0] }
        case .missingLocations:
            title = "无地图位置 \(mapData?.recordsWithoutLocation.count ?? 0) 条"
            records = mapData?.recordsWithoutLocation ?? []
        case .photoOverflow(let ids):
            title = "此处还有 \(ids.count) 条记录"
            records = ids.compactMap { mapData?.recordsByID[$0] }
        case .screenRemainder(let ids):
            title = "本屏其余 \(ids.count) 条记录"
            records = ids.compactMap { mapData?.recordsByID[$0] }
        }
        return NavigationStack {
            List(records) { record in
                Button {
                    openRecordFromSheet(record.id)
                } label: {
                    FoodMapRecordRow(record: record)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(GanfanPalette.canvas)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { sheetSelection = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(26)
    }

    private func openRecordFromSheet(_ id: UUID) {
        sheetSelection = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            onOpenRecord(id)
        }
    }

    private func markerAccessibilityLabel(for cluster: JournalMapCluster) -> String {
        let kind = mapData?.recordsByID[cluster.representativeRecordID]?.kind == "drink" ? "饮品" : "用餐"
        return cluster.recordCount == 1 ? kind : "附近 \(cluster.recordCount) 条记录"
    }

    private func fitAllRecords(in size: CGSize) {
        guard let mapData, !mapData.locatedRecords.isEmpty else { return }
        cameraPosition = .rect(initialMapRect(for: mapData.locatedRecords, in: size))
    }

    private func setInitialCameraIfNeeded(for records: [JournalMapRecord], in size: CGSize) {
        guard !didSetInitialRegion, size.width > 0, size.height > 0, !records.isEmpty else { return }
        didSetInitialRegion = true
        cameraPosition = .rect(initialMapRect(for: records, in: size))
    }

    private func initialMapRect(for records: [JournalMapRecord], in size: CGSize) -> MKMapRect {
        let coordinates = records.compactMap { record -> (x: Double, y: Double)? in
            guard let latitude = record.latitude, let longitude = record.longitude else { return nil }
            let radians = min(max(latitude, -85.05112878), 85.05112878) * .pi / 180
            let x = (longitude + 180) / 360
            let y = (1 - log(tan(radians) + 1 / cos(radians)) / .pi) / 2
            return (x, y)
        }
        guard !coordinates.isEmpty else {
            let width = MKMapSize.world.width * 0.05
            let height = MKMapSize.world.height * 0.05
            return MKMapRect(
                x: MKMapSize.world.width * 0.5 - width / 2,
                y: MKMapSize.world.height * 0.5 - height / 2,
                width: width,
                height: height
            )
        }

        let longitudes = coordinates.map(\.x).sorted()
        var largestGap = -1.0
        var gapIndex = 0
        for index in longitudes.indices {
            let nextIndex = (index + 1) % longitudes.count
            let next = longitudes[nextIndex] + (nextIndex == 0 ? 1 : 0)
            let gap = next - longitudes[index]
            if gap > largestGap {
                largestGap = gap
                gapIndex = index
            }
        }
        let startIndex = (gapIndex + 1) % longitudes.count
        let arcStart = longitudes[startIndex]
        let unwrappedLongitudes = longitudes.map { $0 < arcStart ? $0 + 1 : $0 }
        let world = MKMapSize.world
        let projectedY = coordinates.map(\.y)
        var rectWidth = max((unwrappedLongitudes.max()! - unwrappedLongitudes.min()!) * world.width, world.width * 0.0002)
        var rectHeight = max((projectedY.max()! - projectedY.min()!) * world.height, world.height * 0.0002)
        let mapAspect = max(Double(size.width / size.height), 0.1)
        if rectWidth / rectHeight < mapAspect {
            rectWidth = rectHeight * mapAspect
        } else {
            rectHeight = rectWidth / mapAspect
        }
        rectWidth = min(rectWidth * 1.25, world.width)
        rectHeight = min(rectHeight * 1.25, world.height)

        let centerX = (unwrappedLongitudes.min()! + unwrappedLongitudes.max()!) / 2 * world.width
        let centerY = (projectedY.min()! + projectedY.max()!) / 2 * world.height
        let originY = min(max(centerY - rectHeight / 2, 0), max(0, world.height - rectHeight))
        return MKMapRect(x: centerX - rectWidth / 2, y: originY, width: rectWidth, height: rectHeight)
    }
}

private struct FoodMapMarker: View {
    let cluster: JournalMapCluster
    let kind: String
    let image: UIImage?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: kind == "drink" ? "cup.and.saucer.fill" : "fork.knife")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(GanfanPalette.forest)
                        .frame(width: 42, height: 42)
                        .background(GanfanPalette.paleLeaf)
                }
            }
            .frame(width: 42, height: 42)
            .clipShape(Circle())
            .overlay(Circle().stroke(GanfanPalette.card, lineWidth: 2))
            .shadow(color: .black.opacity(0.18), radius: 4, y: 2)

            if cluster.recordCount > 1 {
                Text(cluster.recordCount.formatted())
                    .font(.caption2.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(GanfanPalette.forest, in: Capsule())
                    .overlay(Capsule().stroke(.white, lineWidth: 1))
                    .offset(x: 8, y: -7)
            }
        }
        .frame(width: 52, height: 52)
        .contentShape(Circle())
    }
}

private struct FoodMapSpreadPhotoMarker: View {
    let kind: String
    let image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: kind == "drink" ? "cup.and.saucer.fill" : "fork.knife")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(GanfanPalette.forest)
                    .frame(width: 38, height: 38)
                    .background(GanfanPalette.paleLeaf)
            }
        }
        .frame(width: 38, height: 38)
        .clipShape(Circle())
        .overlay(Circle().stroke(GanfanPalette.card, lineWidth: 1.5))
        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
        .frame(width: 44, height: 44)
        .contentShape(Circle())
    }
}

private struct FoodMapPhotoOverflowBadge: View {
    let count: Int

    var body: some View {
        Text("+\(count)")
            .font(.caption2.weight(.bold))
            .fontDesign(.rounded)
            .monospacedDigit()
            .foregroundStyle(.white)
            .frame(width: 36, height: 36)
            .background(GanfanPalette.forest, in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: 1.5))
            .shadow(color: .black.opacity(0.15), radius: 3, y: 2)
            .frame(width: 44, height: 44)
            .contentShape(Circle())
    }
}

private struct FoodMapRecordRow: View {
    let record: JournalMapRecord

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: record.kind == "drink" ? "cup.and.saucer.fill" : "fork.knife")
                .font(.body.weight(.medium))
                .foregroundStyle(GanfanPalette.forest)
                .frame(width: 38, height: 38)
                .background(GanfanPalette.paleLeaf, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(record.title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(GanfanPalette.ink)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(record.kind == "drink" ? "饮品" : "用餐")
                    if !record.placeName.isEmpty {
                        Text("·")
                        Text(record.placeName).lineLimit(1)
                    }
                    Text("·")
                    Text(record.consumedAt.formatted(date: .abbreviated, time: .shortened))
                        .lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("打开记录详情")
    }
}

private struct FoodMapControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(GanfanPalette.forest)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(configuration.isPressed ? GanfanPalette.paleLeaf : GanfanPalette.card, in: Capsule())
            .overlay(Capsule().stroke(GanfanPalette.paleLeaf, lineWidth: 1))
            .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
    }
}

private extension View {
    func foodMapSurface() -> some View {
        background(GanfanPalette.card, in: RoundedRectangle(cornerRadius: GanfanShape.surface, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: GanfanShape.surface, style: .continuous)
                    .stroke(GanfanPalette.paleLeaf, lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
    }
}
