//
//  SongTrashAlert.swift
//  Amperfy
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

import AmperfyKit
import UIKit

/// Asks before a song is moved to the trash of its server, sends the removal and says how it ended.
@MainActor
enum SongTrashAlert {
  private static let topic = "Delete on Server"

  /// Only for one song: an album or a playlist with a single song is not one.
  static func isOffered(for containable: PlayableContainable, appDelegate: AppDelegate) -> Bool {
    guard let song = (containable as? AbstractPlayable)?.asSong,
          let account = song.account
    else { return false }
    return appDelegate.getMeta(account.info).songTrashService.isRemovalOffered(isSingleSong: true)
  }

  static func present(
    for song: Song,
    on viewController: UIViewController,
    appDelegate: AppDelegate
  ) {
    guard isOffered(for: song, appDelegate: appDelegate),
          let account = song.account,
          case let .yes(retentionDays) = appDelegate.getMeta(account.info).songTrashService.state
    else {
      appDelegate.eventLogger.info(
        topic: topic,
        message: "Deleting on the server is not available right now. Nothing was deleted."
      )
      return
    }

    let alert = UIAlertController(
      title: "Delete \"\(song.title)\" on the server?",
      message: "It is moved to the server's trash and deleted for good after \(retentionDays) days.",
      preferredStyle: .alert
    )
    alert.addAction(UIAlertAction(title: "Delete", style: .destructive, handler: { _ in
      // the screen can be gone before the answer arrives: nothing here depends on it
      Task { @MainActor in
        await delete(song: song, meta: appDelegate.getMeta(account.info), appDelegate: appDelegate)
      }
    }))
    alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
    viewController.present(alert, animated: true)
  }

  private static func delete(song: Song, meta: MetaManager, appDelegate: AppDelegate) async {
    let eventLogger = appDelegate.eventLogger
    switch await meta.songTrashService.trash(songId: song.id) {
    case .removed:
      SongDeviceRemover.remove(
        song: song,
        player: appDelegate.player,
        storage: appDelegate.storage,
        downloadManager: meta.playableDownloadManager,
        notificationHandler: appDelegate.notificationHandler
      )
      meta.playlistAdditions.songWasRemovedFromServer(id: song.id)
    case .loginRefused:
      eventLogger.info(
        topic: topic,
        message: "The server did not accept the login. Nothing was deleted."
      )
    case .notAllowed:
      eventLogger.info(
        topic: topic,
        message: "This account may not delete songs on the server. Nothing was deleted."
      )
    case .songUnknown:
      eventLogger.info(topic: topic, message: "The server does not know this song any more.")
      guard let album = song.album else { return }
      do {
        try await meta.librarySyncer.sync(album: album)
      } catch {
        eventLogger.report(topic: "Album Sync", error: error)
      }
    case .unknownResult:
      eventLogger.info(
        topic: topic,
        message: "It is not known whether the song was deleted. Try again."
      )
    }
  }
}
