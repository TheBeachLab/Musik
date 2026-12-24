//
//  PlaylistAdditionsCoordinator.swift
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

import CoreData
import Foundation
import os.log

// MARK: - PlaylistAdditionResult

public enum PlaylistAdditionResult: Equatable, Sendable {
  case uploaded
  case waiting // recorded; sent when the server can be reached
}

// MARK: - PlaylistAdditionsError

public enum PlaylistAdditionsError: LocalizedError, Equatable {
  case additionsWaiting

  public var errorDescription: String? {
    switch self {
    case .additionsWaiting:
      "Songs added to this playlist have not reached the server yet, so this change was not sent to it."
    }
  }
}

// MARK: - PlaylistAdditionsCoordinator

/// Records the songs added to playlists and sends them when the server can be reached.
///
/// Everything that talks to the server about the songs of a playlist runs one after the other, in
/// the order it was asked for. The bodies of `download` and `upload` must therefore not call the
/// coordinator's asynchronous functions: they would wait for themselves.
@MainActor
public final class PlaylistAdditionsCoordinator {
  private enum SendingResult {
    case done // nothing of the entry is left
    case stays // this playlist has to wait for another run
    case noAnswer // the server can't be reached
  }

  /// The server's playlists, asked for at most once in a run.
  @MainActor
  private final class ServerPlaylists {
    private let remote: PlaylistAdditionRemote
    private var isAskedFor = false
    private var ids: Set<String>? // nil: the list could not be read

    init(remote: PlaylistAdditionRemote) {
      self.remote = remote
    }

    /// Only a list that was read says that a playlist is gone.
    func areCertainlyWithout(_ serverId: String) async -> Bool {
      if !isAskedFor {
        isAskedFor = true
        ids = try? await Set(remote.remotePlaylists().map { $0.id })
      }
      return ids.map { !$0.contains(serverId) } ?? false
    }
  }

  /// the answers to a wrong login; they say nothing about the entry
  private static let loginErrorCodes = [40, 41]

  private let log = OSLog(subsystem: "Amperfy", category: "PlaylistAdditions")
  private let account: Account
  private let storage: PersistentStorage
  private let store: PlaylistAdditionStore
  private let networkMonitor: NetworkMonitorFacade
  private let notificationHandler: EventNotificationHandler
  private let remote: @MainActor () -> PlaylistAdditionRemote?
  private let uploadDirectly: @MainActor (Playlist, [Song]) async throws -> ()
  private let onGivenUp: @MainActor (String, Int, PlaylistRemoteError) -> ()
  private let now: () -> Date

  private var isStarted = false
  private var isStopped = false // stays false before the first start
  private var isTurnTaken = false
  private var waitingForTurn = [CheckedContinuation<(), Never>]()
  private var backgroundDrain: Task<(), Never>?

  /// Entries the server has for certain, which are only kept to remove struck songs there.
  private var arrivedIds = Set<UUID>()
  /// Entries of calls of `add` that have not returned: those throw what became of the entry.
  private var idsBeingAdded = Set<UUID>()
  private var errorsOfAdditions = [UUID: PlaylistRemoteError]()

  init(
    account: Account,
    storage: PersistentStorage,
    store: PlaylistAdditionStore,
    networkMonitor: NetworkMonitorFacade,
    notificationHandler: EventNotificationHandler,
    remote: @escaping @MainActor () -> PlaylistAdditionRemote?,
    uploadDirectly: @escaping @MainActor (Playlist, [Song]) async throws -> (),
    onGivenUp: @escaping @MainActor (
      _ playlistName: String,
      _ songCount: Int,
      _ error: PlaylistRemoteError
    ) -> (),
    now: @escaping () -> Date = Date.init
  ) {
    self.account = account
    self.storage = storage
    self.store = store
    self.networkMonitor = networkMonitor
    self.notificationHandler = notificationHandler
    self.remote = remote
    self.uploadDirectly = uploadDirectly
    self.onGivenUp = onGivenUp
    self.now = now
  }

  /// Whether additions to this account's playlists can wait until the server is reachable.
  /// Without it they are sent at once or not at all.
  public var canKeepAdditions: Bool { remote() != nil }

  // MARK: Start and stop

