//
//  SubsonicChangedAlbumsTest.swift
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
import CoreData
import XCTest

/// Songs added on the server to an album that the app already knows.
@MainActor
final class SubsonicChangedAlbumsTest: XCTestCase {
  private var library: LibraryStorage!
  private var account: Account!
  private var syncer: SubsonicLibrarySyncer!
  private var context: NSManagedObjectContext!
  private var networkMonitor: MOCK_SwitchableNetworkMonitor!

  override func setUp() async throws {
    let cdHelper = CoreDataHelper()
    library = cdHelper.createSeededStorage()
    context = cdHelper.persistentContainer.viewContext
    account = library.getAccount(info: AccountInfo(
      serverHash: "changed", userHash: "albums", apiType: .subsonic
    ))
    let storage = PersistentStorage(
      coreDataManager: MOCK_CoreDataManager(persistentContainer: cdHelper.persistentContainer)
    )
    let eventLogger = EventLogger(storage: storage)
    let api = SubsonicServerApi(
      performanceMonitor: MOCK_PerformanceMonitor(),
      eventLogger: eventLogger,
      settings: storage.settings,
      sessionConfiguration: StubURLProtocol.configuration()
    )
    api.provideCredentials(credentials: LoginCredentials(
      serverUrl: "https://music.example/music",
      username: "ana",
      password: "secret",
      backendApi: .subsonic
    ))
    library.saveContext()
    networkMonitor = MOCK_SwitchableNetworkMonitor()
    syncer = SubsonicLibrarySyncer(
      subsonicServerApi: api,
      account: account,
      networkMonitor: networkMonitor,
      performanceMonitor: MOCK_PerformanceMonitor(),
      storage: storage,
      eventLogger: eventLogger
    )
  }

  override func tearDown() async throws {
    StubURLProtocol.reset()
  }

  private func createAlbum(_ id: String, songIds: [String], isSynced: Bool = true) -> Album {
    let album = library.createAlbum(account: account)
    album.id = id
    album.name = id
    album.remoteSongCount = songIds.count
    album.isSongsMetaDataSynced = isSynced
    for songId in songIds {
      let song = library.createSong(account: account)
      song.id = songId
      song.title = songId
      song.album = album
    }
    return album
  }

  /// The albums of the server with the ids of their songs.
  private func serverHas(_ albums: [String: [String]], failing failedAlbumId: String? = nil) {
    StubURLProtocol.respond { request in
      let url = request.url!
      let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
      func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
      func tag(_ id: String, _ content: String = "") -> String {
        "<album id=\"\(id)\" name=\"\(id)\" songCount=\"\(albums[id]!.count)\">\(content)</album>"
      }
      var content = ""
      switch url.deletingPathExtension().lastPathComponent {
      case "getAlbumList2" where value("offset") == "0":
        content = albums.keys.sorted().map { tag($0) }.joined()
        content = "<albumList2>\(content)</albumList2>"
      case "getAlbum":
        let id = value("id")!
        guard id != failedAlbumId else { return .failure(URLError(.networkConnectionLost)) }
        content = tag(id, albums[id]!.map {
          "<song id=\"\($0)\" title=\"\($0)\" albumId=\"\(id)\" album=\"\(id)\" size=\"1\" "
            + "created=\"2026-12-24T20:00:00Z\"/>"
        }.joined())
      default:
        break
      }
      return .success(.init(status: 200, body: Data("""
      <?xml version="1.0" encoding="UTF-8"?>
      <subsonic-response xmlns="http://subsonic.org/restapi" status="ok" version="1.16.1">
      \(content)</subsonic-response>
      """.utf8)))
    }
  }

  private var fetchedAlbumIds: [String] {
    StubURLProtocol.requests.compactMap(\.url)
      .filter { $0.lastPathComponent == "getAlbum.view" }
      .compactMap {
        URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems?
          .first { $0.name == "id" }?.value
      }
      .sorted()
  }

