//
//  SongTrashService.swift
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

// MARK: - SongTrashState

/// What is known about the trash of an account's server.
public enum SongTrashState: Equatable, Sendable {
  case unknown, yes(retentionDays: Int), no
}

// MARK: - SongTrashRule

public enum SongTrashRule {
  /// An answer that says nothing keeps what was known.
  public static func next(
    after state: SongTrashState,
    answer: SongTrashCapability
  )
    -> SongTrashState {
    switch answer {
    case let .available(retentionDays):
      return .yes(retentionDays: retentionDays)
    case .notAllowed, .noTrash:
      return .no
    case .unknown:
      return state
    }
  }

  public static func isRemovalOffered(
    isSingleSong: Bool,
    state: SongTrashState,
    isOnlineMode: Bool,
    isConnected: Bool
  )
    -> Bool {
    guard case .yes = state else { return false }
    return isSingleSong && isOnlineMode && isConnected
  }
}

// MARK: - SongTrashService

/// The trash of one account's server.
@MainActor
public final class SongTrashService: NSObject {
  public private(set) var state: SongTrashState = .unknown

  private let credentials: @MainActor () -> LoginCredentials?
  private let clientCertificate: @MainActor () -> URLCredential?
  private let isOnlineMode: @MainActor () -> Bool
  private let isConnected: @MainActor () -> Bool
  private let notificationHandler: EventNotificationHandler
  private let client: SongTrashClient
  private var isRegistered = false
  private var latestQuestion: Task<(), Never>?

  init(
    credentials: @escaping @MainActor () -> LoginCredentials?,
    clientCertificate: @escaping @MainActor () -> URLCredential?,
    isOnlineMode: @escaping @MainActor () -> Bool,
    isConnected: @escaping @MainActor () -> Bool,
    notificationHandler: EventNotificationHandler,
    client: SongTrashClient = SongTrashClient()
  ) {
    self.credentials = credentials
    self.clientCertificate = clientCertificate
    self.isOnlineMode = isOnlineMode
    self.isConnected = isConnected
    self.notificationHandler = notificationHandler
    self.client = client
    super.init()
  }

  /// Asks now and again whenever the mode or the network changes.
  public func start() {
    if !isRegistered {
      isRegistered = true
      for name in [Notification.Name.offlineModeChanged, .networkStatusChanged] {
        notificationHandler.register(
          self,
          selector: #selector(connectivityChanged(notification:)),
          name: name,
          object: nil
        )
      }
    }
    Task { await refresh() }
  }

  /// One question at a time: a later one is sent after the answer to the earlier one, so an
  /// older answer never replaces a newer one.
  public func refresh() async {
    let earlierQuestion = latestQuestion
    let question = Task {
      await earlierQuestion?.value
      await ask()
    }
    latestQuestion = question
    await question.value
  }

  public func isRemovalOffered(isSingleSong: Bool) -> Bool {
    SongTrashRule.isRemovalOffered(
      isSingleSong: isSingleSong,
      state: state,
      isOnlineMode: isOnlineMode(),
      isConnected: isConnected()
    )
  }

  public func trash(songId: String) async -> SongTrashOutcome {
    guard let credentials = credentials(),
          let request = SongTrashRequest.make(
            path: "trash",
            fields: [(name: "id", value: songId)],
            credentials: credentials
          )
    else { return .unknownResult }

    let reply = await client.send(request, clientCertificate: clientCertificate())
    let outcome = SongTrashRequest.outcome(from: reply)
    if outcome == .notAllowed {
      state = .no
    }
    return outcome
  }

  private func ask() async {
    guard isOnlineMode(), isConnected(), let credentials = credentials() else { return }
    guard let request = SongTrashRequest.make(
      path: "capabilities",
      fields: [],
      credentials: credentials
    )
    else {
      state = .no
      return
    }
    let reply = await client.send(request, clientCertificate: clientCertificate())
    state = SongTrashRule.next(after: state, answer: SongTrashRequest.capability(from: reply))
  }

  @objc
  private func connectivityChanged(notification: Notification) {
    Task { await refresh() }
  }
}
