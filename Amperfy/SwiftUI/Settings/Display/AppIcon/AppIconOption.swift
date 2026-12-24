//
//  AppIconOption.swift
//  Amperfy
//
//  Created by David Klopp on 09.11.26.
//  Copyright © 2026 Maximilian Bauer. All rights reserved.
//
import Foundation

struct AppIconOption: Identifiable {
  let title: String
  let iconName: String?
  let previewName: String

  var id: String { iconName ?? "Default" }

  /// The Musik note in several colours. Made by `Design/Musik/build-colour-icons.py`.
  static let all: [AppIconOption] =
    [AppIconOption(title: "Default", iconName: nil, previewName: "MusikPreview")] +
    ["Blue", "Teal", "Green", "Yellow", "Red", "Pink", "Purple"].map {
      AppIconOption(title: $0, iconName: "Musik\($0)", previewName: "Musik\($0)Preview")
    }
}
