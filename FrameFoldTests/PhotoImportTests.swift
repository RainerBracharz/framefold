//
//  PhotoImportTests.swift
//
//  Fotos aus der Mediathek: JPEGs bleiben unverändert, große Fotos werden
//  begrenzt, der Aufnahmeort kommt nicht mit ins Werk.
//

import ImageIO
import UIKit
import XCTest
@testable import FrameFold

final class PhotoImportTests: XCTestCase {

    /// Bild mit Struktur, damit Neukodieren Pixel ändern würde.
    private func picture(_ width: Int, _ height: Int) -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            for i in 0..<60 {
                UIColor(hue: CGFloat(i) / 60, saturation: 0.8, brightness: 0.8, alpha: 1).setFill()
                ctx.cgContext.fillEllipse(in: CGRect(x: i * width / 60, y: (i * 37 % 60) * height / 60,
                                                     width: width / 9, height: height / 7))
            }
        }.cgImage!
    }

    private func encoded(_ image: CGImage, type: String = "public.jpeg", orientation: Int = 1, gps: Bool = false) -> Data {
        let data = NSMutableData()
        let target = CGImageDestinationCreateWithData(data, type as CFString, 1, nil)!
        var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.7,
                                      kCGImagePropertyOrientation: orientation]
        if gps {
            props[kCGImagePropertyGPSDictionary] = [kCGImagePropertyGPSLatitude: 48.1, kCGImagePropertyGPSLatitudeRef: "N",
                                                    kCGImagePropertyGPSLongitude: 15.6, kCGImagePropertyGPSLongitudeRef: "E"]
            props[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFModel: "Testkamera"]
        }
        CGImageDestinationAddImage(target, image, props as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        return data as Data
    }

    private func properties(_ data: Data) throws -> [CFString: Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.jpeg")
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    private func pixels(_ data: Data) throws -> Data {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return try XCTUnwrap(image.dataProvider?.data as Data?)
    }

    func testJPEGKeepsPixelsAndOrientationButLosesLocation() throws {
        for orientation in [1, 3, 6, 8] {
            let original = encoded(picture(1200, 900), orientation: orientation, gps: true)
            XCTAssertNotNil(try properties(original)[kCGImagePropertyGPSDictionary])

            let stored = try XCTUnwrap(UIImage.importedPhoto(original))
            let info = try properties(stored)
            XCTAssertEqual(try pixels(stored), try pixels(original), "Drehung \(orientation)")
            XCTAssertEqual(info[kCGImagePropertyOrientation] as? Int ?? 1, orientation)
            XCTAssertNil(info[kCGImagePropertyGPSDictionary])
            XCTAssertNil((info[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel])
            XCTAssertNil(stored.range(of: Data("Testkamera".utf8)))
            XCTAssertLessThanOrEqual(stored.count, original.count + 4096)   // ImageIO schreibt rund 2 KB Kopfdaten
            XCTAssertEqual(UIImage(data: stored)?.size, UIImage(data: original)?.size)
        }
    }

    func testLargePhotoIsLimitedAndUpright() throws {
        let stored = try XCTUnwrap(UIImage.importedPhoto(encoded(picture(5000, 3000), orientation: 6, gps: true)))
        let info = try properties(stored)
        XCTAssertEqual(info[kCGImagePropertyPixelHeight] as? Int, 4096)
        XCTAssertEqual(Double(info[kCGImagePropertyPixelWidth] as? Int ?? 0), 4096 * 3 / 5, accuracy: 2)
        XCTAssertEqual(info[kCGImagePropertyOrientation] as? Int ?? 1, 1)
        XCTAssertNil(info[kCGImagePropertyGPSDictionary])
    }

    func testOtherFormatsBecomeJPEGWithoutUpscaling() throws {
        for type in ["public.png", "public.heic"] {
            let stored = try XCTUnwrap(UIImage.importedPhoto(encoded(picture(800, 600), type: type)), type)
            let info = try properties(stored)
            XCTAssertEqual(info[kCGImagePropertyPixelWidth] as? Int, 800, type)
            XCTAssertEqual(info[kCGImagePropertyPixelHeight] as? Int, 600, type)
        }
    }

    func testBrokenDataIsRefused() {
        XCTAssertNil(UIImage.importedPhoto(Data("kein Bild".utf8)))
        XCTAssertNil(UIImage.importedPhoto(Data()))
    }
}
