//
//  LibrarySyncerProxyPlaylistTest.swift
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

// MARK: - MOCK_RecordingLibrarySyncer

/// Notes the calls about playlists among those of the mock remote.
@MainActor
private final class MOCK_RecordingLibrarySyncer: LibrarySyncer {
  private let note: (String) -> ()
  /// whether the download of the playlist with this id fails
  var isDownloadFailing: (String) -> Bool = { _ in false }

  init(note: @escaping (String) -> ()) {
    self.note = note
  }

  func syncDown(playlist: Playlist) async throws {
    note("down \(playlist.id)")
    if isDownloadFailing(playlist.id) { throw URLError(.timedOut) }
  }

  func syncUpload(playlistToUpdateName playlist: Playlist) async throws {
    note("name \(playlist.id)")
  }

  func syncUpload(playlistToAddSongs playlist: Playlist, songs: [Song]) async throws {
    note("songs \(playlist.id) \(songs.map(\.id))")
  }

  func syncUpload(playlistToDeleteSong playlist: Playlist, index: Int) async throws {
    note("delete song \(playlist.id) \(index)")
  }

  func syncUpload(playlistToUpdateOrder playlist: Playlist) async throws {
    note("order \(playlist.id)")
  }

  func syncUpload(playlistIdToDelete id: String) async throws { note("delete \(id)") }

  func syncInitial(statusNotifyier: SyncCallbacks?) async throws {}
  func sync(genre: Genre) async throws {}
  func sync(artist: Artist) async throws {}
  func sync(album: Album) async throws {}
  func syncSongsInBackground(
    targets: [AlbumSyncTarget],
    isCancelled: @escaping @Sendable () -> Bool
  ) async {}
  func syncAllSongs(isCancelled: @escaping @Sendable () -> Bool) async throws -> Bool { false }
  func sync(song: Song) async throws {}
  func sync(podcast: Podcast) async throws {}
  func syncNewestPodcastEpisodes() async throws {}
  func syncNewestAlbums(offset: Int, count: Int) async throws {}
  func syncRecentAlbums(offset: Int, count: Int) async throws {}
  func syncFavoriteLibraryElements() async throws {}
  func syncRadios() async throws {}
  func syncDownPlaylistsWithoutSongs() async throws {}
  func syncDownPodcastsWithoutEpisodes() async throws {}
  func searchArtists(searchText: String) async throws {}
  func searchAlbums(searchText: String) async throws {}
  func searchSongs(searchText: String) async throws {}
  func syncMusicFolders() async throws {}
  func syncIndexes(musicFolder: MusicFolder) async throws {}
  func sync(directory: Directory) async throws {}
  func requestRandomSongs(playlist: Playlist, count: Int) async throws {}
  func requestSimilarSongs(song: Song, count: Int) async throws -> [Song] { [] }
  func requestPodcastEpisodeDelete(podcastEpisode: PodcastEpisode) async throws {}
  func syncNowPlaying(song: Song, songPosition: NowPlayingSongPosition) async throws {}
  func scrobble(song: Song, date: Date?) async throws {}
  func setRating(song: Song, rating: Int) async throws {}
  func setRating(album: Album, rating: Int) async throws {}
  func setRating(artist: Artist, rating: Int) async throws {}
  func setFavorite(song: Song, isFavorite: Bool) async throws {}
  func setFavorite(album: Album, isFavorite: Bool) async throws {}
  func setFavorite(artist: Artist, isFavorite: Bool) async throws {}
  func parseLyrics(relFilePath: URL) async throws -> LyricsList { LyricsList() }
}

// MARK: - MOCK_SyncerBackendApi

/// `MOCK_BackendApi` with a library syncer of the test's choice.
private final class MOCK_SyncerBackendApi: BackendApi {
  private let base = MOCK_BackendApi()
  private let syncer: LibrarySyncer

  init(syncer: LibrarySyncer) {
    self.syncer = syncer
  }

  func createLibrarySyncer(account: Account, storage: PersistentStorage) -> LibrarySyncer { syncer }

  var clientApiVersion: String { base.clientApiVersion }
  var serverApiVersion: String { base.serverApiVersion }
  var httpHeaders: [String: String] { base.httpHeaders }
  func provideCredentials(credentials: LoginCredentials) {}
  func isAuthenticationValid(credentials: LoginCredentials) async throws {
    try await base.isAuthenticationValid(credentials: credentials)
  }

  func generateUrl(
    forDownloadingPlayable playableInfo: AbstractPlayableInfo
  ) async throws
    -> URL {
    try await base.generateUrl(forDownloadingPlayable: playableInfo)
  }

