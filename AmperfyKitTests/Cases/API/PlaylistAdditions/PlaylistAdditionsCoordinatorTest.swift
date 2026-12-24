//
//  PlaylistAdditionsCoordinatorTest.swift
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
final class PlaylistAdditionsCoordinatorTest: XCTestCase {
  private struct GivenUp: Equatable {
    let playlistName: String
    let songCount: Int
    let error: PlaylistRemoteError
  }

  private let refused = PlaylistRemoteError.refused(code: 70, message: "not found")
  private let answeredError = PlaylistRemoteError.answeredError(code: 0, message: "error")
  private let wrongLogin = PlaylistRemoteError.answeredError(code: 40, message: "wrong login")

  private let settingsKeys = [
    PersistentStorage.UserDefaultsKey.SettingsUser.rawValue,
    PersistentStorage.UserDefaultsKey.SettingsAccount.rawValue,
  ]

  private var cdHelper: CoreDataHelper!
  private var library: LibraryStorage!
  private var account: Account!
  private var storage: PersistentStorage!
  private var savedSettings = [String: Data]()
  private var directory: URL!
  private var fileURL: URL!
  private var store: PlaylistAdditionStore!
  private var network: MOCK_SwitchableNetworkMonitor!
  private var remote: MOCK_PlaylistAdditionRemote!
  private var hasRemote = true
  private var uploadedDirectly = [[String]]()
  private var localSongsAtDirectUpload = [String]()
  private var givenUp = [GivenUp]()
  private var time = Date(timeIntervalSince1970: 1_800_000_000)
  private var coordinator: PlaylistAdditionsCoordinator!
  private var playlist: Playlist!
  private var songA: Song!
  private var songB: Song!
  private var songC: Song!

  /// "p1" has the song "3" here and on the server; the songs a, b and c are in no playlist of it.
  override func setUp() async throws {
    savedSettings = [:]
    for key in settingsKeys {
      savedSettings[key] = UserDefaults.standard.data(forKey: key)
    }
    cdHelper = CoreDataHelper()
    library = cdHelper.createSeededStorage()
    account = library.getAccount(info: TestAccountInfo.create2())
    storage = PersistentStorage(
      coreDataManager: MOCK_CoreDataManager(persistentContainer: cdHelper.persistentContainer)
    )
    storage.settings.user.isOfflineMode = false
    var credentials = LoginCredentials()
    credentials.username = "ana"
    storage.settings.accounts.updateSetting(account.info) { $0.loginCredentials = credentials }

    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    fileURL = directory.appendingPathComponent("additions.json")
    store = PlaylistAdditionStore(fileURL: fileURL)
    network = MOCK_SwitchableNetworkMonitor()
    remote = MOCK_PlaylistAdditionRemote()
    remote.songIds["p1"] = ["3"]
    hasRemote = true
    uploadedDirectly = []
    localSongsAtDirectUpload = []
    givenUp = []

    songA = try XCTUnwrap(library.getSong(for: account, id: "5"))
    songB = try XCTUnwrap(library.getSong(for: account, id: "10T"))
    songC = try XCTUnwrap(library.getSong(for: account, id: "acc2Song"))
    playlist = try makePlaylist(id: "p1", name: "First", songIds: ["3"])
    coordinator = makeCoordinator()
  }

  override func tearDown() async throws {
    coordinator.stop()
    await coordinator.idle()
    try? FileManager.default.removeItem(at: directory)
    for key in settingsKeys {
      UserDefaults.standard.set(savedSettings[key], forKey: key)
    }
  }

  // MARK: Helpers

  private func makeCoordinator() -> PlaylistAdditionsCoordinator {
    PlaylistAdditionsCoordinator(
      account: account,
      storage: storage,
      store: store,
      networkMonitor: network,
      notificationHandler: EventNotificationHandler(),
      remote: { [unowned self] in hasRemote ? remote : nil },
      uploadDirectly: { [unowned self] playlist, songs in
        uploadedDirectly.append(songs.map(\.id))
        localSongsAtDirectUpload = localIds(playlist)
      },
      onGivenUp: { [unowned self] name, count, error in
        givenUp.append(GivenUp(playlistName: name, songCount: count, error: error))
      },
      now: { [unowned self] in time }
    )
  }

  private func makePlaylist(id: String, name: String, songIds: [String] = []) throws -> Playlist {
    let playlist = library.createPlaylist(account: account)
    playlist.name = name
    playlist.id = id
    try playlist.append(playables: songIds.map {
      try XCTUnwrap(library.getSong(for: account, id: $0))
    })
    return playlist
  }

  private func localIds(_ playlist: Playlist) -> [String] {
    playlist.playables.map(\.id)
  }

  private func reference(_ playlist: Playlist) -> PlaylistReference {
    PlaylistReference(
      objectURI: playlist.managedObject.objectID.uriRepresentation(),
      serverId: playlist.id
    )
  }

  /// Starts the coordinator without a network, so that the drain of the start sends nothing.
  private func startWithoutNetwork() async {
    network.isConnectedToNetwork = false
    coordinator.start()
    await coordinator.idle()
  }

  private func addWithoutNetwork(_ song: Song, to playlist: Playlist) async throws {
    network.isConnectedToNetwork = false
    _ = try await coordinator.add(songs: [song], to: playlist)
    network.isConnectedToNetwork = true
  }

