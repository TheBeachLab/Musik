//
//  PlaylistAdditionStoreTest.swift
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
final class PlaylistAdditionStoreTest: XCTestCase {
  private var directory: URL!
  private var fileURL: URL!
  private var store: PlaylistAdditionStore!

  private let first = PlaylistReference(
    objectURI: URL(string: "x-coredata://store/Playlist/p1")!,
    serverId: "p1"
  )
  private let second = PlaylistReference(
    objectURI: URL(string: "x-coredata://store/Playlist/p2")!,
    serverId: "p2"
  )

  override func setUp() async throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    fileURL = directory.appendingPathComponent("additions.json")
    store = PlaylistAdditionStore(fileURL: fileURL)
  }

  override func tearDown() async throws {
    try? FileManager.default.removeItem(at: directory)
  }

  private func reload() -> PlaylistAdditionStore {
    PlaylistAdditionStore(fileURL: fileURL)
  }

  func testSurvivesAReload() throws {
    try store.add(songIds: ["a", "b"], to: first)

    let additions = reload().additions
    XCTAssertEqual(additions.count, 1)
    XCTAssertEqual(additions.first?.playlist, first)
    XCTAssertEqual(additions.first?.songIds, ["a", "b"])
    XCTAssertNil(additions.first?.sentSongIds)
    XCTAssertEqual(additions.first?.answeredErrors, 0)
  }

  func testEntriesOfAPlaylistComeOldestFirst() throws {
    try store.add(songIds: ["a"], to: first)
    try store.add(songIds: ["b"], to: second)
    try store.add(songIds: ["c"], to: first)

    XCTAssertEqual(store.additions(for: first).map(\.songIds), [["a"], ["c"]])
    XCTAssertEqual(reload().additions(for: first).map(\.songIds), [["a"], ["c"]])
  }

  func testALongAdditionIsCut() throws {
    let ids = (0 ..< 250).map { "s\($0)" }

    let added = try store.add(songIds: ids, to: first)

    XCTAssertEqual(added.map(\.songIds.count), [100, 100, 50])
    XCTAssertEqual(added.flatMap(\.songIds), ids)
    XCTAssertEqual(reload().additions, added)
  }

  func testStrikeLastTakesTheLastMatch() throws {
    try store.add(songIds: ["a", "b", "a"], to: first)
    try store.add(songIds: ["c", "a"], to: first)

    XCTAssertTrue(try store.strikeLast(songId: "a", in: first))
    XCTAssertEqual(store.additions.map(\.songIds), [["a", "b", "a"], ["c"]])

    XCTAssertTrue(try store.strikeLast(songId: "a", in: first))
    XCTAssertEqual(store.additions.map(\.songIds), [["a", "b"], ["c"]])

    XCTAssertFalse(try store.strikeLast(songId: "x", in: first))
    XCTAssertFalse(try store.strikeLast(songId: "c", in: second))
    XCTAssertEqual(reload().additions.map(\.songIds), [["a", "b"], ["c"]])
  }

  func testAnEmptiedEntryGoes() throws {
    try store.add(songIds: ["a"], to: first)
    XCTAssertTrue(try store.strikeLast(songId: "a", in: first))
    XCTAssertEqual(store.additions, [])

    let id = try XCTUnwrap(store.add(songIds: ["a"], to: first).first?.id)
    try store.markSent(id)
    XCTAssertTrue(try store.strikeLast(songId: "a", in: first))

    let additions = reload().additions
    XCTAssertEqual(additions.map(\.songIds), [[]])
    XCTAssertEqual(additions.map(\.sentSongIds), [["a"]])

    // nothing is left to send or to look for once the doubt is gone
    try store.clearSent(id)
    XCTAssertEqual(reload().additions, [])
  }

  func testStrikeEverywhere() throws {
    try store.add(songIds: ["a", "b", "a"], to: first)
    try store.add(songIds: ["a"], to: first)
    try store.add(songIds: ["c", "a"], to: second)

    try store.strikeEverywhere(songId: "a")

    XCTAssertEqual(store.additions.map(\.songIds), [["b"], ["c"]])
    XCTAssertEqual(reload().additions.map(\.songIds), [["b"], ["c"]])
  }

  func testSentAndCleared() throws {
    let id = try XCTUnwrap(store.add(songIds: ["a", "b"], to: first).first?.id)

    try store.markSent(id)
    XCTAssertEqual(store.additions.first?.sentSongIds, ["a", "b"])
    XCTAssertEqual(reload().additions.first?.sentSongIds, ["a", "b"])

    try store.clearSent(id)
    XCTAssertNil(store.additions.first?.sentSongIds)
    XCTAssertNil(reload().additions.first?.sentSongIds)
    XCTAssertEqual(reload().additions.first?.songIds, ["a", "b"])

    try store.remove(id)
    XCTAssertEqual(reload().additions, [])
  }

  func testAnsweredErrorsAreCounted() throws {
    let id = try XCTUnwrap(store.add(songIds: ["a"], to: first).first?.id)

    let start = Date(timeIntervalSince1970: 1_800_000_000)

    XCTAssertEqual(try store.countAnsweredError(id, now: start), 1)
    XCTAssertEqual(try store.countAnsweredError(id, now: start + 3600), 2)
    XCTAssertEqual(try reload().countAnsweredError(id, now: start + 7200), 3)
    XCTAssertEqual(reload().additions.first?.answeredErrors, 3)
  }

  func testAnsweredErrorsAreCountedOnceAnHour() throws {
    let id = try XCTUnwrap(store.add(songIds: ["a"], to: first).first?.id)
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    XCTAssertEqual(try store.countAnsweredError(id, now: start), 1)
    XCTAssertEqual(try store.countAnsweredError(id, now: start + 60), 1)
    XCTAssertEqual(try reload().countAnsweredError(id, now: start + 3599), 1)
    // the hour runs from the last counted error, not from the last error
    XCTAssertEqual(try store.countAnsweredError(id, now: start + 3600), 2)
  }

  func testAFileWithoutTheTimeOfTheLastErrorLoads() throws {
    let json = """
    {"additions": [{
      "id": "5D0C1C1E-0B1B-4C62-9C5E-0D8C7B1F0A11",
      "playlist": {"objectURI": "x-coredata://store/Playlist/p1", "serverId": "p1"},
      "songIds": ["a"], "createdAt": 800000000, "answeredErrors": 2
    }], "creations": []}
    """
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data(json.utf8).write(to: fileURL)

    let old = reload()

    let entry = try XCTUnwrap(old.additions.first)
    XCTAssertEqual(entry.songIds, ["a"])
    XCTAssertEqual(entry.answeredErrors, 2)
    XCTAssertNil(entry.lastAnsweredErrorAt)
    XCTAssertEqual(try old.countAnsweredError(entry.id), 3)
  }

  func testStrikeEverywhereReachesTheSentSongs() throws {
    let entries = try store.add(songIds: ["a", "b"], to: first)
      + store.add(songIds: ["a"], to: second)
    for entry in entries {
      try store.markSent(entry.id)
    }

    try store.strikeEverywhere(songId: "a")

    // of the second entry nothing is left, not even a doubt
    XCTAssertEqual(reload().additions.map(\.songIds), [["b"]])
    XCTAssertEqual(reload().additions.map(\.sentSongIds), [["b"]])
  }

  func testServerIdReachesEveryEntryOfThePlaylist() throws {
    let uri = URL(string: "x-coredata://store/Playlist/p9")!
    let otherURI = URL(string: "x-coredata://store/Playlist/p10")!
    let local = PlaylistReference(objectURI: uri, serverId: "")
    try store.add(songIds: ["a"], to: local)
    try store.add(songIds: ["b"], to: local)
    try store.add(songIds: ["c"], to: PlaylistReference(objectURI: otherURI, serverId: ""))

    try store.setServerId("p9", for: uri)

    XCTAssertEqual(store.additions.map(\.playlist.serverId), ["p9", "p9", ""])
    let byServerId = PlaylistReference(objectURI: otherURI, serverId: "p9")
    XCTAssertEqual(reload().additions(for: byServerId).map(\.songIds), [["a"], ["b"], ["c"]])
    let onlyByServerId = PlaylistReference(
      objectURI: URL(string: "x-coredata://store/Playlist/p11")!,
      serverId: "p9"
    )
    XCTAssertEqual(reload().additions(for: onlyByServerId).map(\.songIds), [["a"], ["b"]])

    try store.setObjectURI(otherURI, forServerId: "p9")
    XCTAssertEqual(reload().additions.map(\.playlist.objectURI), [otherURI, otherURI, otherURI])
  }

  func testDiscardAndCreationMarker() throws {
    let creation = PlaylistCreation(objectURI: first.objectURI, name: "Road")
    try store.add(songIds: ["a"], to: first)
    try store.add(songIds: ["b"], to: second)
    try store.setCreation(creation, for: first.objectURI)

    XCTAssertEqual(reload().creation(for: first.objectURI), creation)
    XCTAssertNil(reload().creation(for: second.objectURI))

    try store.discard(playlist: first)

    XCTAssertEqual(reload().additions.map(\.songIds), [["b"]])
    XCTAssertNil(reload().creation(for: first.objectURI))

    try store.setCreation(creation, for: first.objectURI)
    try store.setCreation(nil, for: first.objectURI)
    XCTAssertEqual(reload().creations, [])
  }

  func testAnUnreadableFileIsKeptAside() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data("not json".utf8).write(to: fileURL)

    let broken = reload()

    XCTAssertEqual(broken.additions, [])
    XCTAssertEqual(broken.creations, [])
    let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    let kept = try XCTUnwrap(names.first { $0.hasPrefix("additions.json.unreadable-") })
    let content = try Data(contentsOf: directory.appendingPathComponent(kept))
    XCTAssertEqual(content, Data("not json".utf8))
  }

  func testDeletingTheFileEndsItsStores() throws {
    let creation = PlaylistCreation(objectURI: first.objectURI, name: "Road")
    let id = try XCTUnwrap(store.add(songIds: ["a"], to: first).first?.id)
    try store.setCreation(creation, for: first.objectURI)
    // left over from before a full sync: the new manager has a store of its own
    let newer = reload()
    let other = PlaylistAdditionStore(fileURL: directory.appendingPathComponent("other.json"))
    try other.add(songIds: ["x"], to: first)

    PlaylistAdditionStore.deleteFile(at: fileURL)

    for ended in [store!, newer] {
      XCTAssertEqual(ended.additions, [])
      XCTAssertEqual(ended.creations, [])
      try ended.markSent(id)
      try ended.remove(id)
      try ended.add(songIds: ["b"], to: second)
      try ended.setCreation(creation, for: first.objectURI)
      XCTAssertEqual(ended.additions, [])
      XCTAssertEqual(ended.creations, [])
    }
    XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    XCTAssertEqual(other.additions.map(\.songIds), [["x"]])

    // the same account can sign in again
    try reload().add(songIds: ["c"], to: first)
    XCTAssertEqual(reload().additions.map(\.songIds), [["c"]])
  }

  func testDeletingTheFileDeletesItsUnreadableCopies() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let kept = "other.json.unreadable-1"
    for name in ["additions.json.unreadable-1", "additions.json.unreadable-22", kept] {
      try Data().write(to: directory.appendingPathComponent(name))
    }

    PlaylistAdditionStore.deleteFile(at: fileURL)

    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [kept])
  }

  func testAFileHasOneLiveStore() throws {
    let shared = PlaylistAdditionStore.store(at: directory.appendingPathComponent("shared.json"))
    let again = PlaylistAdditionStore.store(at: directory.appendingPathComponent("shared.json"))
    let other = PlaylistAdditionStore.store(at: directory.appendingPathComponent("other.json"))
    XCTAssertTrue(shared === again)
    XCTAssertFalse(shared === other)

    PlaylistAdditionStore.deleteFile(at: directory.appendingPathComponent("shared.json"))

    let next = PlaylistAdditionStore.store(at: directory.appendingPathComponent("shared.json"))
    XCTAssertFalse(next === shared)
    try next.add(songIds: ["a"], to: first)
    XCTAssertEqual(next.additions.count, 1)
  }

  func testNoFileIsWrittenIfNothingChanges() throws {
    try store.strikeEverywhere(songId: "a")
    try store.discard(playlist: first)

    XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
  }

  func testFilesOfTwoAccountsDoNotMix() throws {
    // hashes no real account has, so nothing of the test bed app is touched
    let ana = AccountInfo(serverHash: UUID().uuidString, userHash: "ana", apiType: .subsonic)
    let other = AccountInfo(serverHash: UUID().uuidString, userHash: "ana", apiType: .subsonic)
    let anaURL = PlaylistAdditionStore.fileURL(for: ana)
    let otherURL = PlaylistAdditionStore.fileURL(for: other)
    defer {
      PlaylistAdditionStore.deleteFile(for: ana)
      PlaylistAdditionStore.deleteFile(for: other)
    }
    XCTAssertNotEqual(anaURL, otherURL)
    XCTAssertEqual(anaURL.deletingLastPathComponent().lastPathComponent, "PendingPlaylistAdditions")

    try PlaylistAdditionStore(fileURL: anaURL).add(songIds: ["a"], to: first)
    try PlaylistAdditionStore(fileURL: otherURL).add(songIds: ["b"], to: first)

    PlaylistAdditionStore.deleteFile(for: ana)

    XCTAssertFalse(FileManager.default.fileExists(atPath: anaURL.path))
    XCTAssertEqual(PlaylistAdditionStore(fileURL: otherURL).additions.map(\.songIds), [["b"]])
  }
}
