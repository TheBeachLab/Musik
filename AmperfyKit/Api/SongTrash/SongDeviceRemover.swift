//
//  SongDeviceRemover.swift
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

/// Takes a song that the server has moved to its trash off the device, without waiting for the
/// next sync. Nothing is sent to the server.
@MainActor
public enum SongDeviceRemover {
  public static func remove(
    song: Song,
    player: PlayerFacade,
    storage: PersistentStorage,
    downloadManager: DownloadManageable,
    notificationHandler: EventNotificationHandler
  ) {
    let library = storage.main.library
    removeFromMusicQueues(song: song, player: player, library: library)

    downloadManager.removeFinishedDownload(for: song)
    library.deleteCache(ofPlayable: song)

    if let account = song.account {
      for playlist in library.getPlaylists(for: account) {
        removeOccurrences(of: song, from: playlist)
      }
    }

    // without an album the song's own status decides whether the library lists show it
    song.remoteStatus = .deleted
    song.album?.managedObject.removeFromSongs(song.managedObject)
    storage.main.saveContext()

    notificationHandler.post(name: .librarySongsSynced, object: nil, userInfo: nil)
  }

  private static func removeOccurrences(of song: Song, from playlist: Playlist) {
    for (index, playable) in playlist.playables.enumerated().reversed() where playable == song {
      playlist.remove(at: index)
    }
  }

  // MARK: - Play queues

  private static func removeFromMusicQueues(
    song: Song,
    player: PlayerFacade,
    library: LibraryStorage
  ) {
    let playerData = library.getPlayerData()
    guard playerData.contextQueue.getFirstIndex(playable: song) != nil ||
      playerData.userQueuePlaylist.getFirstIndex(playable: song) != nil
    else { return }

    // The queues show only the podcasts in podcast mode. Changing the stored mode for the time of
    // the removal, instead of the player's, gives access to the music queues while the podcast
    // goes on playing.
    let playerMode = playerData.playerMode
    if playerMode != .music { playerData.setPlayerMode(.music) }
    let queues = PlayQueueHandler(playerData: playerData)

    // The other occurrences go first: the next item could be the same song again.
    removeOccurrences(of: song, from: queues)
    if queues.currentlyPlaying == song {
      if playerMode == .music {
        leaveCurrentItem(player: player, queues: queues, repeatMode: playerData.repeatMode)
      } else if let next = nextIndex(queues: queues, repeatMode: playerData.repeatMode) {
        _ = queues.markAndGetPlayableAsPlaying(at: next)
      } else {
        playerData.stop()
      }
      removeOccurrences(of: song, from: queues)
      // the current item can't be removed: it was the only one
      if queues.currentlyPlaying == song { queues.clearContextQueue() }
    }

    if playerMode != .music { playerData.setPlayerMode(playerMode) }
    // Removing an item tells nobody. Appending nothing changes no queue, but makes the player
    // announce that they changed, so that an open player view shows what is left.
    player.appendPodcastQueue(playables: [])
  }

  private static func leaveCurrentItem(
    player: PlayerFacade,
    queues: PlayQueueHandler,
    repeatMode: RepeatMode
  ) {
    guard let next = nextIndex(queues: queues, repeatMode: repeatMode) else {
      // not playNext(): at the end of the queue it would ask for similar songs (autoplay)
      player.stop()
      return
    }
    if player.isPlaying {
      player.playNext()
    } else {
      // playNext() would start the music. Setting the mode it already has unloads the song and
      // keeps the position in the queue.
      _ = queues.markAndGetPlayableAsPlaying(at: next)
      player.setPlayerMode(.music)
    }
  }

  /// The item playNext() goes to
  private static func nextIndex(
    queues: PlayQueueHandler,
    repeatMode: RepeatMode
  )
    -> PlayerIndex? {
    if queues.userQueueCount > 0 {
      return PlayerIndex(queueType: .user, index: 0)
    } else if queues.nextQueueCount > 0 {
      return PlayerIndex(queueType: .next, index: 0)
    } else if repeatMode == .all, queues.prevQueueCount > 0 {
      return PlayerIndex(queueType: .prev, index: 0)
    } else {
      return nil
    }
  }

  /// All but the current item, which the player does not let go
  private static func removeOccurrences(of song: Song, from queues: PlayQueueHandler) {
    let items: [(PlayerQueueType, [AbstractPlayable])] = [
      (.user, queues.getAllUserQueueItems()),
      (.next, queues.getAllNextQueueItems()),
      (.prev, queues.getAllPrevQueueItems()),
    ]
    for (queueType, playables) in items {
      for (index, playable) in playables.enumerated().reversed() where playable == song {
        queues.removePlayable(at: PlayerIndex(queueType: queueType, index: index))
      }
    }
  }
}
