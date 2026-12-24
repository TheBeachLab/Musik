//
//  HomeSongSectionsTest.swift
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

// MARK: - HomeSongSectionsTest

final class HomeSongSectionsTest: XCTestCase {
  private let olderSections: [HomeSection] = [.radios, .newestAlbums]

  /// The settings as a version without the song sections stored them.
  private func settingsOfOlderVersion(order: [HomeSection]?) throws -> AccountSetting {
    var object = try XCTUnwrap(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(AccountSetting())) as? [String: Any]
    )
    object["_homeSections"] = olderSections.map(\.rawValue)
    object["_homeSectionOrder"] = order?.map(\.rawValue)
    object["_hasSongSections"] = nil
    return try JSONDecoder().decode(
      AccountSetting.self,
      from: JSONSerialization.data(withJSONObject: object)
    )
  }

  func testNewAccountShowsTheSongSectionsFirst() {
    XCTAssertEqual(
      AccountSetting().homeSections,
      [
        .recentlyPlayedSongs, .newestSongs, .randomAlbums, .recentlyPlayedAlbums,
        .lastTimePlayedPlaylists, .newestAlbums,
      ]
    )
  }

  func testOlderAccountGetsTheSongSectionsInFrontOfItsOwn() throws {
    let setting = try settingsOfOlderVersion(order: nil)
    XCTAssertEqual(
      setting.homeSections,
      [.recentlyPlayedSongs, .newestSongs, .radios, .newestAlbums]
    )
    XCTAssertEqual(Array(setting.homeSectionOrder.prefix(4)), setting.homeSections)
  }

  func testEditorOfOlderAccountListsEverySectionOnce() throws {
    let order: [HomeSection] = [.randomGenres, .radios, .newestAlbums]
    let setting = try settingsOfOlderVersion(order: order)
    XCTAssertEqual(
      Array(setting.homeSectionOrder.prefix(5)),
      [.recentlyPlayedSongs, .newestSongs] + order
    )
    let sections = HomeSection.allCases.filter { $0.isAvailable }
    XCTAssertEqual(setting.homeSectionOrder.count, sections.count)
    XCTAssertEqual(Set(setting.homeSectionOrder), Set(sections))
  }

  func testSongSectionsTheUserHidStayHidden() throws {
    var setting = try settingsOfOlderVersion(order: nil)
    setting.homeSections = [.newestAlbums]
    setting.homeSectionOrder = [.newestAlbums, .newestSongs]

    let reread = try JSONDecoder().decode(
      AccountSetting.self,
      from: JSONEncoder().encode(setting)
    )
    XCTAssertEqual(reread.homeSections, [.newestAlbums])
    XCTAssertEqual(Array(reread.homeSectionOrder.prefix(2)), [.newestAlbums, .newestSongs])
  }

  func testStoredNumbersOfTheSections() {
    XCTAssertEqual(HomeSection.randomSongs.rawValue, 9)
    XCTAssertEqual(HomeSection.recentlyPlayedSongs.rawValue, 10)
    XCTAssertEqual(HomeSection.newestSongs.rawValue, 11)
  }
}

// MARK: - SongsByDateFetchedResultsControllerTest

@MainActor
final class SongsByDateFetchedResultsControllerTest: XCTestCase {
  private var library: LibraryStorage!
  private var account: Account!
  private var companion: CoreDataCompanion!
  private var album: Album!

  override func setUp() async throws {
    let cdHelper = CoreDataHelper()
    library = cdHelper.createSeededStorage()
    // the seeder gives this account no songs
    account = library.getAccount(info: AccountInfo(
      serverHash: "songs", userHash: "by date", apiType: .subsonic
    ))
    companion = CoreDataCompanion(context: cdHelper.persistentContainer.viewContext)
    album = library.createAlbum(account: account)
    album.id = "album"
  }

  @discardableResult
  private func createSong(
    _ id: String,
    added: TimeInterval? = nil,
    played: TimeInterval? = nil,
    isCached: Bool = false,
    account: Account? = nil
  )
    -> Song {
    let song = library.createSong(account: account ?? self.account)
    song.id = id
    song.title = id
    song.size = 1
    song.album = album
    song.addedDate = added.map { Date(timeIntervalSince1970: $0) }
    song.lastTimePlayed = played.map { Date(timeIntervalSince1970: $0) }
    if isCached { song.relFilePath = URL(string: "songs/\(id)") }
    return song
  }

  private func ids(
    _ date: SongsByDateFetchedResultsController.SongDate,
    onlyCached: Bool = false
  )
    -> [String] {
    let controller = SongsByDateFetchedResultsController(
      coreDataCompanion: companion, account: account, date: date, onlyCached: onlyCached,
      fetchLimit: 3
    )
    controller.fetch()
    return controller.fetchedObjects?.map(\.id) ?? []
  }

  func testLastPlayedSongsComeFirstAndOthersAreLeftOut() {
    createSong("never")
    createSong("first", played: 1)
    createSong("third", played: 3)
    createSong("second", played: 2)
    XCTAssertEqual(ids(.lastPlayed), ["third", "second", "first"])
  }

  func testNewestSongsComeFirstUpToTheLimit() {
    createSong("unknown")
    for number in 1 ... 5 { createSong("\(number)", added: TimeInterval(number)) }
    XCTAssertEqual(ids(.added), ["5", "4", "3"])
  }

  func testOfflineOnlyDownloadedSongs() {
    createSong("streamed", added: 2, played: 2)
    createSong("downloaded", added: 1, played: 1, isCached: true)
    XCTAssertEqual(ids(.lastPlayed, onlyCached: true), ["downloaded"])
    XCTAssertEqual(ids(.added, onlyCached: true), ["downloaded"])
  }

  func testSongsOfOtherAccountsAndDeletedOnesAreLeftOut() {
    createSong("own", added: 1)
    createSong("other", added: 2, account: library.getAccount(info: TestAccountInfo.create2()))
    let deleted = createSong("deleted", added: 3)
    deleted.remoteStatus = .deleted
    deleted.album = nil
    XCTAssertEqual(ids(.added), ["own"])
  }

  func testSongPlayedNowIsAnnouncedAsFirst() {
    final class Listener: NSObject, NSFetchedResultsControllerDelegate {
      var changes = 0
      func controllerDidChangeContent(_: NSFetchedResultsController<NSFetchRequestResult>) {
        changes += 1
      }
    }
    for number in 1 ... 3 { createSong("\(number)", played: TimeInterval(number)) }
    let now = createSong("now")
    let listener = Listener()
    let controller = SongsByDateFetchedResultsController(
      coreDataCompanion: companion, account: account, date: .lastPlayed, onlyCached: false,
      fetchLimit: 3
    )
    controller.delegate = listener
    controller.fetch()

    now.countPlayed()
    companion.context.processPendingChanges()

    XCTAssertEqual(listener.changes, 1)
    XCTAssertEqual(controller.fetchedObjects?.first?.id, "now")
  }
}