  public func start() {
    isStopped = false
    if !isStarted {
      isStarted = true
      for name in [Notification.Name.offlineModeChanged, .networkStatusChanged] {
        notificationHandler.register(
          self,
          selector: #selector(connectionChanged),
          name: name,
          object: nil
        )
      }
    }
    drainInBackground()
  }

  /// Nothing new is sent from here on; the entry whose request is under way may finish.
  public func stop() {
    isStarted = false
    isStopped = true
    for name in [Notification.Name.offlineModeChanged, .networkStatusChanged] {
      notificationHandler.remove(self, name: name, object: nil)
    }
  }

  @objc
  private func connectionChanged() {
    drainInBackground()
  }

  private func drainInBackground(isAdding: Bool = false) {
    let previous = backgroundDrain
    backgroundDrain = Task {
      await previous?.value
      await self.inTurn { await self.sendWaiting(isAdding: isAdding) }
    }
  }

  // MARK: Adding

  /// Adds the songs to the local playlist and, as soon as possible, to the server's.
  /// Throws if the additions can't be recorded or if the server refuses them; the local playlist
  /// is then as it was.
  public func add(
    songs: [Song],
    to playlist: Playlist
  ) async throws
    -> PlaylistAdditionResult {
    guard remote() != nil else {
      try await uploadDirectly(playlist, songs)
      playlist.append(playables: songs)
      return .uploaded
    }

    let reference = reference(to: playlist)
    let added = try store.add(songIds: songs.map { $0.id }, to: reference)
    playlist.append(playables: songs)
    guard maySend(isAdding: true) else { return added.isEmpty ? .uploaded : .waiting }

    let ids = Set(added.map { $0.id })
    idsBeingAdded.formUnion(ids)
    await inTurn { await sendWaiting(of: reference, isAdding: true) }
    idsBeingAdded.subtract(ids)

    let errors = added.compactMap { errorsOfAdditions.removeValue(forKey: $0.id) }
    if let error = errors.first { throw error }
    if store.additions.contains(where: { ids.contains($0.id) }) { return .waiting }
    if !store.additions.isEmpty { drainInBackground(isAdding: true) }
    return .uploaded
  }

  // MARK: Removing

  /// To be called before the song is removed from the local playlist. Returns true if the song was
  /// waiting: the server must then not be asked to remove the song at this position.
  public func songWillBeRemoved(at index: Int, from playlist: Playlist) -> Bool {
    guard let songId = playlist.getPlayable(at: index)?.id else { return false }
    let reference = reference(to: playlist)
    do {
      return try store.strikeLast(songId: songId, in: reference)
    } catch {
      report(error)
      // Still waiting. A removal by position would hit another song.
      return store.additions(for: reference).contains { $0.songIds.contains(songId) }
    }
  }

  public func songWasRemovedFromServer(id: String) {
    do {
      try store.strikeEverywhere(songId: id)
    } catch {
      report(error)
    }
  }

  func playlistWasDeleted(serverId: String) {
    guard !serverId.isEmpty else { return }
    var references = store.additions.map { $0.playlist }.filter { $0.serverId == serverId }
    // entries written before the playlist got its id
    if let playlist = storage.main.library.getPlaylist(for: account, id: serverId) {
      references.append(reference(to: playlist))
    }
    do {
      for reference in references {
        try store.discard(playlist: reference)
      }
    } catch {
      report(error)
    }
  }

  // MARK: Everything else that talks to the server

  func drain() async {
    await inTurn { await sendWaiting() }
  }

  /// Runs `body`, which replaces the local songs by the server's, unless additions are waiting.
  func download(_ playlist: Playlist, using body: @MainActor () async throws -> ()) async throws {
    guard remote() != nil else { return try await body() }
    try await inTurn {
      let reference = reference(to: playlist)
      await sendWaiting(of: reference)
      guard store.additions(for: reference).isEmpty else { return }
      // whatever waits after the body was written while it ran
      defer { appendWaitingSongs(to: playlist, reference) }
      try await body()
    }
  }

  /// Runs `body`, which changes the server's playlist, after the waiting additions are sent.
  func upload(_ playlist: Playlist, using body: @MainActor () async throws -> ()) async throws {
    guard remote() != nil else { return try await body() }
    try await inTurn {
      let reference = reference(to: playlist)
      await sendWaiting(of: reference)
      guard store.additions(for: reference).isEmpty else {
        guard isOnline else { return }
        throw PlaylistAdditionsError.additionsWaiting
      }
      try await body()
    }
  }

