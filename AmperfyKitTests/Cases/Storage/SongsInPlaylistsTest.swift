//
//  SongsInPlaylistsTest.swift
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
import CoreData
import XCTest

/// Which playlists hold the songs that are about to be added.
@MainActor
final class SongsInPlaylistsTest: XCTestCase {
  private var library: LibraryStorage!
  private var account: Account!

  override func setUp() async throws {
    library = CoreDataHelper().createSeededStorage()
    account = library.getAccount(info: AccountInfo(
      serverHash: "songs", userHash: "playlists", apiType: .subsonic
    ))
  }

  private func createSong(_ id: String) -> Song {
    let song = library.createSong(account: account)
    song.id = id
    return song
  }

  private func createPlaylist(_ songs: [Song], account: Account? = nil) -> NSManagedObjectID {
    let playlist = library.createPlaylist(account: account ?? self.account)
    playlist.append(playables: songs)
    return playlist.managedObject.objectID
  }

  func testCountsEachSongOnceAndLeavesTheOtherPlaylistsOut() {
    let songs = ["a", "b", "c"].map { createSong($0) }
    let withAll = createPlaylist([songs[2], songs[0], songs[1]])
    let withOneTwice = createPlaylist([songs[0], songs[2], songs[0]])
    _ = createPlaylist([songs[2]])
    _ = createPlaylist([])

    XCTAssertEqual(
      library.getSongCountsInPlaylists(of: [songs[0], songs[1]], for: account),
      [withAll: 2, withOneTwice: 1]
    )
    XCTAssertEqual(library.getSongCountsInPlaylists(of: [], for: account), [:])
  }

  func testFollowsAdditionsAndRemovals() throws {
    let song = createSong("a")
    let id = createPlaylist([])
    let playlist = try XCTUnwrap(library.getPlaylists(for: account).first)
    XCTAssertEqual(library.getSongCountsInPlaylists(of: [song], for: account), [:])

    playlist.append(playable: song)
    XCTAssertEqual(library.getSongCountsInPlaylists(of: [song], for: account), [id: 1])

    playlist.remove(at: 0)
    XCTAssertEqual(library.getSongCountsInPlaylists(of: [song], for: account), [:])
  }

  func testPlaylistsOfAnotherAccountAreLeftOut() {
    let song = createSong("a")
    let other = library.getAccount(info: AccountInfo(
      serverHash: "other", userHash: "account", apiType: .subsonic
    ))
    _ = createPlaylist([song], account: other)
    XCTAssertEqual(library.getSongCountsInPlaylists(of: [song], for: account), [:])
  }
}