  /// The song a waits for the playlist, which is then deleted on the device behind the
  /// coordinator's back. The coordinator is started and the network is up afterwards.
  private func leaveEntryOfAGonePlaylist(_ playlist: Playlist) async throws {
    await startWithoutNetwork()
    try await addWithoutNetwork(songA, to: playlist)
    library.deletePlaylist(playlist)
    library.saveContext()
  }

  private func post(_ name: Notification.Name) {
    EventNotificationHandler().post(name: name, object: nil, userInfo: nil)
  }

  private func assertThrows(
    _ expected: PlaylistRemoteError,
    _ body: () async throws -> (),
    line: UInt = #line
  ) async {
    do {
      try await body()
      XCTFail("nothing was thrown", line: line)
    } catch {
      XCTAssertEqual(error as? PlaylistRemoteError, expected, line: line)
    }
  }

  // MARK: Adding

  func testAddWithoutNetworkWaits() async throws {
    network.isConnectedToNetwork = false

    let result = try await coordinator.add(songs: [songA, songB], to: playlist)

    XCTAssertEqual(result, .waiting)
    XCTAssertEqual(localIds(playlist), ["3", "5", "10T"])
    XCTAssertEqual(store.additions.map(\.songIds), [["5", "10T"]])
    XCTAssertEqual(store.additions.first?.playlist, reference(playlist))
    XCTAssertEqual(remote.calls, [])
  }

  func testAddInOfflineModeWaits() async throws {
    storage.settings.user.isOfflineMode = true

    let result = try await coordinator.add(songs: [songA, songB], to: playlist)

    XCTAssertEqual(result, .waiting)
    XCTAssertEqual(localIds(playlist), ["3", "5", "10T"])
    XCTAssertEqual(store.additions.map(\.songIds), [["5", "10T"]])
    XCTAssertEqual(remote.calls, [])
  }

  func testAddUploads() async throws {
    let result = try await coordinator.add(songs: [songA, songB], to: playlist)

    XCTAssertEqual(result, .uploaded)
    XCTAssertEqual(store.additions, [])
    XCTAssertEqual(remote.songIds["p1"], ["3", "5", "10T"])
    XCTAssertEqual(remote.calls, [.add(playlistId: "p1", songIds: ["5", "10T"])])
    XCTAssertEqual(localIds(playlist), ["3", "5", "10T"])
  }

  func testAddThatCannotBeRecordedChangesNothing() async throws {
    // a file where the store's folder should be: nothing can be written
    try Data().write(to: directory)

    do {
      _ = try await coordinator.add(songs: [songA], to: playlist)
      XCTFail("nothing was thrown")
    } catch {}

    XCTAssertEqual(localIds(playlist), ["3"])
    XCTAssertEqual(remote.calls, [])
  }

  func testAddWithNoAnswerWaitsAsSent() async throws {
    remote.answer = { _ in .error(.noAnswer) }

    let result = try await coordinator.add(songs: [songA, songB], to: playlist)

    XCTAssertEqual(result, .waiting)
    XCTAssertEqual(store.additions.count, 1)
    XCTAssertEqual(store.additions.first?.songIds, ["5", "10T"])
    XCTAssertEqual(store.additions.first?.sentSongIds, ["5", "10T"])
    XCTAssertEqual(localIds(playlist), ["3", "5", "10T"])
  }

  func testAddAnsweredWithAWrongLoginWaits() async throws {
    remote.answer = { [wrongLogin] _ in .error(wrongLogin) }

    let result = try await coordinator.add(songs: [songA], to: playlist)

    XCTAssertEqual(result, .waiting)
    let entry = try XCTUnwrap(store.additions.first)
    XCTAssertNil(entry.sentSongIds)
    XCTAssertEqual(entry.answeredErrors, 0)
  }

  func testAddRefusedThrowsAndTakesTheSongsBack() async throws {
    remote.answer = { [refused] _ in .error(refused) }

    // "3" is in the playlist already: only its last occurrence goes
    let song3 = try XCTUnwrap(library.getSong(for: account, id: "3"))
    await assertThrows(refused) {
      _ = try await self.coordinator.add(songs: [self.songA, song3, self.songA], to: self.playlist)
    }

    XCTAssertEqual(store.additions, [])
    XCTAssertEqual(localIds(playlist), ["3"])
    XCTAssertEqual(givenUp, [])
  }

  func testAddThrowsWhenADrainMetTheRefusal() async throws {
    await startWithoutNetwork()
    let other = try makePlaylist(id: "p2", name: "Second")
    _ = try await coordinator.add(songs: [songC], to: other)
    network.isConnectedToNetwork = true
    let gate = remote.hold { $0.isAdd }
    remote.answer = { [refused] in
      if case .add(playlistId: "p1", _) = $0 { .error(refused) } else { .ok }
    }

    // The drain holds the turn, so it is the drain that sends what the addition writes. The gate
    // opens when the addition starts to wait: until then it keeps the main actor.
    post(.networkStatusChanged)
    await gate.waitUntilReached()
    Task { gate.open() }
    await assertThrows(refused) {
      _ = try await self.coordinator.add(songs: [self.songA], to: self.playlist)
    }

    XCTAssertEqual(remote.addCalls.count, 2)
    XCTAssertEqual(localIds(playlist), ["3"])
    XCTAssertEqual(givenUp, [])
  }

