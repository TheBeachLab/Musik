//
//  PlaylistAdditionStore.swift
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

// MARK: - PlaylistReference

struct PlaylistReference: Codable, Equatable, Sendable {
  var objectURI: URL // the local playlist: objectID.uriRepresentation() after a save
  var serverId: String // "" until the playlist exists on the server

  fileprivate func isSamePlaylist(as other: PlaylistReference) -> Bool {
    objectURI == other.objectURI || (!serverId.isEmpty && serverId == other.serverId)
  }
}

// MARK: - PlaylistAddition

struct PlaylistAddition: Codable, Equatable, Identifiable, Sendable {
  let id: UUID
  var playlist: PlaylistReference
  var songIds: [String] // server ids, in the order they were added
  let createdAt: Date
  var sentSongIds: [String]? // the songs of a request that got no answer; nil: nothing is in doubt
  var answeredErrors: Int // times the server answered this entry with an error that is no refusal
  var lastAnsweredErrorAt: Date? // when the last one was counted; absent in older files
}

// MARK: - PlaylistCreation

struct PlaylistCreation: Codable, Equatable, Sendable {
  let objectURI: URL
  let name: String
}

// MARK: - PlaylistAdditionStore

/// Remembers the playlist additions the server has not taken yet.
/// Every change is on disk when the call returns; if writing fails the store stays as it was.
@MainActor
public final class PlaylistAdditionStore {
  static let entryLimit = 100
  static let answeredErrorLimit = 5
  /// Errors that follow sooner are not counted: a short fault of the server is one error.
  static let answeredErrorInterval: TimeInterval = 3600

  private static let folderName = "PendingPlaylistAdditions"
  private static let unreadableMark = "unreadable-"

  /// Every store in use. After a full sync the dropped manager's coordinator keeps the store until
  /// its last request is answered.
  private static let liveStores = NSHashTable<PlaylistAdditionStore>.weakObjects()

  private struct Content: Codable, Equatable {
    var additions = [PlaylistAddition]()
    var creations = [PlaylistCreation]()
  }

  private let fileURL: URL
  private var content: Content
  /// Its file was deleted: the store is empty and stays so.
  private(set) var isEnded = false

  public static func fileURL(for accountInfo: AccountInfo) -> URL {
    let ident = accountInfo.ident
    let name = ident.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ident
    return URL.applicationSupportDirectory
      .appendingPathComponent(folderName, isDirectory: true)
      .appendingPathComponent("\(name).json", isDirectory: false)
  }

  /// For good: the stores in use for this account end with it, so that a request still on its way
  /// can't bring the file back.
  public static func deleteFile(for accountInfo: AccountInfo) {
    deleteFile(at: fileURL(for: accountInfo))
  }

