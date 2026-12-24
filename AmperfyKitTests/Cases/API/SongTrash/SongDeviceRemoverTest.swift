//
//  SongDeviceRemoverTest.swift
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

// MARK: - RecordingSongDownloader

private final class RecordingSongDownloader: MOCK_SongDownloader {
  var removedFinishedDownloads = [NSManagedObjectID]()

  override func removeFinishedDownload(for object: Downloadable) {
    removedFinishedDownloads.append(object.objectID)
  }

  override func removeFinishedDownload(for objects: [Downloadable]) {
    removedFinishedDownloads.append(contentsOf: objects.map { $0.objectID })
  }
}

// MARK: - PlaylistChangeCounter

private final class PlaylistChangeCounter: MOCK_MusicPlayable {
  var changes = 0
  override func didPlaylistChange() { changes += 1 }
}

// MARK: - SongsSyncedObserver

@MainActor
private final class SongsSyncedObserver: NSObject {
  let song: Song
  var statusWhenTold = [RemoteStatus]()

  init(song: Song) {
    self.song = song
  }

  @objc
  func librarySongsSynced() {
    statusWhenTold.append(song.remoteStatus)
  }
}

// MARK: - SongDeviceRemoverTest

@MainActor
class SongDeviceRemoverTest: XCTestCase {
  var cdHelper: CoreDataHelper!
  var library: LibraryStorage!
  var account: Account!
  var storage: PersistentStorage!
  private var songDownloader: RecordingSongDownloader!
  var backendApi: MOCK_BackendApi!
  var audioStreamingPlayer: MOCK_AudioStreamingPlayer!
  var playerData: PlayerData!
  var musicPlayer: AmperfyKit.AudioPlayer!
  var player: AmperfyKit.PlayerFacade!

  override func setUp() async throws {
    cdHelper = CoreDataHelper()
    library = cdHelper.createSeededStorage()
    account = library.getAccount(info: TestAccountInfo.create1())
    songDownloader = RecordingSongDownloader()
    audioStreamingPlayer = MOCK_AudioStreamingPlayer()
    storage = PersistentStorage(
      coreDataManager: MOCK_CoreDataManager(persistentContainer: cdHelper.persistentContainer)
    )
    backendApi = MOCK_BackendApi()
    let userStatistics = library.getUserStatistics(appVersion: "")
    let backendPlayer = BackendAudioPlayer(
      createAudioStreamingPlayerCB: { self.audioStreamingPlayer },
      audioSessionHandler: AudioSessionHandler(),
      eventLogger: EventLogger(storage: storage),
      getBackendApiCB: { accountInfo in self.backendApi },
      networkMonitor: MOCK_NetworkMonitor(),
      getPlayableDownloaderCB: { accountInfo in self.songDownloader },
      cacheProxy: library,
      userStatistics: userStatistics
    )
    playerData = library.getPlayerData()
    let queueHandler = PlayQueueHandler(playerData: playerData)
    musicPlayer = AudioPlayer(
      coreData: playerData,
      queueHandler: queueHandler,
      backendAudioPlayer: backendPlayer,
      settings: storage.settings,
      userStatistics: userStatistics
    )
    player = PlayerFacadeImpl(
      playerStatus: playerData,
      queueHandler: queueHandler,
      musicPlayer: musicPlayer,
      library: library,
      backendAudioPlayer: backendPlayer,
      userStatistics: userStatistics
    )
  }

  // MARK: - Helper

  /// Cached songs of the first account: 36, 38, 41, 54, 55, 56, 57
  private func song(_ id: String) throws -> Song {
    try XCTUnwrap(library.getSong(for: account, id: id))
  }

  private func play(_ ids: [String], index: Int = 0) throws {
    player.play(context: PlayContext(
      name: "Test",
      index: index,
      playables: try ids.map { try song($0) }
    ))
    XCTAssertTrue(player.isPlaying)
    XCTAssertEqual(player.currentlyPlaying?.id, ids[index])
  }

  private func remove(_ song: Song) {
    SongDeviceRemover.remove(
      song: song,
      player: player,
      storage: storage,
      downloadManager: songDownloader,
      notificationHandler: EventNotificationHandler()
    )
  }

  private func assertQueues(
    prev: [String] = [],
    current: String?,
    user: [String] = [],
    next: [String] = [],
    file: StaticString = #filePath,
    line: UInt = #line
  ) {
    XCTAssertEqual(player.getAllPrevQueueItems().map { $0.id }, prev, file: file, line: line)
    XCTAssertEqual(player.currentlyPlaying?.id, current, file: file, line: line)
    XCTAssertEqual(player.getAllUserQueueItems().map { $0.id }, user, file: file, line: line)
    XCTAssertEqual(player.getAllNextQueueItems().map { $0.id }, next, file: file, line: line)
  }