  func testASongAddedTwiceIsSentTwice() async throws {
    let result = try await coordinator.add(songs: [songA, songA], to: playlist)

    XCTAssertEqual(result, .uploaded)
    XCTAssertEqual(remote.songIds["p1"], ["3", "5", "5"])
  }

  func testASuccessfulAddSendsWhatElseWaits() async throws {
    let other = try makePlaylist(id: "p2", name: "Second")
    network.isConnectedToNetwork = false
    _ = try await coordinator.add(songs: [songC], to: other)
    network.isConnectedToNetwork = true

    _ = try await coordinator.add(songs: [songA], to: playlist)
    await coordinator.idle()

    XCTAssertEqual(remote.songIds["p2"], ["acc2Song"])
    XCTAssertEqual(store.additions, [])
  }

  // MARK: Draining

  func testStartSendsWhatTheLastRunLeft() async throws {
    try store.add(songIds: ["5", "10T"], to: reference(playlist))
    await coordinator.drain()
    XCTAssertEqual(remote.calls, [], "nothing is sent before the start")

    coordinator.start()
    await coordinator.idle()

    XCTAssertEqual(remote.songIds["p1"], ["3", "5", "10T"])
    XCTAssertEqual(store.additions, [])
  }

  func testDrainsWhenTheNetworkReturns() async throws {
    await startWithoutNetwork()
    _ = try await coordinator.add(songs: [songA], to: playlist)
    _ = try await coordinator.add(songs: [songB], to: playlist)

    network.isConnectedToNetwork = true
    post(.networkStatusChanged)
    await coordinator.idle()

    XCTAssertEqual(remote.calls, [
      .add(playlistId: "p1", songIds: ["5"]),
      .add(playlistId: "p1", songIds: ["10T"]),
    ])
    XCTAssertEqual(store.additions, [])
  }

  func testDrainsWhenOfflineModeEnds() async throws {
    storage.settings.user.isOfflineMode = true
    coordinator.start()
    _ = try await coordinator.add(songs: [songA], to: playlist)

    storage.settings.user.isOfflineMode = false
    post(.offlineModeChanged)
    await coordinator.idle()

    XCTAssertEqual(remote.songIds["p1"], ["3", "5"])
  }

  func testNothingIsSentAfterStop() async throws {
    await startWithoutNetwork()
    _ = try await coordinator.add(songs: [songA], to: playlist)
    coordinator.stop()

    network.isConnectedToNetwork = true
    post(.networkStatusChanged)
    post(.offlineModeChanged)
    await coordinator.idle()

    XCTAssertEqual(remote.calls, [])
    XCTAssertEqual(store.additions.count, 1)
  }

  /// Also a run that an addition began, here without any start, ends with the stop.
  func testStopEndsARunThatIsUnderWay() async throws {
    let second = try makePlaylist(id: "p2", name: "Second")
    let third = try makePlaylist(id: "p3", name: "Third")
    network.isConnectedToNetwork = false
    _ = try await coordinator.add(songs: [songC], to: second)
    _ = try await coordinator.add(songs: [songC], to: third)
    network.isConnectedToNetwork = true
    let gate = remote.hold { $0 == .add(playlistId: "p2", songIds: ["acc2Song"]) }

    let result = try await coordinator.add(songs: [songA], to: playlist)
    XCTAssertEqual(result, .uploaded)
    await gate.waitUntilReached()
    coordinator.stop()
    gate.open()
    await coordinator.idle()

    XCTAssertEqual(remote.addCalls, [
      .add(playlistId: "p1", songIds: ["5"]),
      .add(playlistId: "p2", songIds: ["acc2Song"]),
    ])
    XCTAssertEqual(store.additions.map(\.playlist.serverId), ["p3"])

    let resultAfterStop = try await coordinator.add(songs: [songB], to: playlist)
    await coordinator.idle()

    XCTAssertEqual(resultAfterStop, .waiting)
    XCTAssertEqual(localIds(playlist), ["3", "5", "10T"])
    XCTAssertEqual(store.additions.map(\.songIds), [["acc2Song"], ["10T"]])
    XCTAssertEqual(remote.addCalls.count, 2)
  }

  /// What a sign-out does: it does not wait for the request.
  func testDeletingTheRecordWhileARequestIsUnderWay() async throws {
    let other = try makePlaylist(id: "p2", name: "Second")
    await startWithoutNetwork()
    _ = try await coordinator.add(songs: [songA], to: playlist)
    _ = try await coordinator.add(songs: [songC], to: other)
    network.isConnectedToNetwork = true
    let gate = remote.hold { $0.isAdd }
    post(.networkStatusChanged)
    await gate.waitUntilReached()

    coordinator.stop()
    PlaylistAdditionStore.deleteFile(at: fileURL)
    gate.open()
    await coordinator.idle()

    XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    XCTAssertEqual(store.additions, [])
    XCTAssertEqual(remote.calls, [.add(playlistId: "p1", songIds: ["5"])])
  }

  func testDeletingTheRecordWhileANamesakeIsLookedForCreatesNothing() async throws {
    let new = try makePlaylist(id: "", name: "New")
    await startWithoutNetwork()
    _ = try await coordinator.add(songs: [songA], to: new)
    let objectURI = reference(new).objectURI
    try store.setCreation(PlaylistCreation(objectURI: objectURI, name: "New"), for: objectURI)
    network.isConnectedToNetwork = true
    let gate = remote.hold { $0 == .playlists }
    post(.networkStatusChanged)
    await gate.waitUntilReached()

    coordinator.stop()
    PlaylistAdditionStore.deleteFile(at: fileURL)
    gate.open()
    await coordinator.idle()

    XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    XCTAssertEqual(store.creations, [])
    XCTAssertEqual(remote.calls, [.playlists])
  }

