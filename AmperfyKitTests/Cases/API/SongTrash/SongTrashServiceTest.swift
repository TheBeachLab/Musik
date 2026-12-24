//
//  SongTrashServiceTest.swift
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

@MainActor
final class SongTrashServiceTest: XCTestCase {
  private let notificationHandler = EventNotificationHandler()
  private var isOnlineMode = true
  private var isConnected = true

  override func setUp() {
    StubURLProtocol.reset()
  }

  override func tearDown() {
    StubURLProtocol.reset()
  }

  private func makeService(serverUrl: String = "https://music.example/music") -> SongTrashService {
    let credentials = LoginCredentials(
      serverUrl: serverUrl,
      username: "ana",
      password: "secret",
      backendApi: .subsonic
    )
    return SongTrashService(
      credentials: { credentials },
      clientCertificate: { nil },
      isOnlineMode: { self.isOnlineMode },
      isConnected: { self.isConnected },
      notificationHandler: notificationHandler,
      client: SongTrashClient(makeConfiguration: { StubURLProtocol.configuration() })
    )
  }

  private func answer(_ status: Int, _ body: String = "") {
    StubURLProtocol.respond { _ in .success(.init(status: status, body: Data(body.utf8))) }
  }

  private func answerThatThereIsATrash() {
    answer(200, #"{"trash": true, "retentionDays": 30}"#)
  }

  private func waitForRequests(_ count: Int) async throws {
    for _ in 0 ..< 500 where StubURLProtocol.requests.count < count {
      try await Task.sleep(for: .milliseconds(10))
    }
    // time for a request too many to show up
    try await Task.sleep(for: .milliseconds(200))
    XCTAssertEqual(StubURLProtocol.requests.count, count)
  }

  func testNextState() {
    let yes = SongTrashState.yes(retentionDays: 30)
    let expected: [(SongTrashState, SongTrashCapability, SongTrashState)] = [
      (.unknown, .available(retentionDays: 30), yes),
      (.unknown, .notAllowed, .no),
      (.unknown, .noTrash, .no),
      (.unknown, .unknown, .unknown),
      (yes, .unknown, yes),
      (yes, .notAllowed, .no),
      (.no, .available(retentionDays: 7), .yes(retentionDays: 7)),
    ]
    for (state, capability, next) in expected {
      XCTAssertEqual(
        SongTrashRule.next(after: state, answer: capability),
        next,
        "\(state), \(capability)"
      )
    }
  }

  func testRemovalRuleTruthTable() {
    for isSingleSong in [true, false] {
      for state in [SongTrashState.unknown, .yes(retentionDays: 30), .no] {
        for isOnlineMode in [true, false] {
          for isConnected in [true, false] {
            let isOffered = SongTrashRule.isRemovalOffered(
              isSingleSong: isSingleSong,
              state: state,
              isOnlineMode: isOnlineMode,
              isConnected: isConnected
            )
            XCTAssertEqual(
              isOffered,
              isSingleSong && state == .yes(retentionDays: 30) && isOnlineMode && isConnected,
              "\(isSingleSong), \(state), \(isOnlineMode), \(isConnected)"
            )
          }
        }
      }
    }
  }

  func testRefreshAsksAndKeepsTheAnswer() async {
    answerThatThereIsATrash()
    let service = makeService()
    XCTAssertEqual(service.state, .unknown)
    await service.refresh()
    XCTAssertEqual(service.state, .yes(retentionDays: 30))
    XCTAssertTrue(service.isRemovalOffered(isSingleSong: true))
    XCTAssertEqual(
      StubURLProtocol.requests.map { $0.url?.absoluteString },
      ["https://music.example/music/musik/v1/capabilities"]
    )
  }

  func testNoQuestionWithoutNetworkOrInOfflineMode() async {
    answerThatThereIsATrash()
    let service = makeService()
    isConnected = false
    await service.refresh()
    isConnected = true
    isOnlineMode = false
    await service.refresh()
    XCTAssertTrue(StubURLProtocol.requests.isEmpty)
    XCTAssertEqual(service.state, .unknown)
  }

  func testAFailedQuestionKeepsTheState() async {
    answerThatThereIsATrash()
    let service = makeService()
    await service.refresh()
    answer(500)
    await service.refresh()
    XCTAssertEqual(StubURLProtocol.requests.count, 2)
    XCTAssertEqual(service.state, .yes(retentionDays: 30))
  }

  func testForbiddenTrashTurnsTheStateToNo() async {
    answerThatThereIsATrash()
    let service = makeService()
    await service.refresh()
    answer(403)
    let outcome = await service.trash(songId: "song-1")
    XCTAssertEqual(outcome, .notAllowed)
    XCTAssertEqual(service.state, .no)
    XCTAssertEqual(
      StubURLProtocol.requests.last?.url?.absoluteString,
      "https://music.example/music/musik/v1/trash"
    )
  }

  func testPlainHttpAccountIsNoWithoutARequest() async {
    answerThatThereIsATrash()
    let service = makeService(serverUrl: "http://music.example")
    await service.refresh()
    XCTAssertEqual(service.state, .no)
    let outcome = await service.trash(songId: "song-1")
    XCTAssertEqual(outcome, .unknownResult)
    XCTAssertTrue(StubURLProtocol.requests.isEmpty)
  }

  func testTwoServicesDoNotShareState() async {
    answerThatThereIsATrash()
    let asked = makeService()
    let other = makeService()
    await asked.refresh()
    XCTAssertEqual(asked.state, .yes(retentionDays: 30))
    XCTAssertEqual(other.state, .unknown)
  }

  func testStartAsksAndRegistersOnce() async throws {
    answerThatThereIsATrash()
    let service = makeService()
    service.start()
    service.start()
    try await waitForRequests(2)
    notificationHandler.post(name: .networkStatusChanged, object: nil, userInfo: nil)
    try await waitForRequests(3)
    notificationHandler.post(name: .offlineModeChanged, object: nil, userInfo: nil)
    try await waitForRequests(4)
    XCTAssertEqual(service.state, .yes(retentionDays: 30))
  }
}
