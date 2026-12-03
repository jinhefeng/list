import Foundation
import XCTest
@testable import GanfanCore

final class MealPhotoMetadataPolicyTests: XCTestCase {
    func testUsesPhotoTimeAndCoordinatesWhenMealHasNoLocation() throws {
        let capturedAt = Date(timeIntervalSince1970: 1_795_827_600)
        let metadata = PhotoCaptureMetadata(capturedAt: capturedAt, latitude: 31.2304, longitude: 121.4737)

        let update = try XCTUnwrap(MealPhotoMetadataPolicy.update(locationIsSpecified: false, metadata: metadata))

        XCTAssertEqual(update.capturedAt, capturedAt)
        XCTAssertEqual(update.latitude, 31.2304)
        XCTAssertEqual(update.longitude, 121.4737)
    }

    func testUsesPhotoTimeWhenPhotoHasNoGPS() throws {
        let capturedAt = Date(timeIntervalSince1970: 1_795_827_600)
        let metadata = PhotoCaptureMetadata(capturedAt: capturedAt, latitude: nil, longitude: nil)

        let update = try XCTUnwrap(MealPhotoMetadataPolicy.update(locationIsSpecified: false, metadata: metadata))

        XCTAssertEqual(update.capturedAt, capturedAt)
        XCTAssertNil(update.latitude)
        XCTAssertNil(update.longitude)
    }

    func testUsesGPSWhenPhotoHasNoCaptureTime() throws {
        let metadata = PhotoCaptureMetadata(capturedAt: nil, latitude: 31.2304, longitude: 121.4737)

        let update = try XCTUnwrap(MealPhotoMetadataPolicy.update(locationIsSpecified: false, metadata: metadata))

        XCTAssertNil(update.capturedAt)
        XCTAssertEqual(update.latitude, 31.2304)
        XCTAssertEqual(update.longitude, 121.4737)
    }

    func testIgnoresPhotoWithoutCaptureTimeOrGPS() {
        let metadata = PhotoCaptureMetadata(capturedAt: nil, latitude: nil, longitude: nil)

        XCTAssertNil(MealPhotoMetadataPolicy.update(locationIsSpecified: false, metadata: metadata))
    }

    func testDoesNotUsePhotoMetadataWhenMealAlreadyHasLocation() {
        let metadata = PhotoCaptureMetadata(
            capturedAt: Date(timeIntervalSince1970: 1_795_827_600),
            latitude: 31.2304,
            longitude: 121.4737
        )

        XCTAssertNil(MealPhotoMetadataPolicy.update(locationIsSpecified: true, metadata: metadata))
    }

    func testRejectsInvalidPhotoCoordinatesButKeepsCaptureTime() throws {
        let capturedAt = Date(timeIntervalSince1970: 1_795_827_600)
        let metadata = PhotoCaptureMetadata(capturedAt: capturedAt, latitude: 91, longitude: 121.4737)

        let update = try XCTUnwrap(MealPhotoMetadataPolicy.update(locationIsSpecified: false, metadata: metadata))

        XCTAssertEqual(update.capturedAt, capturedAt)
        XCTAssertNil(update.latitude)
        XCTAssertNil(update.longitude)
    }
}