  func testNoAnswerEndsTheRun() async throws {
    let other = try makePlaylist(id: "p2", name: "Second")
    await startWithoutNetwork()
    _ = try await coordinator.add(songs: [songA], to: playlist)
    _ = try await coordinator.add(songs: [songC], to: other)
    network.isConnectedToNetwork = true
    remote.answer = { _ in .error(.noAnswer) }

    await coordinator.drain()

    XCTAssertEqual(remote.calls, [.add(playlistId: "p1", songIds: ["5"])])
    XCTAssertEqual(store.additions.count, 2)
  }

  func testOneStuckPlaylistDoesNotHoldTheOthers() async throws {
    let other = try makePlaylist(id: "p2", name: "Second")
    await startWithoutNetwork()
    _ = try await coordinator.add(songs: [songA], to: playlist)
    _ = try await coordinator.add(songs: [songB], to: playlist)
    _ = try await coordinator.add(songs: [songC], to: other)
    network.isConnectedToNetwork = true
    remote.answer = { [answeredError] in
      if case .add(playlistId: "p1", _) = $0 { .error(answeredError) } else { .ok }
    }

    await coordinator.drain()

    XCTAssertEqual(remote.calls, [
      .add(playlistId: "p1", songIds: ["5"]),
      .add(playlistId: "p2", songIds: ["acc2Song"]),
    ])
    XCTAssertEqual(store.additions.map(\.songIds), [["5"], ["10T"]])
  }

  func testFiveAnsweredErrorsGiveUp() async throws {
    await startWithoutNetwork()
    _ = try await coordinator.add(songs: [songA, songB], to: playlist)
    network.isConnectedToNetwork = true
    remote.answer = { [answeredError] _ in .error(answeredError) }

    for count in 1 ... 4 {
      await coordinator.drain()
      XCTAssertEqual(store.additions.first?.answeredErrors, count)
      XCTAssertNil(store.additions.first?.sentSongIds)
      time += 3600
    }
    XCTAssertEqual(givenUp, [])

    await coordinator.drain()

    XCTAssertEqual(store.additions, [])
    XCTAssertEqual(
      givenUp,
      [GivenUp(playlistName: "First", songCount: 2, error: answeredError)]
    )
    XCTAssertEqual(remote.addCalls.count, 5)
  }

  func testFiveAnsweredErrorsWithinAnHourDoNotGiveUp() async throws {
    await startWithoutNetwork()
    _ = try await coordinator.add(songs: [songA], to: playlist)
    network.isConnectedToNetwork = true
    remote.answer = { [answeredError] _ in .error(answeredError) }

    for _ in 1 ... 5 {
      await coordinator.drain()
      time += 60
    }

    XCTAssertEqual(remote.addCalls.count, 5)
    XCTAssertEqual(store.additions.first?.answeredErrors, 1)
    XCTAssertEqual(givenUp, [])
  }

  func testARefusalInADrainIsReported() async throws {
    await startWithoutNetwork()
    _ = try await coordinator.add(songs: [songA], to: playlist)
    network.isConnectedToNetwork = true
    remote.answer = { [refused] _ in .error(refused) }

    await coordinator.drain()

    XCTAssertEqual(store.additions, [])
    XCTAssertEqual(givenUp, [GivenUp(playlistName: "First", songCount: 1, error: refused)])
  }

  // MARK: Sent without an answer

  func testSentAndArrivedIsNotSentAgain() async throws {
    remote.answer = { _ in .lost }
    let result = try await coordinator.add(songs: [songA, songB], to: playlist)
    XCTAssertEqual(result, .waiting)
    XCTAssertEqual(remote.songIds["p1"], ["3", "5", "10T"])
    remote.answer = { _ in .ok }

    coordinator.start()
    await coordinator.idle()

    XCTAssertEqual(remote.addCalls.count, 1, "only the first one, whose answer was lost")
    XCTAssertEqual(remote.songIds["p1"], ["3", "5", "10T"])
    XCTAssertEqual(store.additions, [])
  }

  func testSentAndNotArrivedIsSentOnce() async throws {
    let entry = try XCTUnwrap(store.add(songIds: ["5", "10T"], to: reference(playlist)).first)
    try store.markSent(entry.id)

    coordinator.start()
    await coordinator.idle()

    XCTAssertEqual(remote.calls, [
      .songIds(playlistId: "p1"),
      .add(playlistId: "p1", songIds: ["5", "10T"]),
    ])
    XCTAssertEqual(remote.songIds["p1"], ["3", "5", "10T"])
    XCTAssertEqual(store.additions, [])
  }

  /// An error in answer to the question whether the songs arrived says nothing about them.
  func testAnErrorWhileCheckingKeepsTheDoubt() async throws {
    remote.answer = { _ in .lost }
    _ = try await coordinator.add(songs: [songA], to: playlist)
    await startWithoutNetwork()
    network.isConnectedToNetwork = true
    remote.answer = { [wrongLogin] _ in .error(wrongLogin) }

    await coordinator.drain()
    XCTAssertEqual(store.additions.first?.sentSongIds, ["5"])

    remote.answer = { _ in .ok }
    await coordinator.drain()
    XCTAssertEqual(remote.songIds["p1"], ["3", "5"])
    XCTAssertEqual(store.additions, [])
  }