  /// Returns when all work asked for so far is done.
  func idle() async {
    await backgroundDrain?.value
    await inTurn {}
  }

  // MARK: One thing at a time

  /// Runs the operation when all earlier ones have ended. The turn is handed on directly, so
  /// that nobody can overtake those who wait.
  private func inTurn<T>(_ operation: @MainActor () async throws -> T) async rethrows -> T {
    if isTurnTaken {
      await withCheckedContinuation { waitingForTurn.append($0) }
    }
    isTurnTaken = true
    defer {
      if waitingForTurn.isEmpty {
        isTurnTaken = false
      } else {
        waitingForTurn.removeFirst().resume()
      }
    }
    return try await operation()
  }

  // MARK: Sending

  private var isOnline: Bool {
    storage.settings.user.isOnlineMode && networkMonitor.isConnectedToNetwork
  }

  private func maySend(isAdding: Bool) -> Bool {
    (isStarted || (isAdding && !isStopped)) && isOnline
  }

  /// Sends the entries of one playlist or of all, the oldest first.
  /// Only to be called in turn.
  private func sendWaiting(of playlist: PlaylistReference? = nil, isAdding: Bool = false) async {
    guard let remote = remote() else { return }
    let serverPlaylists = ServerPlaylists(remote: remote)
    var stuckIds = Set<UUID>()
    while maySend(isAdding: isAdding),
          let entry = nextEntry(of: playlist, without: stuckIds) {
      do {
        switch try await send(entry.id, with: remote, serverPlaylists) {
        case .done:
          break
        case .stays:
          stuckIds.insert(entry.id)
        case .noAnswer:
          return
        }
      } catch {
        // The record can't be written. Without it an entry could be sent twice.
        report(error)
        return
      }
    }
  }

  /// A playlist with a stuck entry is left alone, so that its songs keep their order.
  private func nextEntry(
    of playlist: PlaylistReference?,
    without stuckIds: Set<UUID>
  )
    -> PlaylistAddition? {
    let entries = playlist.map { store.additions(for: $0) } ?? store.additions
    return entries.first { entry in
      !store.additions(for: entry.playlist).contains { stuckIds.contains($0.id) }
    }
  }

  /// Throws only errors of the store.
  private func send(
    _ id: UUID,
    with remote: PlaylistAdditionRemote,
    _ serverPlaylists: ServerPlaylists
  ) async throws
    -> SendingResult {
    do {
      return try await sendOrThrow(id, with: remote, serverPlaylists)
    } catch let error as PlaylistRemoteError {
      switch error {
      case .refused:
        try giveUp(id, error)
        return .done
      case let .answeredError(code, _):
        guard !Self.loginErrorCodes.contains(code) else { return .stays }
        let count = try store.countAnsweredError(id, now: now())
        guard count >= PlaylistAdditionStore.answeredErrorLimit else { return .stays }
        try giveUp(id, error)
        return .done
      case .noAnswer:
        return .noAnswer
      }
    }
  }