  func generateUrl(
    forStreamingPlayable playableInfo: AbstractPlayableInfo,
    maxBitrate: StreamingMaxBitratePreference,
    formatPreference: StreamingFormatPreference
  ) async throws
    -> URL { throw BackendError.notSupported }

  func generateUrl(
    forStreamingPlayable playableInfo: AbstractPlayableInfo,
    maxBitrate: StreamingMaxBitratePreference,
    formatPreference: StreamingFormatPreference,
    timeOffset: Int
  ) async throws
    -> URL { throw BackendError.notSupported }

  func generateUrl(forArtwork artwork: Artwork) async throws -> URL {
    try await base.generateUrl(forArtwork: artwork)
  }

  func checkForErrorResponse(response: APIDataResponse) -> ResponseError? { nil }
  func createArtworkDownloadDelegate() -> DownloadManagerDelegate {
    base.createArtworkDownloadDelegate()
  }

  func extractArtworkInfoFromURL(urlString: String) -> ArtworkRemoteInfo? { nil }
  func cleanse(url: URL?) -> CleansedURL { base.cleanse(url: url) }
}

// MARK: - LibrarySyncerProxyPlaylistTest

@MainActor
final class LibrarySyncerProxyPlaylistTest: XCTestCase {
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
  private var store: PlaylistAdditionStore!
  private var network: MOCK_SwitchableNetworkMonitor!
  private var remote: MOCK_PlaylistAdditionRemote!
  private var recorder: MOCK_RecordingLibrarySyncer!
  private var backendApi: MOCK_SyncerBackendApi!
  private var coordinator: PlaylistAdditionsCoordinator!
  private var proxy: LibrarySyncerProxy!
  private var playlist: Playlist!
  private var song: Song!