  func testStruckAfterSendingIsRemovedOnTheServer() async throws {
    remote.answer = { _ in .lost }
    _ = try await coordinator.add(songs: [songA, songB], to: playlist)
    remote.answer = { _ in .ok }
    XCTAssertTrue(coordinator.songWillBeRemoved(at: 2, from: playlist))
    playlist.remove(at: 2)

    coordinator.start()
    await coordinator.idle()

    XCTAssertEqual(remote.calls.filter(\.isRemove), [.remove(playlistId: "p1", indices: [2])])
    XCTAssertEqual(remote.addCalls.count, 1)
    XCTAssertEqual(remote.songIds["p1"], ["3", "5"])
    XCTAssertEqual(store.additions, [])
  }

  /// The entry arrived for certain, so the rest of it must not be sent again.
  func testALostAnswerToTheRemovalSendsNothingAgain() async throws {
    remote.answer = { _ in .lost }
    _ = try await coordinator.add(songs: [songA, songB], to: playlist)
    XCTAssertTrue(coordinator.songWillBeRemoved(at: 2, from: playlist))
    playlist.remove(at: 2)
    await startWithoutNetwork()
    network.isConnectedToNetwork = true
    remote.answer = { $0.isRemove ? .lost : .ok }

    await coordinator.drain()
    XCTAssertEqual(store.additions.count, 1)
    await coordinator.drain()

    XCTAssertEqual(remote.addCalls.count, 1)
    XCTAssertEqual(remote.songIds["p1"], ["3", "5"])
    XCTAssertEqual(store.additions, [])
  }

  /// The same after a restart, when only the record is left to tell what happened.
  func testALostAnswerToTheRemovalSendsNothingAgainAfterARestart() async throws {
    remote.answer = { _ in .lost }
    _ = try await coordinator.add(songs: [songA, songB], to: playlist)
    XCTAssertTrue(coordinator.songWillBeRemoved(at: 2, from: playlist))
    playlist.remove(at: 2)
    await startWithoutNetwork()
    network.isConnectedToNetwork = true
    remote.answer = { $0.isRemove ? .lost : .ok }
    await coordinator.drain()
    XCTAssertEqual(remote.songIds["p1"], ["3", "5"])
    XCTAssertEqual(store.additions.count, 1)

    coordinator.stop()
    coordinator = makeCoordinator()
    coordinator.start()
    await coordinator.idle()

    XCTAssertEqual(remote.addCalls.count, 1)
    XCTAssertEqual(remote.songIds["p1"], ["3", "5"])
    XCTAssertEqual(store.additions, [])
  }

  func testATrashedSongOfAnEntryInDoubtSendsNothingAgain() async throws {
    remote.answer = { _ in .lost }
    _ = try await coordinator.add(songs: [songA, songB], to: playlist)
    remote.answer = { _ in .ok }

    // the server hides a trashed song in its playlists
    remote.songIds["p1"] = ["3", "10T"]
    coordinator.songWasRemovedFromServer(id: "5")
    coordinator.start()
    await coordinator.idle()

    XCTAssertEqual(remote.addCalls.count, 1)
    XCTAssertEqual(remote.calls.filter(\.isRemove), [])
    XCTAssertEqual(remote.songIds["p1"], ["3", "10T"])
    XCTAssertEqual(store.additions, [])
  }

  /// The list that was asked for may be older or newer than the removal: it is asked for again.
  func testATrashedSongWhileCheckingTheListIsLookedAtAgain() async throws {
    remote.answer = { _ in .lost }
    _ = try await coordinator.add(songs: [songA, songB], to: playlist)
    remote.answer = { _ in .ok }
    let gate = remote.hold { $0 == .songIds(playlistId: "p1") }

    coordinator.start()
    await gate.waitUntilReached()
    remote.songIds["p1"] = ["3", "10T"]
    coordinator.songWasRemovedFromServer(id: "5")
    gate.open()
    await coordinator.idle()

    XCTAssertEqual(remote.addCalls.count, 1)
    XCTAssertEqual(remote.calls.filter(\.isRemove), [])
    XCTAssertEqual(remote.songIds["p1"], ["3", "10T"])
    XCTAssertEqual(store.additions, [])
  }

  func testStruckWhileBeingSentIsRemovedOnTheServer() async throws {
    let gate = remote.hold { $0.isAdd }
    let adding = Task { try await self.coordinator.add(
      songs: [self.songA, self.songB, self.songA],
      to: self.playlist
    ) }
    await gate.waitUntilReached()
    XCTAssertTrue(coordinator.songWillBeRemoved(at: 3, from: playlist))
    playlist.remove(at: 3)
    gate.open()

    let result = try await adding.value

    XCTAssertEqual(result, .uploaded)
    XCTAssertEqual(remote.calls.filter(\.isRemove), [.remove(playlistId: "p1", indices: [3])])
    XCTAssertEqual(remote.songIds["p1"], ["3", "5", "10T"])
    XCTAssertEqual(store.additions, [])
  }

  // MARK: Removing

