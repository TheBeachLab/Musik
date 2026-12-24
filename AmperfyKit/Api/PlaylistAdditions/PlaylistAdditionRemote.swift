//
//  PlaylistAdditionRemote.swift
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

// MARK: - RemotePlaylistInfo

struct RemotePlaylistInfo: Equatable, Sendable {
  let id: String
  let name: String
  let songCount: Int
  let owner: String?
}

// MARK: - PlaylistAdditionRemote

/// The server calls that waiting playlist additions need.
/// Every function throws only `PlaylistRemoteError`.
@MainActor
protocol PlaylistAdditionRemote {
  func remoteSongIds(playlistId: String) async throws -> [String]
  func remotePlaylists() async throws -> [RemotePlaylistInfo]
  /// Returns nil if the server created the playlist but does not return its id.
  func createRemotePlaylist(name: String) async throws -> String?
  func addRemoteSongs(playlistId: String, name: String, songIds: [String]) async throws
  func removeRemoteSongs(playlistId: String, name: String, indices: [Int]) async throws
}