  static func deleteFile(at fileURL: URL) {
    for store in liveStores.allObjects where store.fileURL == fileURL {
      store.isEnded = true
      store.content = Content()
    }
    try? FileManager.default.removeItem(at: fileURL)

    let folderURL = fileURL.deletingLastPathComponent()
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folderURL.path)) ?? []
    let prefix = "\(fileURL.lastPathComponent).\(unreadableMark)"
    for name in names where name.hasPrefix(prefix) {
      try? FileManager.default.removeItem(at: folderURL.appendingPathComponent(name))
    }
  }

  /// The store in use for this file, or a new one: two stores would overwrite each other's file.
  static func store(at fileURL: URL) -> PlaylistAdditionStore {
    liveStores.allObjects.first { $0.fileURL == fileURL && !$0.isEnded }
      ?? PlaylistAdditionStore(fileURL: fileURL)
  }

  init(fileURL: URL) {
    self.fileURL = fileURL
    self.content = Self.load(from: fileURL)
    Self.liveStores.add(self)
  }

  /// oldest first
  var additions: [PlaylistAddition] { content.additions }

  var creations: [PlaylistCreation] { content.creations }

  @discardableResult
  func add(songIds: [String], to playlist: PlaylistReference) throws -> [PlaylistAddition] {
    let now = Date()
    let added = stride(from: 0, to: songIds.count, by: Self.entryLimit).map { start in
      PlaylistAddition(
        id: UUID(),
        playlist: playlist,
        songIds: Array(songIds[start ..< min(start + Self.entryLimit, songIds.count)]),
        createdAt: now,
        sentSongIds: nil,
        answeredErrors: 0
      )
    }
    try change { $0.additions.append(contentsOf: added) }
    return added
  }

  func additions(for playlist: PlaylistReference) -> [PlaylistAddition] {
    additions.filter { $0.playlist.isSamePlaylist(as: playlist) }
  }

  func markSent(_ id: UUID) throws {
    try changeAddition(id) { $0.sentSongIds = $0.songIds }
  }

  func clearSent(_ id: UUID) throws {
    try changeAddition(id) { $0.sentSongIds = nil }
  }

  /// Returns how many errors are counted.
  func countAnsweredError(_ id: UUID, now: Date = Date()) throws -> Int {
    guard let entry = additions.first(where: { $0.id == id }) else { return 0 }
    if let last = entry.lastAnsweredErrorAt,
       now.timeIntervalSince(last) < Self.answeredErrorInterval {
      return entry.answeredErrors
    }
    try changeAddition(id) {
      $0.answeredErrors += 1
      $0.lastAnsweredErrorAt = now
    }
    return entry.answeredErrors + 1
  }

  func remove(_ id: UUID) throws {
    try change { $0.additions.removeAll { $0.id == id } }
  }

  func strikeLast(songId: String, in playlist: PlaylistReference) throws -> Bool {
    for entry in additions(for: playlist).reversed() {
      guard let position = entry.songIds.lastIndex(of: songId) else { continue }
      try changeAddition(entry.id) { $0.songIds.remove(at: position) }
      return true
    }
    return false
  }

  /// For a song the server no longer has: it is not in the server's playlists either, so it also
  /// leaves the sent songs, which are looked for there.
  func strikeEverywhere(songId: String) throws {
    try change { content in
      for index in content.additions.indices {
        content.additions[index].songIds.removeAll { $0 == songId }
        let sentSongIds = content.additions[index].sentSongIds?.filter { $0 != songId }
        content.additions[index].sentSongIds = sentSongIds?.isEmpty == true ? nil : sentSongIds
      }
    }
  }

  func setServerId(_ serverId: String, for objectURI: URL) throws {
    try change { content in
      for index in content.additions.indices
        where content.additions[index].playlist.objectURI == objectURI {
        content.additions[index].playlist.serverId = serverId
      }
    }
  }

  func setObjectURI(_ objectURI: URL, forServerId serverId: String) throws {
    guard !serverId.isEmpty else { return }
    try change { content in
      for index in content.additions.indices
        where content.additions[index].playlist.serverId == serverId {
        content.additions[index].playlist.objectURI = objectURI
      }
    }
  }

  func discard(playlist: PlaylistReference) throws {
    var objectURIs = Set(additions(for: playlist).map(\.playlist.objectURI))
    objectURIs.insert(playlist.objectURI)
    try change { content in
      content.additions.removeAll { $0.playlist.isSamePlaylist(as: playlist) }
      content.creations.removeAll { objectURIs.contains($0.objectURI) }
    }
  }

  func creation(for objectURI: URL) -> PlaylistCreation? {
    creations.first { $0.objectURI == objectURI }
  }

  func setCreation(_ creation: PlaylistCreation?, for objectURI: URL) throws {
    try change { content in
      content.creations.removeAll { $0.objectURI == objectURI }
      if let creation {
        content.creations.append(creation)
      }
    }
  }

  private func changeAddition(_ id: UUID, _ body: (inout PlaylistAddition) -> ()) throws {
    try change { content in
      guard let index = content.additions.firstIndex(where: { $0.id == id }) else { return }
      body(&content.additions[index])
    }
  }

  /// The only way the content changes: entries with nothing left are dropped and the file is written.
  /// Nothing is written if nothing changed or if the store has ended.
  private func change(_ body: (inout Content) -> ()) throws {
    guard !isEnded else { return }
    var changed = content
    body(&changed)
    changed.additions.removeAll { $0.songIds.isEmpty && $0.sentSongIds == nil }
    guard changed != content else { return }
    try FileManager.default.createDirectory(
      at: fileURL.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try JSONEncoder().encode(changed).write(to: fileURL, options: .atomic)
    content = changed
  }

  private static func load(from fileURL: URL) -> Content {
    guard FileManager.default.fileExists(atPath: fileURL.path) else { return Content() }
    do {
      return try JSONDecoder().decode(Content.self, from: Data(contentsOf: fileURL))
    } catch {
      let time = Int(Date().timeIntervalSince1970)
      let asideURL = fileURL.appendingPathExtension("\(unreadableMark)\(time)")
      try? FileManager.default.moveItem(at: fileURL, to: asideURL)
      return Content()
    }
  }
}