  func testAStruckWaitingSongIsNotSent() async throws {
    await startWithoutNetwork()
    _ = try await coordinator.add(songs: [songA, songB], to: playlist)

    XCTAssertTrue(coordinator.songWillBeRemoved(at: 2, from: playlist))
    playlist.remove(at: 2)
    network.isConnectedToNetwork = true
    await coordinator.drain()

    XCTAssertEqual(remote.calls, [.add(playlistId: "p1", songIds: ["5"])])
    XCTAssertEqual(remote.songIds["p1"], ["3", "5"])
  }

  func testRemovingASongThatIsNotWaiting() async throws {
    network.isConnectedToNetwork = false
    _ = try await coordinator.add(songs: [songA], to: playlist)
    let before = store.additions
    XCTAssertEqual(before.count, 1)

    XCTAssertFalse(coordinator.songWillBeRemoved(at: 0, from: playlist))
    XCTAssertFalse(coordinator.songWillBeRemoved(at: 99, from: playlist))

    XCTAssertEqual(store.additions, before)
  }

  func testATrashedSongLeavesEveryEntry() async throws {
    let other = try makePlaylist(id: "p2", name: "Second")
    network.isConnectedToNetwork = false
    _ = try await coordinator.add(songs: [songA, songB, songA], to: playlist)
    _ = try await coordinator.add(songs: [songC, songA], to: other)

    coordinator.songWasRemovedFromServer(id: "5")

    XCTAssertEqual(store.additions.map(\.songIds), [["10T"], ["acc2Song"]])
  }

  func testADeletedPlaylistLosesItsEntries() async throws {
    let other = try makePlaylist(id: "p2", name: "Second")
    network.isConnectedToNetwork = false
    _ = try await coordinator.add(songs: [songA], to: playlist)
    _ = try await coordinator.add(songs: [songC], to: other)

    coordinator.playlistWasDeleted(serverId: "")
    XCTAssertEqual(store.additions.count, 2)
    coordinator.playlistWasDeleted(serverId: "p1")

    XCTAssertEqual(store.additions.map(\.songIds), [["acc2Song"]])
  }

  // MARK: Downloads and uploads

  func testDownloadIsSkippedWhileAnEntryWaits() async throws {
    await startWithoutNetwork()
    _ = try await coordinator.add(songs: [songA], to: playlist)

    try await coordinator.download(playlist) { self.remote.note("download") }
    XCTAssertEqual(remote.calls, [])

    network.isConnectedToNetwork = true
    try await coordinator.download(playlist) { self.remote.note("download") }
    XCTAssertEqual(remote.calls, [.add(playlistId: "p1", songIds: ["5"]), .other("download")])
  }

  func testSongsAddedDuringADownloadSurvive() async throws {
    let gate = MOCK_Gate()
    let downloading = Task {
      try await self.coordinator.download(self.playlist) {
        await gate.pass()
        // what a download does: the local list becomes the server's
        self.playlist.removeAllItems()
        self.playlist.append(playable: self.library.getSong(for: self.account, id: "3")!)
      }
    }
    await gate.waitUntilReached()
    network.isConnectedToNetwork = false
    let result = try await coordinator.add(songs: [songA, songB], to: playlist)
    XCTAssertEqual(result, .waiting)
    gate.open()
    try await downloading.value

    XCTAssertEqual(localIds(playlist), ["3", "5", "10T"])
    XCTAssertEqual(store.additions.map(\.songIds), [["5", "10T"]])
  }

  func testSongsAddedDuringADownloadAreNotAppendedTwice() async throws {
    let gate = MOCK_Gate()
    let downloading = Task {
      try await self.coordinator.download(self.playlist) { await gate.pass() }
    }
    await gate.waitUntilReached()
    network.isConnectedToNetwork = false
    _ = try await coordinator.add(songs: [songA], to: playlist)
    gate.open()
    try await downloading.value

    XCTAssertEqual(localIds(playlist), ["3", "5"])
  }

  func testUploadRunsAfterTheEntries() async throws {
    await startWithoutNetwork()
    _ = try await coordinator.add(songs: [songA], to: playlist)
    network.isConnectedToNetwork = true

    try await coordinator.upload(playlist) { self.remote.note("upload") }

    XCTAssertEqual(remote.calls, [.add(playlistId: "p1", songIds: ["5"]), .other("upload")])
  }

  func testUploadWithAnEntryLeft() async throws {
    await startWithoutNetwork()
    _ = try await coordinator.add(songs: [songA], to: playlist)

    try await coordinator.upload(playlist) { XCTFail("ran without a network") }

    network.isConnectedToNetwork = true
    storage.settings.user.isOfflineMode = true
    try await coordinator.upload(playlist) { XCTFail("ran in offline mode") }

    storage.settings.user.isOfflineMode = false
    remote.answer = { _ in .error(.noAnswer) }
    do {
      try await coordinator.upload(playlist) { XCTFail("ran with an entry left") }
      XCTFail("nothing was thrown")
    } catch {
      XCTAssertEqual(error as? PlaylistAdditionsError, .additionsWaiting)
    }
  }

  func testOneThingAtATime() async throws {
    let gate = MOCK_Gate()
    let first = Task {
      try await self.coordinator.upload(self.playlist) {
        self.remote.note("first begins")
        await gate.pass()
        self.remote.note("first ends")
      }
    }
    await gate.waitUntilReached()
    // opens when the download starts to wait: until then it keeps the main actor
    Task { gate.open() }
    try await coordinator.download(playlist) { self.remote.note("second") }
    try await first.value

    XCTAssertEqual(
      remote.calls,
      [.other("first begins"), .other("first ends"), .other("second")]
    )
  }

