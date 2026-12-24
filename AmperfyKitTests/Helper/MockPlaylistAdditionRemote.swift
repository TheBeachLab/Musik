//
//  MockPlaylistAdditionRemote.swift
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
import Foundation

// MARK: - MOCK_Gate

/// Holds whoever passes until the test opens it.
@MainActor
final class MOCK_Gate {
  private var isOpen = false
  private var isReached = false
  private var held = [CheckedContinuation<(), Never>]()
  private var waitingForArrival = [CheckedContinuation<(), Never>]()

  func pass() async {
    isReached = true
    waitingForArrival.forEach { $0.resume() }
    waitingForArrival.removeAll()
    guard !isOpen else { return }
    await withCheckedContinuation { held.append($0) }
  }

  func waitUntilReached() async {
    guard !isReached else { return }
    await withCheckedContinuation { waitingForArrival.append($0) }
  }

  func open() {
    isOpen = true
    held.forEach { $0.resume() }
    held.removeAll()
  }
}

// MARK: - MOCK_PlaylistAdditionRemote

/// A server whose playlists are plain arrays of song ids.
@MainActor
final class MOCK_PlaylistAdditionRemote: PlaylistAdditionRemote {
  enum Call: Equatable {
    case songIds(playlistId: String)
    case playlists
    case create(name: String)
    case add(playlistId: String, songIds: [String])
    case remove(playlistId: String, indices: [Int])
    /// not a call of the remote: lets a test see what ran between the calls
    case other(String)

    var isAdd: Bool { if case .add = self { true } else { false } }
    var isCreate: Bool { if case .create = self { true } else { false } }
    var isRemove: Bool { if case .remove = self { true } else { false } }
  }

  enum Answer {
    case ok
    /// The server did nothing.
    case error(PlaylistRemoteError)
    /// The server did what was asked, but its answer never came.
    case lost
  }

  /// the songs of the server's playlists by playlist id
  var songIds = [String: [String]]()
  /// what the server's list of playlists shows
  var playlistInfos = [RemotePlaylistInfo]()
  /// the id a creation returns; nil: the server does not return one
  var createdId: String? = "created"
  var answer: (Call) -> Answer = { _ in .ok }
  private(set) var calls = [Call]()
  private var holds = [(matches: (Call) -> Bool, gate: MOCK_Gate)]()

  var addCalls: [Call] { calls.filter(\.isAdd) }

  /// The next call that matches stays open until the gate is opened.
  func hold(_ matches: @escaping (Call) -> Bool) -> MOCK_Gate {
    let gate = MOCK_Gate()
    holds.append((matches: matches, gate: gate))
    return gate
  }

  func note(_ name: String) {
    calls.append(.other(name))
  }

  func remoteSongIds(playlistId: String) async throws -> [String] {
    try await perform(.songIds(playlistId: playlistId)) { songIds[playlistId] ?? [] }
  }

  func remotePlaylists() async throws -> [RemotePlaylistInfo] {
    try await perform(.playlists) { playlistInfos }
  }

  func createRemotePlaylist(name: String) async throws -> String? {
    try await perform(.create(name: name)) {
      if let createdId { songIds[createdId] = [] }
      return createdId
    }
  }

  func addRemoteSongs(playlistId: String, name: String, songIds newSongIds: [String]) async throws {
    try await perform(.add(playlistId: playlistId, songIds: newSongIds)) {
      songIds[playlistId, default: []].append(contentsOf: newSongIds)
    }
  }

  func removeRemoteSongs(playlistId: String, name: String, indices: [Int]) async throws {
    try await perform(.remove(playlistId: playlistId, indices: indices)) {
      let kept = (songIds[playlistId] ?? []).enumerated().filter { !indices.contains($0.offset) }
      songIds[playlistId] = kept.map(\.element)
    }
  }

  private func perform<T>(_ call: Call, effect: () -> T) async throws -> T {
    calls.append(call)
    if let index = holds.firstIndex(where: { $0.matches(call) }) {
      await holds.remove(at: index).gate.pass()
    }
    switch answer(call) {
    case .ok:
      return effect()
    case let .error(error):
      throw error
    case .lost:
      _ = effect()
      throw PlaylistRemoteError.noAnswer
    }
  }
}