  /// Songs can be struck and entries can go during every `await`: the entry is read again after it.
  private func sendOrThrow(
    _ id: UUID,
    with remote: PlaylistAdditionRemote,
    _ serverPlaylists: ServerPlaylists
  ) async throws
    -> SendingResult {
    guard var entry = entry(id) else { return .done }
    guard let playlist = try localPlaylist(of: entry) else {
      // While stopped the library may be in the middle of a full sync, and one that failed or was
      // skipped leaves playlists out: only the server knows if the playlist is gone.
      guard isStarted else { return .stays }
      let serverId = entry.playlist.serverId
      if !serverId.isEmpty {
        guard await serverPlaylists.areCertainlyWithout(serverId), isStarted
        else { return .stays }
        // a sync may have brought it meanwhile: look at the entry again
        guard let current = self.entry(id), try localPlaylist(of: current) == nil
        else { return .done }
      }
      try store.discard(playlist: entry.playlist)
      return .done
    }

    if playlist.id.isEmpty {
      let serverId = try await createOrAdopt(playlist, with: remote)
      // deleted meanwhile: the next look at the entry finds that out
      guard isOnDevice(playlist) else { return .done }
      try assign(serverId, to: playlist)
    } else if entry.playlist.serverId != playlist.id {
      try store.setServerId(playlist.id, for: objectURI(of: playlist))
    }

    if let sentSongIds = entry.sentSongIds {
      let remoteIds = try await remote.remoteSongIds(playlistId: playlist.id)
      guard let current = self.entry(id) else { return .done }
      // A song was removed from the server meanwhile: the list may be older, so look again.
      guard current.sentSongIds == sentSongIds else { return .done }
      if remoteIds.ends(with: sentSongIds) {
        arrivedIds.insert(id)
        try await removeStruckSongs(
          of: id,
          block: sentSongIds,
          start: remoteIds.count - sentSongIds.count,
          in: playlist,
          with: remote
        )
      } else if !current.songIds.isEmpty, remoteIds.ends(with: current.songIds) {
        // The struck songs are gone there already, only the answer to their removal was lost.
        arrivedIds.insert(id)
      }
      if arrivedIds.contains(id) {
        try remove(id)
        return .done
      }
    }

    guard let current = self.entry(id) else { return .done }
    entry = current
    guard !entry.songIds.isEmpty else {
      try remove(id)
      return .done
    }

    try store.markSent(id)
    do {
      try await remote.addRemoteSongs(
        playlistId: playlist.id,
        name: playlist.name,
        songIds: entry.songIds
      )
    } catch let error as PlaylistRemoteError {
      if case .answeredError = error { try store.clearSent(id) }
      throw error
    }

    arrivedIds.insert(id)
    if let current = self.entry(id), current.songIds != entry.songIds {
      // Struck while the request was on its way: the next look at the entry removes them.
      return .done
    }
    try remove(id)
    return .done
  }

  /// Removes from the server the songs of an arrived entry that were struck since it was sent.
  private func removeStruckSongs(
    of id: UUID,
    block: [String],
    start: Int,
    in playlist: Playlist,
    with remote: PlaylistAdditionRemote
  ) async throws {
    var block = block
    let sentSongIds = entry(id)?.sentSongIds
    // Again if more was struck during the request. If a song was removed from the server
    // meanwhile the positions are no longer known.
    while let entry = entry(id), entry.sentSongIds == sentSongIds {
      let struck = Self.struckPositions(in: block, kept: entry.songIds)
      guard !struck.isEmpty else { return }
      try await remote.removeRemoteSongs(
        playlistId: playlist.id,
        name: playlist.name,
        indices: struck.map { start + $0 }
      )
      block = block.enumerated().filter { !struck.contains($0.offset) }.map { $0.element }
    }
  }

  /// The positions of the songs that are no longer kept, for each song its last occurrences.
  private static func struckPositions(in block: [String], kept: [String]) -> [Int] {
    var keptCounts = [String: Int]()
    for songId in kept {
      keptCounts[songId, default: 0] += 1
    }
    return block.indices.filter { index in
      guard let count = keptCounts[block[index]], count > 0 else { return true }
      keptCounts[block[index]] = count - 1
      return false
    }
  }

  private func giveUp(_ id: UUID, _ error: PlaylistRemoteError) throws {
    guard let entry = entry(id) else { return }
    let playlist = try localPlaylist(of: entry)
    let hasArrived = arrivedIds.contains(id)
    try remove(id)
    // The server has the songs, only a removal failed; or nothing was left to add.
    guard !hasArrived, !entry.songIds.isEmpty else { return }
    if idsBeingAdded.contains(id) {
      errorsOfAdditions[id] = error
      if let playlist { takeBack(entry.songIds, from: playlist) }
    } else {
      onGivenUp(playlist?.name ?? "", entry.songIds.count, error)
    }
  }

  private func remove(_ id: UUID) throws {
    try store.remove(id)
    arrivedIds.remove(id)
  }

  private func entry(_ id: UUID) -> PlaylistAddition? {
    store.additions.first { $0.id == id }
  }

  // MARK: Creating a playlist on the server

