//
//  AccountPictureStore.swift
//  AmperfyKit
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

import ImageIO
import UIKit

// MARK: - AccountPictureError

public enum AccountPictureError: LocalizedError {
  case noPicture

  public var errorDescription: String? {
    switch self {
    case .noPicture: "This file is not a picture."
    }
  }
}

// MARK: - AccountPictureStore

/// The picture the user chose for an account. It stays on this device: Subsonic servers have no
/// call to receive it. Only a small square is kept, without the data (e.g. the place) of the photo.
@MainActor
public final class AccountPictureStore {
  static let sideLength = 256

  public static let shared = AccountPictureStore(
    folderURL: URL.applicationSupportDirectory
      .appendingPathComponent("AccountPictures", isDirectory: true)
  )

  private let folderURL: URL

  init(folderURL: URL) {
    self.folderURL = folderURL
  }

  private func fileURL(for accountInfo: AccountInfo) -> URL {
    let ident = accountInfo.ident
    let name = ident.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ident
    return folderURL.appendingPathComponent("\(name).png", isDirectory: false)
  }

  public func image(for accountInfo: AccountInfo) -> UIImage? {
    UIImage(contentsOfFile: fileURL(for: accountInfo).path)
  }

  public func roundImage(for accountInfo: AccountInfo, diameter: CGFloat) -> UIImage? {
    guard let image = image(for: accountInfo) else { return nil }
    let bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
    return UIGraphicsImageRenderer(size: bounds.size).image { _ in
      UIBezierPath(ovalIn: bounds).addClip()
      image.draw(in: bounds)
    }.withRenderingMode(.alwaysOriginal)
  }

  public func save(imageData: Data, for accountInfo: AccountInfo) throws {
    guard let picture = Self.squarePNG(from: imageData) else { throw AccountPictureError.noPicture }
    try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
    try picture.write(to: fileURL(for: accountInfo), options: .atomic)
    NotificationCenter.default.post(name: .accountPictureChanged, object: nil)
  }

  public func delete(for accountInfo: AccountInfo) {
    try? FileManager.default.removeItem(at: fileURL(for: accountInfo))
    NotificationCenter.default.post(name: .accountPictureChanged, object: nil)
  }

  /// The middle of the picture. ImageIO reads large photos scaled down and turned upright.
  private static func squarePNG(from imageData: Data) -> Data? {
    let options = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: sideLength * 4,
    ] as CFDictionary
    guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    else { return nil }
    let side = CGFloat(sideLength)
    let scale = side / CGFloat(min(image.width, image.height))
    let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
      .pngData { _ in
        UIImage(cgImage: image).draw(in: CGRect(
          origin: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2),
          size: size
        ))
      }
  }
}