  // MARK: Playlists the server does not know, or no longer

  func testAPlaylistMadeOnTheDeviceGetsItsId() async throws {
    let new = try makePlaylist(id: "", name: "New")
    remote.createdId = "p9"

    let result = try await coordinator.add(songs: [songA, songB], to: new)

    XCTAssertEqual(result, .uploaded)
    XCTAssertEqual(new.id, "p9")
    XCTAssertEqual(localIds(new), ["5", "10T"])
    XCTAssertEqual(remote.songIds["p9"], ["5", "10T"])
    XCTAssertEqual(remote.calls, [
      .create(name: "New"),
      .add(playlistId: "p9", songIds: ["5", "10T"]),
    ])
    XCTAssertEqual(store.creations, [])
  }

  func testACreationWithoutAnswerAdoptsTheEmptyNamesake() async throws {
    let new = try makePlaylist(id: "", name: "New")
    remote.createdId = "p9"
    remote.answer = { _ in .lost }
    let result = try await coordinator.add(songs: [songA], to: new)
    XCTAssertEqual(result, .waiting)
    XCTAssertEqual(new.id, "")
    XCTAssertEqual(store.creations.map(\.name), ["New"])

    // a sync of the list of playlists brought the server's one to the device meanwhile
    _ = try makePlaylist(id: "p9", name: "New")
    remote.playlistInfos = [
      RemotePlaylistInfo(id: "p7", name: "Else", songCount: 0, owner: "ana"),
      RemotePlaylistInfo(id: "p8", name: "New", songCount: 0, owner: "someone"),
      RemotePlaylistInfo(id: "p9", name: "New", songCount: 0, owner: "ana"),
    ]
    remote.answer = { _ in .ok }
    coordinator.start()
    await coordinator.idle()

    XCTAssertEqual(remote.calls.filter(\.isCreate).count, 1)
    XCTAssertEqual(new.id, "p9")
    XCTAssertEqual(remote.songIds["p9"], ["5"])
    XCTAssertEqual(localIds(new), ["5"])
    let carriers = library.getPlaylists(for: account).filter { $0.id == "p9" }
    XCTAssertEqual(carriers.map(\.managedObject), [new.managedObject])
    XCTAssertEqual(store.creations, [])
    XCTAssertEqual(store.additions, [])
  }

  func testANamesakeWithSongsIsNotAdopted() async throws {
    let new = try makePlaylist(id: "", name: "New")
    remote.answer = { _ in .error(.noAnswer) }
    _ = try await coordinator.add(songs: [songA], to: new)
    remote.playlistInfos = [
      RemotePlaylistInfo(id: "p8", name: "New", songCount: 3, owner: "ana"),
    ]
    remote.createdId = "p9"
    remote.answer = { _ in .ok }

    coordinator.start()
    await coordinator.idle()

    XCTAssertEqual(new.id, "p9")
    XCTAssertEqual(remote.calls.filter(\.isCreate).count, 2)
    XCTAssertEqual(remote.songIds["p9"], ["5"])
    XCTAssertNil(remote.songIds["p8"])
  }

  func testAServerThatReturnsNoIdIsAskedForItsPlaylists() async throws {
    let new = try makePlaylist(id: "", name: "New")
    remote.createdId = nil
    remote.playlistInfos = [
      RemotePlaylistInfo(id: "p9", name: "New", songCount: 0, owner: nil),
    ]

    let result = try await coordinator.add(songs: [songA], to: new)

    XCTAssertEqual(result, .uploaded)
    XCTAssertEqual(new.id, "p9")
    XCTAssertEqual(remote.songIds["p9"], ["5"])
    XCTAssertEqual(store.creations, [])
  }

  func testAnAnsweredCreationClearsTheMarker() async throws {
    let new = try makePlaylist(id: "", name: "New")
    remote.answer = { [answeredError] _ in .error(answeredError) }

    let result = try await coordinator.add(songs: [songA], to: new)

    XCTAssertEqual(result, .waiting)
    XCTAssertEqual(store.creations, [])
    XCTAssertEqual(store.additions.first?.answeredErrors, 1)
  }

  func testAPlaylistOfANewSyncIsFoundByItsServerId() async throws {
    await startWithoutNetwork()
    _ = try await coordinator.add(songs: [songA], to: playlist)
    _ = try await coordinator.add(songs: [songB], to: playlist)
    library.deletePlaylist(playlist)
    library.saveContext()
    let synced = try makePlaylist(id: "p1", name: "First", songIds: ["3"])
    network.isConnectedToNetwork = true
    remote.answer = { [answeredError] _ in .error(answeredError) }

    await coordinator.drain()
    XCTAssertEqual(
      store.additions.map(\.playlist),
      [reference(synced), reference(synced)]
    )

    remote.answer = { _ in .ok }
    await coordinator.drain()
    XCTAssertEqual(remote.songIds["p1"], ["3", "5", "10T"])
  }

  func testAPlaylistGoneFromTheServerTooLosesItsEntries() async throws {
    try await leaveEntryOfAGonePlaylist(playlist)

    await coordinator.drain()

    XCTAssertEqual(store.additions, [])
    XCTAssertEqual(remote.calls, [.playlists])
  }