  private func createOrAdopt(
    _ playlist: Playlist,
    with remote: PlaylistAdditionRemote
  ) async throws
    -> String {
    let objectURI = objectURI(of: playlist)
    if let creation = store.creation(for: objectURI),
       let serverId = try await emptyNamesake(of: creation, with: remote) {
      return serverId
    }
    // signed out meanwhile: no playlist is left to create
    guard !store.isEnded else { throw PlaylistRemoteError.noAnswer }

    let creation = PlaylistCreation(objectURI: objectURI, name: playlist.name)
    try store.setCreation(creation, for: objectURI)
    let createdId: String?
    do {
      createdId = try await remote.createRemotePlaylist(name: creation.name)
    } catch let error as PlaylistRemoteError {
      if error != .noAnswer { try store.setCreation(nil, for: objectURI) }
      throw error
    }
    if let createdId { return createdId }
    guard !store.isEnded else { throw PlaylistRemoteError.noAnswer }

    // Old servers do not return the id. The marker stays until the playlist is found.
    guard let serverId = try await emptyNamesake(of: creation, with: remote) else {
      throw PlaylistRemoteError.answeredError(code: 0, message: "The new playlist has no id")
    }
    return serverId
  }

  private func emptyNamesake(
    of creation: PlaylistCreation,
    with remote: PlaylistAdditionRemote
  ) async throws
    -> String? {
    let userName = userName
    return try await remote.remotePlaylists().first {
      $0.name == creation.name && $0.songCount == 0 && !$0.id.isEmpty
        && ($0.owner == nil || $0.owner == userName)
    }?.id
  }

  /// `Account.userName` is not filled in by the login, the credentials have the name.
  private var userName: String {
    storage.settings.accounts.getSetting(account.info).read.loginCredentials?.username
      ?? account.userName
  }

  private func assign(_ serverId: String, to playlist: Playlist) throws {
    let library = storage.main.library
    // a sync of the list of playlists may have brought the server's playlist to the device
    for other in library.getPlaylists(for: account)
      where other.id == serverId && other.managedObject != playlist.managedObject {
      library.deletePlaylist(other)
    }
    playlist.id = serverId // saves
    let objectURI = objectURI(of: playlist)
    try store.setServerId(serverId, for: objectURI)
    try store.setCreation(nil, for: objectURI)
  }

  // MARK: The local playlist

  private func objectURI(of playlist: Playlist) -> URL {
    // a new object gets its permanent id by the save
    if playlist.managedObject.objectID.isTemporaryID { storage.main.saveContext() }
    return playlist.managedObject.objectID.uriRepresentation()
  }

  private func reference(to playlist: Playlist) -> PlaylistReference {
    PlaylistReference(objectURI: objectURI(of: playlist), serverId: playlist.id)
  }

  private func isOnDevice(_ playlist: Playlist) -> Bool {
    playlist.managedObject.managedObjectContext != nil && !playlist.managedObject.isDeleted
  }

  private func localPlaylist(of entry: PlaylistAddition) throws -> Playlist? {
    let context = storage.main.context
    if let objectID = context.persistentStoreCoordinator?
      .managedObjectID(forURIRepresentation: entry.playlist.objectURI),
      let managedObject = try? context.existingObject(with: objectID) as? PlaylistMO,
      !managedObject.isDeleted {
      return Playlist(library: storage.main.library, managedObject: managedObject)
    }
    // After a full sync the playlist is another object.
    let serverId = entry.playlist.serverId
    guard !serverId.isEmpty,
          let playlist = storage.main.library.getPlaylist(for: account, id: serverId)
    else { return nil }
    try store.setObjectURI(objectURI(of: playlist), forServerId: serverId)
    return playlist
  }

  private func takeBack(_ songIds: [String], from playlist: Playlist) {
    for songId in songIds.reversed() {
      guard let index = playlist.playables.lastIndex(where: { $0.id == songId }) else { continue }
      playlist.remove(at: index)
    }
  }

  private func appendWaitingSongs(to playlist: Playlist, _ reference: PlaylistReference) {
    guard isOnDevice(playlist) else { return }
    let songs = store.additions(for: reference).flatMap { $0.songIds }
      .compactMap { storage.main.library.getSong(for: account, id: $0) }
    let localIds = playlist.playables.map { $0.id }
    guard !songs.isEmpty,
          !localIds.suffix(songs.count).elementsEqual(songs.map { $0.id })
    else { return }
    playlist.append(playables: songs)
  }

  private func report(_ error: Error) {
    os_log(
      "The record of waiting additions can't be written: %s",
      log: log,
      type: .error,
      error.localizedDescription
    )
  }
}

extension [String] {
  fileprivate func ends(with other: [String]) -> Bool {
    suffix(other.count).elementsEqual(other)
  }
}
