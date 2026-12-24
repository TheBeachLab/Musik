//
//  MusikIdentityTest.swift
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

import XCTest

final class MusikIdentityTest: XCTestCase {
  private func info(_ key: String) -> Any? { Bundle.main.object(forInfoDictionaryKey: key) }

  func testTheAppIsMusik() {
    XCTAssertEqual(Bundle.main.bundleIdentifier, "musik.beachlab.org")
    XCTAssertEqual(info("CFBundleDisplayName") as? String, "Musik")
  }

  func testUrlSchemeAndBackgroundTask() {
    let urlTypes = info("CFBundleURLTypes") as? [[String: Any]]
    XCTAssertEqual(urlTypes?.first?["CFBundleURLName"] as? String, "musik.beachlab.org")
    XCTAssertEqual(urlTypes?.first?["CFBundleURLSchemes"] as? [String], ["musik"])
    XCTAssertEqual(
      info("BGTaskSchedulerPermittedIdentifiers") as? [String],
      ["musik.beachlab.org.RefreshTask"]
    )
  }

  func testSiriDoesNotKnowItAsAmperfy() {
    let names = (info("INAlternativeAppNames") as? [[String: Any]] ?? [])
      .flatMap { $0.values.compactMap { $0 as? String } }
    XCTAssertFalse(names.isEmpty)
    XCTAssertTrue(names.allSatisfy { $0.lowercased() == "musik" })
  }

  func testSiriPhrasesNameMusik() throws {
    let url = try XCTUnwrap(
      Bundle.main.url(forResource: "AppIntentVocabulary", withExtension: "plist")
    )
    let vocabulary = try PropertyListSerialization.propertyList(
      from: Data(contentsOf: url), format: nil
    )
    let text = String(describing: vocabulary)
    XCTAssertTrue(text.contains("in Musik"))
    XCTAssertFalse(text.contains("Amperfy"))
  }

  func testLocalNetworkReasonNamesMusik() throws {
    let reason = try XCTUnwrap(info("NSLocalNetworkUsageDescription") as? String)
    XCTAssertTrue(reason.contains("Musik"))
    XCTAssertFalse(reason.contains("Amperfy"))
  }
}