  /// Looks at the stored queues, which the player does not show in podcast mode
  private func assertInNoMusicQueue(
    _ song: Song,
    file: StaticString = #filePath,
    line: UInt = #line
  ) throws {
    let playerMO = try XCTUnwrap(storage.main.context.fetch(PlayerMO.fetchRequest()).first)
    for queue in [
      playerMO.contextPlaylist, playerMO.shuffledContextPlaylist, playerMO.userQueuePlaylist,
    ] {
      let items = try XCTUnwrap(queue).items
      XCTAssertFalse(
        items.contains { $0.playable == song.managedObject },
        file: file,
        line: line
      )
    }
  }

  /// All seeded songs share one file
  @discardableResult
  private func giveOwnFile(to song: Song) throws -> URL {
    let relFilePath = URL(string: "songDeviceRemoverTest")!
    let absFilePath = try XCTUnwrap(
      CacheFileManager.shared.getAbsoluteAmperfyPath(relFilePath: relFilePath)
    )
    try CacheFileManager.shared.writeDataExcludedFromBackup(
      data: Data("Test".utf8),
      to: absFilePath,
      accountInfo: account.info
    )
    addTeardownBlock { try? FileManager.default.removeItem(at: absFilePath) }
    song.relFilePath = relFilePath
    return absFilePath
  }

  /// What the library's song list shows
  private func libraryList() throws -> [SongMO] {
    let controller = SongsFetchedResultsController(
      coreDataCompanion: storage.main,
      account: account,
      sortType: .name,
      isGroupedInAlphabeticSections: false
    )
    controller.fetch()
    return try XCTUnwrap(controller.fetchedObjects)
  }

  private func createCachedEpisode() -> PodcastEpisode {
    let episode = library.createPodcastEpisode(account: account)
    episode.id = "episode"
    episode.title = "Episode"
    episode.relFilePath = URL(string: "testSong")!
    library.saveContext()
    return episode
  }

  private func enableAutoplay() {
    let key = PersistentStorage.UserDefaultsKey.SettingsUser.rawValue
    let savedUserData = UserDefaults.standard.data(forKey: key)
    addTeardownBlock { UserDefaults.standard.set(savedUserData, forKey: key) }
    storage.settings.user.isAutoplayEnabled = true
  }

  // MARK: - The song is being played

  func testPlayingWithASongAfterIt() throws {
    try play(["36", "38", "41", "54"], index: 1)
    let removed = try song("38")
    remove(removed)
    assertQueues(prev: ["36"], current: "41", next: ["54"])
    XCTAssertTrue(player.isPlaying)
    try assertInNoMusicQueue(removed)
  }

  func testPlayingAsTheLastSongWithAutoplayOn() async throws {
    enableAutoplay()
    let similarSong = try song("54")
    var autoplayRequests = 0
    musicPlayer.autoplayCB = { _ in
      autoplayRequests += 1
      return [similarSong]
    }
    try play(["36", "38", "41"], index: 2)
    let removed = try song("41")
    remove(removed)
    // time for a request to be made and answered
    try await Task.sleep(for: .milliseconds(200))
    XCTAssertEqual(autoplayRequests, 0)
    XCTAssertFalse(player.isPlaying)
    XCTAssertTrue(audioStreamingPlayer.isStopped)
    assertQueues(current: "36", next: ["38"])
    try assertInNoMusicQueue(removed)
  }

  func testPlayingAsTheOnlySong() throws {
    try play(["36"])
    let removed = try song("36")
    remove(removed)
    XCTAssertFalse(player.isPlaying)
    XCTAssertTrue(audioStreamingPlayer.isStopped)
    assertQueues(current: nil)
    XCTAssertEqual(player.musicItemCount, 0)
    XCTAssertTrue(player.isPopupBarAllowedToHide)
    try assertInNoMusicQueue(removed)
  }

  func testTheSameSongTwiceInARow() throws {
    try play(["36", "38", "38", "41", "38", "54"], index: 1)
    let removed = try song("38")
    remove(removed)
    assertQueues(prev: ["36"], current: "41", next: ["54"])
    XCTAssertTrue(player.isPlaying)
    try assertInNoMusicQueue(removed)
  }

  func testPlayingAsTheLastSongWithRepeatAll() throws {
    try play(["36", "38", "41"], index: 2)
    player.setRepeatMode(.all)
    let removed = try song("41")
    remove(removed)
    assertQueues(current: "36", next: ["38"])
    XCTAssertTrue(player.isPlaying)
    try assertInNoMusicQueue(removed)
  }