  /// The song "5" waits for "p1", nothing is sent yet and the network is down.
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
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString, isDirectory: true)
    store = PlaylistAdditionStore(fileURL: directory.appendingPathComponent("additions.json"))
    network = MOCK_SwitchableNetworkMonitor(isConnectedToNetwork: false)
    remote = MOCK_PlaylistAdditionRemote()
    recorder = MOCK_RecordingLibrarySyncer { [remote] in remote!.note($0) }
    backendApi = MOCK_SyncerBackendApi(syncer: recorder)
    coordinator = PlaylistAdditionsCoordinator(
      account: account,
      storage: storage,
      store: store,
      networkMonitor: network,
      notificationHandler: EventNotificationHandler(),
      remote: { [remote] in remote },
      uploadDirectly: { _, _ in XCTFail("there is a remote") },
      onGivenUp: { _, _, _ in XCTFail("nothing is refused") }
    )
    proxy = LibrarySyncerProxy(
      backendApi: backendApi,
      account: account,
      storage: storage,
      playlistAdditions: coordinator
    )
    playlist = library.createPlaylist(account: account)
    playlist.name = "First"
    playlist.id = "p1"
    song = try XCTUnwrap(library.getSong(for: account, id: "5"))
    coordinator.start()
    _ = try await coordinator.add(songs: [song], to: playlist)
  }

  override func tearDown() async throws {
    coordinator.stop()
    await coordinator.idle()
    try? FileManager.default.removeItem(at: directory)
    for key in settingsKeys {
      UserDefaults.standard.set(savedSettings[key], forKey: key)
    }
  }

  // MARK: The proxy

  func testDownloadWaitsForTheEntries() async throws {
    try await proxy.syncDown(playlist: playlist)
    XCTAssertEqual(remote.calls, [])
    XCTAssertEqual(playlist.playables.map(\.id), ["5"])

    network.isConnectedToNetwork = true
    try await proxy.syncDown(playlist: playlist)
    XCTAssertEqual(remote.calls, [.add(playlistId: "p1", songIds: ["5"]), .other("down p1")])
  }

  /// The playlists whose songs were asked for, in that order.
  private var allDownloads: [String] {
    remote.calls.compactMap {
      guard case let .other(note) = $0, note.hasPrefix("down ") else { return nil }
      return String(note.dropFirst("down ".count))
    }
  }

  /// Those of them that are not from the seed.
  private var downloads: [String] { allDownloads.filter { $0.hasPrefix("p") } }

  func testSongsOfAllPlaylistsComeDownThoseWithAnotherNumberFirst() async throws {
    network.isConnectedToNetwork = true
    playlist.remoteSongCount = 1
    let grown = library.createPlaylist(account: account)
    grown.id = "p2"
    grown.remoteSongCount = 3
    let notOnServer = library.createPlaylist(account: account)
    notOnServer.name = "Third"

    var syncedCount = 0
    try await proxy.syncDownPlaylistsWithSongs(of: account, in: library) { syncedCount += 1 }

    XCTAssertEqual(downloads, ["p2", "p1"])
    XCTAssertFalse(remote.calls.contains(.other("down ")))
    XCTAssertGreaterThanOrEqual(syncedCount, 2)
  }

  func testSmartPlaylistsStayOutOfTheDownload() async throws {
    network.isConnectedToNetwork = true
    let smart = library.createPlaylist(account: account)
    smart.id = "\(Playlist.smartPlaylistIdPrefix)1"
    try await proxy.syncDownPlaylistsWithSongs(of: account, in: library) {}
    XCTAssertTrue(allDownloads.contains("p1"))
    XCTAssertFalse(allDownloads.contains(smart.id))
  }

  func testAPlaylistThatFailsDoesNotStopTheOthers() async throws {
    network.isConnectedToNetwork = true
    playlist.remoteSongCount = 1
    let failing = library.createPlaylist(account: account)
    failing.id = "p2"
    failing.remoteSongCount = 3
    recorder.isDownloadFailing = { $0 == "p2" }
    do {
      try await proxy.syncDownPlaylistsWithSongs(of: account, in: library) {}
      XCTFail("the failure is reported")
    } catch {
      XCTAssertEqual((error as? URLError)?.code, .timedOut)
    }
    XCTAssertEqual(downloads, ["p2", "p1"])
  }

  func testDownloadOfAllPlaylistsEndsAfterTwoFailuresInARow() async throws {
    network.isConnectedToNetwork = true
    for id in ["p2", "p3"] {
      library.createPlaylist(account: account).id = id
    }
    recorder.isDownloadFailing = { _ in true }
    do {
      try await proxy.syncDownPlaylistsWithSongs(of: account, in: library) {}
      XCTFail("the failure is reported")
    } catch {}
    XCTAssertEqual(allDownloads.count, 2)
  }

  func testDownloadOfAllPlaylistsEndsWhenCancelled() async throws {
    network.isConnectedToNetwork = true
    let other = library.createPlaylist(account: account)
    other.id = "p2"
    var syncedCount = 0
    let task = Task { @MainActor in
      try await self.proxy.syncDownPlaylistsWithSongs(of: self.account, in: self.library) {
        syncedCount += 1
        withUnsafeCurrentTask { $0?.cancel() }
      }
    }
    try await task.value
    XCTAssertEqual(syncedCount, 1)
  }

  func testReorderSendsTheEntriesFirst() async throws {
    network.isConnectedToNetwork = true

    try await proxy.syncUpload(playlistToUpdateOrder: playlist)

    XCTAssertEqual(remote.calls, [.add(playlistId: "p1", songIds: ["5"]), .other("order p1")])
  }

  func testEveryOtherUploadSendsTheEntriesFirst() async throws {
    let uploads: [(note: String, run: () async throws -> ())] = [
      ("name p1", { try await self.proxy.syncUpload(playlistToUpdateName: self.playlist) }),
      ("songs p1 [\"5\"]", {
        try await self.proxy.syncUpload(playlistToAddSongs: self.playlist, songs: [self.song])
      }),
      ("delete song p1 0", {
        try await self.proxy.syncUpload(playlistToDeleteSong: self.playlist, index: 0)
      }),
    ]
    for upload in uploads {
      network.isConnectedToNetwork = false
      if store.additions.isEmpty {
        _ = try await coordinator.add(songs: [song], to: playlist)
      }
      try await upload.run()
      XCTAssertNotEqual(remote.calls.last, .other(upload.note))

      network.isConnectedToNetwork = true
      try await upload.run()
      XCTAssertEqual(
        remote.calls.suffix(2),
        [.add(playlistId: "p1", songIds: ["5"]), .other(upload.note)]
      )
    }
  }

  func testDeletingAPlaylistDropsItsEntries() async throws {
    try await proxy.syncUpload(playlistIdToDelete: "p1")

    XCTAssertEqual(store.additions, [])
    XCTAssertEqual(remote.calls, [.other("delete p1")])
  }

  func testWithoutACoordinatorNothingChanges() async throws {
    let proxy = LibrarySyncerProxy(backendApi: backendApi, account: account, storage: storage)

    try await proxy.syncDown(playlist: playlist)
    try await proxy.syncUpload(playlistToUpdateName: playlist)
    try await proxy.syncUpload(playlistToAddSongs: playlist, songs: [song])
    try await proxy.syncUpload(playlistToDeleteSong: playlist, index: 2)
    try await proxy.syncUpload(playlistToUpdateOrder: playlist)
    try await proxy.syncUpload(playlistIdToDelete: "p1")

    XCTAssertEqual(remote.calls, [
      .other("down p1"),
      .other("name p1"),
      .other("songs p1 [\"5\"]"),
      .other("delete song p1 2"),
      .other("order p1"),
      .other("delete p1"),
    ])
    XCTAssertEqual(store.additions.count, 1)
  }
}