  /// Two writes at once would both create a song that the device does not know yet.
  func testSongsOfAPlaylistWaitForAnotherWriteOfSongs() async throws {
    let playlist = library.createPlaylist(account: account)
    playlist.id = "p1"
    library.saveContext()
    StubURLProtocol.respond { _ in
      .success(.init(status: 200, body: Data("""
      <?xml version="1.0" encoding="UTF-8"?>
      <subsonic-response xmlns="http://subsonic.org/restapi" status="ok" version="1.16.1">
      <playlist id="p1" name="p1" songCount="1"><entry id="n1" title="n1" size="1"/></playlist>
      </subsonic-response>
      """.utf8)))
    }
    let otherWrite = MOCK_GatedAlbumSyncOperation()
    let otherTask = Task { @MainActor in
      try await AlbumSyncCoalescer.syncExclusively { try await otherWrite.run() }
    }
    while otherWrite.runCount == 0 { await Task.yield() }
    let download = Task { @MainActor in try await self.syncer.syncDown(playlist: playlist) }
    while StubURLProtocol.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
    try await Task.sleep(for: .milliseconds(300))
    context.refreshAllObjects()
    XCTAssertEqual(playlist.playables.count, 0)

    otherWrite.openGate()
    try await otherTask.value
    try await download.value
    context.refreshAllObjects()
    XCTAssertEqual(playlist.playables.map(\.id), ["n1"])
  }

  func testOnlyAlbumsWithAnotherNumberOfSongsAreFetched() async throws {
    let same = createAlbum("same", songIds: ["s1", "s2"])
    let grown = createAlbum("grown", songIds: ["g1"])
    let shrunk = createAlbum("shrunk", songIds: ["d1", "d2"])
    library.saveContext()
    serverHas(["same": ["s1", "s2"], "grown": ["g1", "g2"], "shrunk": ["d1"]])

    let isServerAsked = try await syncer.syncSongsOfChangedAlbums()
    context.refreshAllObjects()

    XCTAssertTrue(isServerAsked)
    XCTAssertEqual(fetchedAlbumIds, ["grown", "shrunk"])
    XCTAssertEqual(Set(same.songs.map(\.id)), ["s1", "s2"])
    XCTAssertEqual(Set(grown.songs.map(\.id)), ["g1", "g2"])
    XCTAssertEqual(Set(shrunk.songs.map(\.id)), ["d1"])
    XCTAssertTrue(grown.isSongsMetaDataSynced)
    // a date without fractions of a second
    XCTAssertEqual(
      grown.songs.first { $0.id == "g2" }?.asSong?.addedDate,
      ISO8601DateFormatter().date(from: "2026-12-24T20:00:00Z")
    )
  }

  func testNothingIsFetchedAgainOnceTheNumbersAgree() async throws {
    _ = createAlbum("grown", songIds: ["g1"])
    library.saveContext()
    serverHas(["grown": ["g1", "g2"]])

    _ = try await syncer.syncSongsOfChangedAlbums()
    _ = try await syncer.syncSongsOfChangedAlbums()

    XCTAssertEqual(fetchedAlbumIds, ["grown"])
  }

  func testAlbumWhoseSongsCouldNotBeFetchedIsTriedAgain() async throws {
    let grown = createAlbum("grown", songIds: ["g1"])
    library.saveContext()
    serverHas(["grown": ["g1", "g2"]], failing: "grown")
    _ = try await syncer.syncSongsOfChangedAlbums()
    context.refreshAllObjects()
    XCTAssertEqual(grown.songs.map(\.id), ["g1"])

    serverHas(["grown": ["g1", "g2"]])
    _ = try await syncer.syncSongsOfChangedAlbums()
    context.refreshAllObjects()

    XCTAssertEqual(Set(grown.songs.map(\.id)), ["g1", "g2"])
  }

  func testServerIsNotAskedWithoutNetwork() async throws {
    networkMonitor.isConnectedToNetwork = false
    let isServerAsked = try await syncer.syncSongsOfChangedAlbums()
    XCTAssertFalse(isServerAsked)
    XCTAssertTrue(StubURLProtocol.requests.isEmpty)
  }

  func testAlbumsWhoseSongsWereNeverSyncedAreLeftToTheBackgroundSync() async throws {
    _ = createAlbum("unsynced", songIds: [], isSynced: false)
    library.saveContext()
    serverHas(["unsynced": ["u1"], "unknown": ["n1"]])

    _ = try await syncer.syncSongsOfChangedAlbums()

    XCTAssertEqual(fetchedAlbumIds, [])
  }

  func testFailedAlbumListIsReportedAndChangesNothing() async {
    let album = createAlbum("grown", songIds: ["g1"])
    library.saveContext()
    StubURLProtocol.respond { _ in .failure(URLError(.timedOut)) }

    do {
      _ = try await syncer.syncSongsOfChangedAlbums()
      XCTFail("nothing was thrown")
    } catch {}
    context.refreshAllObjects()
    XCTAssertTrue(album.isSongsMetaDataSynced)
  }
}