  func testPlayingFromTheUserQueue() throws {
    try play(["36", "38", "41"], index: 1)
    player.appendUserQueue(playables: try ["54", "54", "55"].map { try song($0) })
    player.playNext()
    assertQueues(prev: ["36", "38"], current: "54", user: ["54", "55"], next: ["41"])
    let removed = try song("54")
    remove(removed)
    assertQueues(prev: ["36", "38"], current: "55", next: ["41"])
    XCTAssertTrue(player.isPlaying)
    try assertInNoMusicQueue(removed)
  }

  func testPlayingWithTheUserQueueAfterIt() throws {
    try play(["36", "38", "41"])
    player.appendUserQueue(playables: [try song("54")])
    let removed = try song("36")
    remove(removed)
    assertQueues(current: "54", next: ["38", "41"])
    XCTAssertTrue(player.isPlaying)
    try assertInNoMusicQueue(removed)
  }

  /// Removing a song must not start music that was not playing
  func testPausedOnTheSong() throws {
    try play(["36", "38", "41"], index: 1)
    player.pause()
    let removed = try song("38")
    // so that the next song keeps its file
    try giveOwnFile(to: removed)
    remove(removed)
    XCTAssertFalse(player.isPlaying)
    assertQueues(prev: ["36"], current: "41")
    try assertInNoMusicQueue(removed)
    player.play()
    XCTAssertTrue(player.isPlaying)
    assertQueues(prev: ["36"], current: "41")
  }

  // MARK: - Another song is being played

  func testInTheUserQueue() throws {
    try play(["36", "38", "41"], index: 1)
    player.appendUserQueue(playables: try ["54", "55", "54"].map { try song($0) })
    let counter = PlaylistChangeCounter()
    player.addNotifier(notifier: counter)
    let removed = try song("54")
    remove(removed)
    assertQueues(prev: ["36"], current: "38", user: ["55"], next: ["41"])
    XCTAssertTrue(player.isPlaying)
    XCTAssertGreaterThan(counter.changes, 0)
    try assertInNoMusicQueue(removed)
  }

  func testInEveryQueueWhileTheUserQueueIsPlaying() throws {
    try play(["54", "36", "54", "41", "54"], index: 2)
    player.appendUserQueue(playables: try ["55", "54", "56"].map { try song($0) })
    player.playNext()
    let removed = try song("54")
    remove(removed)
    assertQueues(prev: ["36"], current: "55", user: ["56"], next: ["41"])
    XCTAssertTrue(player.isPlaying)
    try assertInNoMusicQueue(removed)
  }

  func testWhileShuffled() throws {
    try play(["36", "38", "41", "54", "55", "38"])
    player.toggleShuffle()
    XCTAssertTrue(player.isShuffle)
    let removed = try song("38")
    let expectedNext = player.getAllNextQueueItems().map { $0.id }.filter { $0 != "38" }
    remove(removed)
    XCTAssertTrue(player.isPlaying)
    assertQueues(current: "36", next: expectedNext)
    try assertInNoMusicQueue(removed)
    player.toggleShuffle()
    assertQueues(current: "36", next: ["41", "54", "55"])
  }

  func testPlayingWhileShuffled() throws {
    try play(["36", "38", "41", "54"])
    player.toggleShuffle()
    let expected = player.getAllNextQueueItems().map { $0.id }
    let removed = try song("36")
    remove(removed)
    XCTAssertTrue(player.isPlaying)
    assertQueues(current: expected[0], next: Array(expected.dropFirst()))
    try assertInNoMusicQueue(removed)
  }

  func testWhileThePlayerShowsPodcasts() throws {
    // the song is the one the hidden music queues stand on, and in both of them
    try play(["36", "38", "41", "38"], index: 1)
    player.appendUserQueue(playables: try ["38", "54"].map { try song($0) })
    player.play(context: PlayContext(
      name: "Podcast",
      type: .podcast,
      playables: [createCachedEpisode()]
    ))
    XCTAssertTrue(player.isPlaying)

    let removed = try song("38")
    remove(removed)
    XCTAssertEqual(player.playerMode, .podcast)
    XCTAssertTrue(player.isPlaying)
    assertQueues(current: "episode")
    try assertInNoMusicQueue(removed)

    player.setPlayerMode(.music)
    assertQueues(prev: ["36"], current: "54", next: ["41"])
  }

  func testAsTheOnlySongWhileThePlayerShowsPodcasts() throws {
    try play(["38"])
    player.play(context: PlayContext(
      name: "Podcast",
      type: .podcast,
      playables: [createCachedEpisode()]
    ))
    let removed = try song("38")
    remove(removed)
    XCTAssertTrue(player.isPlaying)
    assertQueues(current: "episode")
    XCTAssertEqual(player.musicItemCount, 0)
    try assertInNoMusicQueue(removed)
  }

