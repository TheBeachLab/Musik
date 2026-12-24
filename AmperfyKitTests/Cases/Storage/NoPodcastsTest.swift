//
//  NoPodcastsTest.swift
//  Amperfy (fork Musik)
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

/// Musik shows no podcasts, also with settings that Amperfy or an older Musik stored.
@MainActor
final class NoPodcastsTest: XCTestCase {
  private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(json.utf8))
  }

  func testLibraryOffersNoPodcasts() {
    let settings = LibraryDisplaySettings.defaultSettings
    XCTAssertFalse(settings.inUse.contains(.podcasts))
    XCTAssertFalse(settings.notUsed.contains(.podcasts))
    XCTAssertEqual(settings.order.count, LibraryDisplayType.allCases.count - 1)
  }

  func testStoredLibraryLosesOnlyItsPodcasts() throws {
    let settings = try decode(
      LibraryDisplaySettings.self,
      #"{"combined": [[5, 6, 1], [0]], "order": [5, 6, 0, 1]}"#
    )
    XCTAssertEqual(settings.inUse, [.playlists, .albums])
    XCTAssertEqual(Array(settings.order.prefix(3)), [.playlists, .artists, .albums])
    XCTAssertFalse(settings.order.contains(.podcasts))
    XCTAssertFalse(settings.isVisible(libraryType: .podcasts))
  }

  func testHomeOffersNoPodcasts() {
    var setting = AccountSetting()
    setting.homeSections = [.podcasts, .newestSongs, .newestPodcastEpisodes, .radios]
    setting.homeSectionOrder = setting.homeSections + [.podcasts, .newestPodcastEpisodes]
    XCTAssertEqual(setting.homeSections, [.newestSongs, .radios])
    XCTAssertFalse(setting.homeSectionOrder.contains(.podcasts))
    XCTAssertFalse(setting.homeSectionOrder.contains(.newestPodcastEpisodes))
  }

  func testStoredSwipesLoseOnlyThePodcastQueue() throws {
    let settings = try decode(
      SwipeActionSettings.self,
      #"{"combined": [[3, 9, 6], [10, 1, 100], [0, 2]]}"#
    )
    XCTAssertEqual(settings.leading, [.appendContextQueue, .addToPlaylist])
    XCTAssertEqual(settings.trailing, [.appendUserQueue, .deleteOnServer])
    XCTAssertEqual(settings.notUsed, [.insertUserQueue, .insertContextQueue])
  }

  func testNewSwipesOfferNoPodcastQueue() {
    let settings = SwipeActionSettings(leading: [.play], trailing: [])
    XCTAssertFalse(settings.notUsed.contains(.insertPodcastQueue))
    XCTAssertFalse(settings.notUsed.contains(.appendPodcastQueue))
    XCTAssertEqual(settings.notUsed.count, SwipeActionType.allCases.count - 3)
  }

  func testStoredPlayerLosesOnlyItsPodcasts() throws {
    let library = CoreDataHelper().createSeededStorage()
    let account = library.getAccount(info: TestAccountInfo.create1())
    let songs = [library.createSong(account: account), library.createSong(account: account)]
    let playerData = library.getPlayerData()
    playerData.appendContextQueue(playables: songs)
    let musicItemCount = playerData.musicItemCount
    playerData.appendPodcastQueue(playables: [library.createPodcastEpisode(account: account)])
    playerData.setPlayerMode(.podcast)
    XCTAssertEqual(playerData.podcastItemCount, 1)

    playerData.removePodcastsIfUnavailable()

    let stored = library.getPlayerData()
    XCTAssertEqual(stored.podcastItemCount, 0)
    XCTAssertEqual(stored.playerMode, .music)
    XCTAssertEqual(stored.musicItemCount, musicItemCount)
  }

  func testServerIsNotAskedForPodcasts() async throws {
    defer { StubURLProtocol.reset() }
    let storage = PersistentStorage(
      coreDataManager: MOCK_CoreDataManager(
        persistentContainer: CoreDataHelper().persistentContainer
      )
    )
    let api = SubsonicServerApi(
      performanceMonitor: MOCK_PerformanceMonitor(),
      eventLogger: EventLogger(storage: storage),
      settings: storage.settings,
      sessionConfiguration: StubURLProtocol.configuration()
    )
    api.provideCredentials(credentials: LoginCredentials(
      serverUrl: "https://music.example/music",
      username: "ana",
      password: "secret",
      backendApi: .subsonic
    ))
    let isSupported = try await api.requestServerPodcastSupport()
    XCTAssertFalse(isSupported)
    XCTAssertTrue(StubURLProtocol.requests.isEmpty)
  }
}
