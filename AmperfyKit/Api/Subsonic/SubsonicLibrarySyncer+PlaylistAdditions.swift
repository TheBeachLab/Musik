//
//  SubsonicLibrarySyncer+PlaylistAdditions.swift
//  AmperfyKit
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

import Foundation

// MARK: - SubsonicLibrarySyncer + PlaylistAdditionRemote

extension SubsonicLibrarySyncer: PlaylistAdditionRemote {
  func remoteSongIds(playlistId: String) async throws -> [String] {
    let data = try await Self.okAnswer {
      try await subsonicServerApi.requestPlaylistSongs(id: playlistId)
    }
    return SubsonicPlaylistAnswer.songIds(in: data)
  }

  func remotePlaylists() async throws -> [RemotePlaylistInfo] {
    let data = try await Self.okAnswer { try await subsonicServerApi.requestPlaylists() }
    return SubsonicPlaylistAnswer.playlists(in: data)
  }

  func createRemotePlaylist(name: String) async throws -> String? {
    let data = try await Self.okAnswer {
      try await subsonicServerApi.requestPlaylistCreate(name: name)
    }
    return SubsonicPlaylistAnswer.createdPlaylistId(in: data)
  }

  func addRemoteSongs(playlistId: String, name: String, songIds: [String]) async throws {
    _ = try await Self.okAnswer {
      try await subsonicServerApi.requestPlaylistUpdate(
        id: playlistId,
        name: name,
        songIndicesToRemove: [],
        songIdsToAdd: songIds
      )
    }
  }

  func removeRemoteSongs(playlistId: String, name: String, indices: [Int]) async throws {
    _ = try await Self.okAnswer {
      try await subsonicServerApi.requestPlaylistUpdate(
        id: playlistId,
        name: name,
        songIndicesToRemove: indices,
        songIdsToAdd: []
      )
    }
  }

  /// Sends a request and returns the data of its answer if the server says ok.
  /// Everything else is thrown as a `PlaylistRemoteError`.
  static func okAnswer(to request: () async throws -> APIDataResponse) async throws -> Data {
    let data: Data
    do {
      data = try await request().data
    } catch {
      // An HTTP 404 is thrown for any body, so the body decides here as well.
      let answer = (error as? ResponseError)?.data.map { SubsonicAnswer.classify($0) }
      throw answer.flatMap { PlaylistRemoteError.from($0) } ?? .noAnswer
    }
    if let error = PlaylistRemoteError.from(SubsonicAnswer.classify(data)) { throw error }
    return data
  }
}
