import Foundation

public struct PhotoCaptureMetadata: Equatable, Sendable {
    public let capturedAt: Date?
    public let latitude: Double?
    public let longitude: Double?

    public init(capturedAt: Date?, latitude: Double?, longitude: Double?) {
        self.capturedAt = capturedAt
        self.latitude = latitude
        self.longitude = longitude
    }
}

public struct MealPhotoMetadataUpdate: Equatable, Sendable {
    public let capturedAt: Date?
    public let latitude: Double?
    public let longitude: Double?

    fileprivate init(capturedAt: Date?, latitude: Double?, longitude: Double?) {
        self.capturedAt = capturedAt
        self.latitude = latitude
        self.longitude = longitude
    }
}

public enum MealPhotoMetadataPolicy {
    public static func update(
        locationIsSpecified: Bool,
        metadata: PhotoCaptureMetadata
    ) -> MealPhotoMetadataUpdate? {
        guard !locationIsSpecified else { return nil }

        let hasValidCoordinates: Bool
        if let latitude = metadata.latitude, let longitude = metadata.longitude {
            hasValidCoordinates = latitude.isFinite && longitude.isFinite
                && (-90...90).contains(latitude) && (-180...180).contains(longitude)
        } else {
            hasValidCoordinates = false
        }

        guard metadata.capturedAt != nil || hasValidCoordinates else { return nil }
        return MealPhotoMetadataUpdate(
            capturedAt: metadata.capturedAt,
            latitude: hasValidCoordinates ? metadata.latitude : nil,
            longitude: hasValidCoordinates ? metadata.longitude : nil
        )
    }
}
