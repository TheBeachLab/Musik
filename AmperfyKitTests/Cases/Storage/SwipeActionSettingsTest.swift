//
//  SwipeActionSettingsTest.swift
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
import XCTest

class SwipeActionSettingsTest: XCTestCase {
  func testDeleteOnServerHasItsOwnNumber() {
    XCTAssertEqual(SwipeActionType.deleteOnServer.rawValue, 100)
    XCTAssertEqual(SwipeActionType(rawValue: 100), .deleteOnServer)
    XCTAssertEqual(SwipeActionType.deleteOnServer.displayName, "Delete on Server")
  }

  func testDefaults() {
    let defaults = SwipeActionSettings.defaultSettings
    XCTAssertEqual(defaults.leading, [.appendContextQueue, .insertContextQueue, .addToPlaylist])
    XCTAssertEqual(
      defaults.trailing,
      [
        .appendUserQueue, .insertUserQueue, .appendPodcastQueue, .insertPodcastQueue, .download,
        .deleteOnServer,
      ]
    )
  }

  func testSettingsWithTheNewActionSurviveSaving() throws {
    let data = try JSONEncoder().encode(SwipeActionSettings.defaultSettings)
    let read = try JSONDecoder().decode(SwipeActionSettings.self, from: data)
    XCTAssertEqual(read.trailing.last, .deleteOnServer)
  }
}