  // MARK: - Download, playlists, library

  func testADownloadedSongLosesItsFile() throws {
    let removed = try song("36")
    let absFilePath = try giveOwnFile(to: removed)
    XCTAssertTrue(removed.isCached)

    remove(removed)
    XCTAssertFalse(removed.isCached)
    XCTAssertFalse(FileManager.default.fileExists(atPath: absFilePath.path))
    XCTAssertEqual(songDownloader.removedFinishedDownloads, [removed.objectID])
    XCTAssertFalse(library.getCachedSongs(for: account).contains(removed))
  }

  /// Streaming a song also downloads it, so it can be removed before its download has ended
  func testADownloadThatEndsAfterTheRemovalKeepsNoFile() async throws {
    let removed = try song("3")
    removed.size = 1000
    library.saveContext()
    let objectID = removed.managedObject.objectID
    XCTAssertFalse(removed.isCached)
    XCTAssertTrue(try libraryList().contains(removed.managedObject))
    remove(removed)

    let downloadedFile = FileManager.default.temporaryDirectory
      .appendingPathComponent(UUID().uuidString)
    try Data(repeating: 0xFF, count: 50_000).write(to: downloadedFile)
    let delegate = PlayableDownloadDelegate(
      backendApi: backendApi,
      artworkExtractor: EmbeddedArtworkExtractor(),
      networkMonitor: MOCK_NetworkMonitor()
    )
    await delegate.completedDownload(
      downloadInfo: DownloadElementInfo(objectId: objectID, type: .playable),
      fileURL: downloadedFile,
      fileMimeType: "audio/mpeg",
      storage: storage.async
    )

    // the download is saved in a context of its own
    storage.main.context.refreshAllObjects()
    if let relFilePath = removed.relFilePath,
       let absFilePath = CacheFileManager.shared.getAbsoluteAmperfyPath(relFilePath: relFilePath) {
      addTeardownBlock { try? FileManager.default.removeItem(at: absFilePath) }
    }
    XCTAssertNil(removed.relFilePath)
    XCTAssertFalse(FileManager.default.fileExists(atPath: downloadedFile.path))
    XCTAssertFalse(try libraryList().contains(removed.managedObject))
  }

  func testInTwoPlaylistsAndTwiceInOne() throws {
    func ids(_ playlistId: String, of account: Account) throws -> [String] {
      try XCTUnwrap(library.getPlaylist(for: account, id: playlistId)).playables.map { $0.id }
    }
    let otherAccount = library.getAccount(info: TestAccountInfo.create2())
    let otherPlaylist = try ids("3", of: otherAccount)
    XCTAssertTrue(otherPlaylist.contains("5"))
    XCTAssertEqual(try ids("3", of: account), ["3", "5", "10T", "36", "19"])
    XCTAssertEqual(
      try ids("9", of: account),
      ["3", "5", "10T", "36", "19", "10T", "38", "5", "41"]
    )

    let removed = try song("5")
    remove(removed)
    XCTAssertEqual(try ids("3", of: account), ["3", "10T", "36", "19"])
    XCTAssertEqual(try ids("9", of: account), ["3", "10T", "36", "19", "10T", "38", "41"])
    for playlist in library.getPlaylists(for: account) {
      XCTAssertNil(playlist.getFirstIndex(playable: removed))
    }
    XCTAssertEqual(try ids("3", of: otherAccount), otherPlaylist)
  }

  func testMarkedDeletedAndDetached() throws {
    let removed = try song("36")
    removed.size = 1000
    library.saveContext()
    let album = try XCTUnwrap(removed.album)
    XCTAssertTrue(album.songs.contains(removed))
    XCTAssertTrue(try libraryList().contains(removed.managedObject))

    remove(removed)
    XCTAssertEqual(removed.remoteStatus, .deleted)
    XCTAssertNil(removed.album)
    XCTAssertFalse(album.songs.contains(removed))
    XCTAssertFalse(try libraryList().contains(removed.managedObject))
    XCTAssertFalse(storage.main.context.hasChanges)
  }

  func testListsAreTold() throws {
    let removed = try song("36")
    let observer = SongsSyncedObserver(song: removed)
    let handler = EventNotificationHandler()
    handler.register(
      observer,
      selector: #selector(SongsSyncedObserver.librarySongsSynced),
      name: .librarySongsSynced,
      object: nil
    )
    remove(removed)
    handler.remove(observer, name: .librarySongsSynced, object: nil)
    // told once, when the song was already gone
    XCTAssertEqual(observer.statusWhenTold, [.deleted])
  }
}
