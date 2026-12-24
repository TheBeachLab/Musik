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
  /// The server address `state` was answered for
  private var answeredAddress: String?
  /// The address the last question was for, or is about to be for
  private var askedAddress: String?
  /// Removals refused so far: a question sent before a refusal no longer counts
  private var refusalCount = 0
  /// The last question started; read by the tests to await it
  private(set) var latestQuestion: Task<(), Never>?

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

  public func refresh() async {
    await startQuestion().value
  }

  /// `state` counts only for the address it was answered for. For another one nothing is offered
  /// and the question is asked again, once per address.
  public func isRemovalOffered(isSingleSong: Bool) -> Bool {
    let address = credentials()?.activeBackendServerUrl
    let isAnswerForAddress = address != nil && address == answeredAddress
    if isAnswerForAddress {
      askedAddress = address
    } else if let address, address != askedAddress, isOnlineMode(), isConnected() {
      askedAddress = address
      _ = startQuestion()
    }
    return SongTrashRule.isRemovalOffered(
      isSingleSong: isSingleSong,
      state: isAnswerForAddress ? state : .unknown,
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
      refusalCount += 1
      state = .no
      answeredAddress = credentials.activeBackendServerUrl
    }
    return outcome
  }

  /// One question at a time: a later one is sent after the answer to the earlier one, so the
  /// answers arrive in the order of the questions.
  private func startQuestion() -> Task<(), Never> {
    let earlierQuestion = latestQuestion
    let question = Task {
      await earlierQuestion?.value
      await ask()
    }
    latestQuestion = question
    return question
  }

  private func ask() async {
    guard isOnlineMode(), isConnected(), let credentials = credentials() else { return }
    let address = credentials.activeBackendServerUrl
    askedAddress = address
    guard let request = SongTrashRequest.make(
      path: "capabilities",
      fields: [],
      credentials: credentials
    )
    else {
      state = .no
      answeredAddress = address
      return
    }
    let refusalsBefore = refusalCount
    let reply = await client.send(request, clientCertificate: clientCertificate())
    let answer = SongTrashRequest.capability(from: reply)
    guard refusalCount == refusalsBefore, answer != .unknown else { return }
    state = SongTrashRule.next(after: state, answer: answer)
    answeredAddress = address
  }

  @objc
  private func connectivityChanged(notification: Notification) {
    Task { await refresh() }
  }
}
