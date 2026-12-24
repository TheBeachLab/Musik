//
//  AccountPictureStoreTest.swift
//  AmperfyKitTests
//
//  Created by TheBeachLab on 24.12.26.
//  Copyright (c) 2026 TheBeachLab. All rights reserved.
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

@testable import AmperfyKit
import UIKit
import XCTest

@MainActor
final class AccountPictureStoreTest: XCTestCase {
  private let account = TestAccountInfo.create1()
  private let otherAccount = TestAccountInfo.create2()
  private var folderURL: URL!
  private var store: AccountPictureStore!

  override func setUp() async throws {
    folderURL = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    store = AccountPictureStore(folderURL: folderURL)
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: folderURL)
  }

  /// Red in its middle third, blue at both ends of its long side.
  private func pictureData(width: CGFloat, height: CGFloat) -> Data {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let size = CGSize(width: width, height: height)
    return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 1) {
      UIColor.blue.setFill()
      $0.fill(CGRect(origin: .zero, size: size))
      UIColor.red.setFill()
      $0.fill(
        width > height
          ? CGRect(x: width / 3, y: 0, width: width / 3, height: height)
          : CGRect(x: 0, y: height / 3, width: width, height: height / 3)
      )
    }
  }

  private func color(of image: UIImage, x: CGFloat, y: CGFloat) -> [CGFloat] {
    var pixel = [UInt8](repeating: 0, count: 4)
    let context = CGContext(
      data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let cgImage = image.cgImage!
    let width = CGFloat(cgImage.width), height = CGFloat(cgImage.height)
    context.draw(
      cgImage,
      in: CGRect(x: -x * width, y: -(1 - y) * height, width: width, height: height)
    )
    return pixel.map { CGFloat($0) / 255 }
  }

  func testNoPictureAtFirst() {
    XCTAssertNil(store.image(for: account))
    XCTAssertNil(store.roundImage(for: account, diameter: 30))
  }

  func testPictureIsKeptAsSmallSquareOfItsMiddle() throws {
    for (width, height) in [(900.0, 300.0), (300.0, 900.0)] {
      try store.save(imageData: pictureData(width: width, height: height), for: account)

      let image = try XCTUnwrap(AccountPictureStore(folderURL: folderURL).image(for: account))
      XCTAssertEqual(image.cgImage?.width, AccountPictureStore.sideLength)
      XCTAssertEqual(image.cgImage?.height, AccountPictureStore.sideLength)
      for position in [0.1, 0.5, 0.9] {
        let color = color(of: image, x: position, y: position)
        XCTAssertGreaterThan(color[0], 0.8, "red at \(position)")
        XCTAssertLessThan(color[2], 0.2, "no blue at \(position)")
      }
    }
  }

  func testRoundImageHasTheAskedSizeAndClearCorners() throws {
    try store.save(imageData: pictureData(width: 900, height: 300), for: account)

    let image = try XCTUnwrap(store.roundImage(for: account, diameter: 30))
    XCTAssertEqual(image.size, CGSize(width: 30, height: 30))
    XCTAssertEqual(image.renderingMode, .alwaysOriginal)
    XCTAssertEqual(color(of: image, x: 0.02, y: 0.02)[3], 0)
    XCTAssertEqual(color(of: image, x: 0.5, y: 0.5)[3], 1)
  }

  func testEachAccountHasItsOwnPicture() throws {
    try store.save(imageData: pictureData(width: 300, height: 300), for: account)
    XCTAssertNotNil(store.image(for: account))
    XCTAssertNil(store.image(for: otherAccount))
  }

  func testFileThatIsNoPictureIsRefusedAndTheOldPictureStays() throws {
    try store.save(imageData: pictureData(width: 300, height: 300), for: account)
    XCTAssertThrowsError(try store.save(imageData: Data("text".utf8), for: account)) {
      XCTAssertEqual($0.localizedDescription, "This file is not a picture.")
    }
    XCTAssertNotNil(store.image(for: account))
  }

  func testDeletedPictureIsGone() throws {
    try store.save(imageData: pictureData(width: 300, height: 300), for: account)
    store.delete(for: account)
    XCTAssertNil(store.image(for: account))
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folderURL.path), [])
  }

  func testChangesAreAnnounced() throws {
    let data = pictureData(width: 300, height: 300)
    let changes: [() throws -> ()] = [
      { try self.store.save(imageData: data, for: self.account) },
      { self.store.delete(for: self.account) },
    ]
    for change in changes {
      let announced = expectation(forNotification: .accountPictureChanged, object: nil)
      try change()
      wait(for: [announced], timeout: 1)
    }
  }
}