  /// A full sync that failed or was skipped did not bring the playlists back.
  func testAPlaylistOnlyMissingOnTheDeviceKeepsItsEntries() async throws {
    try await leaveEntryOfAGonePlaylist(playlist)
    remote.playlistInfos = [
      RemotePlaylistInfo(id: "p1", name: "First", songCount: 1, owner: "ana"),
    ]

    await coordinator.drain()

    XCTAssertEqual(store.additions.map(\.songIds), [["5"]])
    XCTAssertEqual(remote.calls, [.playlists])
  }

  func testAnUnreadableListOfPlaylistsKeepsTheEntries() async throws {
    try await leaveEntryOfAGonePlaylist(playlist)
    let other = try makePlaylist(id: "p2", name: "Second")
    try await addWithoutNetwork(songC, to: other)

    for error in [PlaylistRemoteError.noAnswer, answeredError, refused] {
      remote.answer = { $0 == .playlists ? .error(error) : .ok }
      await coordinator.drain()

      let entry = try XCTUnwrap(store.additions.first)
      XCTAssertEqual(entry.songIds, ["5"])
      XCTAssertEqual(entry.answeredErrors, 0)
      XCTAssertNil(entry.lastAnsweredErrorAt)
    }
    XCTAssertEqual(givenUp, [])
    XCTAssertEqual(store.additions.count, 1)
    XCTAssertEqual(remote.songIds["p2"], ["acc2Song"], "the other playlist is not held up")
  }

  func testAGonePlaylistTheServerNeverHadLosesItsEntries() async throws {
    try await leaveEntryOfAGonePlaylist(makePlaylist(id: "", name: "New"))

    await coordinator.drain()

    XCTAssertEqual(store.additions, [])
    XCTAssertEqual(remote.calls, [])
  }

  func testTheListOfPlaylistsIsAskedForOnceInARun() async throws {
    try await leaveEntryOfAGonePlaylist(playlist)
    try await leaveEntryOfAGonePlaylist(makePlaylist(id: "p2", name: "Second"))
    try await leaveEntryOfAGonePlaylist(makePlaylist(id: "p3", name: "Third"))
    remote.playlistInfos = [
      RemotePlaylistInfo(id: "p2", name: "Second", songCount: 0, owner: nil),
    ]

    await coordinator.drain()

    XCTAssertEqual(remote.calls, [.playlists])
    XCTAssertEqual(store.additions.map(\.playlist.serverId), ["p2"])

    remote.answer = { _ in .error(.noAnswer) }
    try await leaveEntryOfAGonePlaylist(makePlaylist(id: "p4", name: "Fourth"))
    await coordinator.drain()

    XCTAssertEqual(remote.calls, [.playlists, .playlists])
    XCTAssertEqual(store.additions.count, 2)
  }

  func testNothingIsDiscardedIfStoppedWhileTheListIsAskedFor() async throws {
    try await leaveEntryOfAGonePlaylist(playlist)
    let gate = remote.hold { $0 == .playlists }
    post(.networkStatusChanged)
    await gate.waitUntilReached()

    coordinator.stop()
    gate.open()
    await coordinator.idle()

    XCTAssertEqual(store.additions.count, 1)
  }

  /// After a full sync the old manager's coordinator may still wait for an answer.
  func testALateAnswerAtTheOldCoordinatorBringsNothingBack() async throws {
    let sharedURL = directory.appendingPathComponent("shared.json")
    store = PlaylistAdditionStore.store(at: sharedURL)
    coordinator = makeCoordinator()
    await startWithoutNetwork()
    _ = try await coordinator.add(songs: [songA], to: playlist)
    _ = try await coordinator.add(songs: [songB], to: playlist)
    network.isConnectedToNetwork = true
    let gate = remote.hold { $0.isAdd }
    post(.networkStatusChanged)
    await gate.waitUntilReached()
    coordinator.stop()
    // the server has the songs, only the answer is late
    remote.songIds["p1"] = ["3", "5"]

    let old = coordinator!
    store = PlaylistAdditionStore.store(at: sharedURL)
    coordinator = makeCoordinator()
    coordinator.start()
    await coordinator.idle()
    XCTAssertEqual(store.additions, [])
    XCTAssertEqual(remote.songIds["p1"], ["3", "5", "10T"])

    gate.open()
    await old.idle()

    XCTAssertEqual(PlaylistAdditionStore(fileURL: sharedURL).additions, [])
    XCTAssertEqual(remote.addCalls, [
      .add(playlistId: "p1", songIds: ["5"]),
      .add(playlistId: "p1", songIds: ["10T"]),
    ])
  }

  // MARK: No remote

  func testOnlyAnAccountWithARemoteCanKeepAdditions() {
    XCTAssertTrue(coordinator.canKeepAdditions)

    hasRemote = false

    XCTAssertFalse(coordinator.canKeepAdditions)
  }

  func testNoRemoteMeansTodaysBehaviour() async throws {
    hasRemote = false

    let result = try await coordinator.add(songs: [songA], to: playlist)

    XCTAssertEqual(result, .uploaded)
    XCTAssertEqual(uploadedDirectly, [["5"]])
    XCTAssertEqual(localSongsAtDirectUpload, ["3"], "the upload comes before the append")
    XCTAssertEqual(localIds(playlist), ["3", "5"])
    XCTAssertEqual(store.additions, [])

    try await coordinator.download(playlist) { self.remote.note("download") }
    try await coordinator.upload(playlist) { self.remote.note("upload") }
    XCTAssertEqual(remote.calls, [.other("download"), .other("upload")])
  }
}
