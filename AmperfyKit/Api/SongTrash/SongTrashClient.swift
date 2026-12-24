//
//  SongTrashClient.swift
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

// MARK: - SongTrashCapability

/// What the server said about removing songs.
public enum SongTrashCapability: Equatable, Sendable {
  case available(retentionDays: Int), notAllowed, noTrash, unknown
}

// MARK: - SongTrashOutcome

/// What the server said about one removal. With `unknownResult` trying again is safe.
public enum SongTrashOutcome: Equatable, Sendable {
  case removed, loginRefused, notAllowed, songUnknown, unknownResult
}

// MARK: - SongTrashReply

struct SongTrashReply: Equatable, Sendable {
  /// nil: no HTTP answer
  let status: Int?
  let body: Data
}

// MARK: - SongTrashRequest

/// The requests of the trash service next to the music server and the reading of its answers.
enum SongTrashRequest {
  private struct TrashAnswer: Decodable {
    let trash: Bool
  }

  private struct RetentionAnswer: Decodable {
    let retentionDays: Int
  }

  private struct StatusAnswer: Decodable {
    let status: String
  }

  private static let unreservedCharacters = CharacterSet(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
  )

  /// nil unless the account is of the Subsonic kind and the address is https
  /// (in a DEBUG build also http to localhost, 127.0.0.1 or ::1)
  static func make(
    path: String,
    fields: [(name: String, value: String)],
    credentials: LoginCredentials,
    salt: String = String.generateRandomString(ofLength: 16)
  )
    -> URLRequest? {
    let authentication: [(name: String, value: String)]
    switch credentials.backendApi {
    case .subsonic:
      let token = StringHasher.md5Hex(dataString: credentials.password + salt)
      authentication = [("t", token), ("s", salt)]
    case .subsonic_legacy:
      authentication = [("p", credentials.password)]
    case .ampache, .notDetected:
      return nil
    }

    var address = credentials.activeBackendServerUrl
    while address.hasSuffix("/") {
      address.removeLast()
    }
    guard let url = URL(string: "\(address)/musik/v1/\(path)"),
          url.query == nil,
          url.fragment == nil,
          isSafeForCredentials(url)
    else { return nil }

    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    for (name, value) in credentials.httpHeaders {
      request.setValue(value, forHTTPHeaderField: name)
    }
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    let allFields = [("u", credentials.username)] + authentication + fields
    request.httpBody = Data(
      allFields.map { "\(encoded($0.0))=\(encoded($0.1))" }.joined(separator: "&").utf8
    )
    return request
  }

  static func capability(from reply: SongTrashReply) -> SongTrashCapability {
    switch reply.status {
    case 200:
      guard let answer = decoded(TrashAnswer.self, from: reply) else { return .unknown }
      guard answer.trash else { return .noTrash }
      guard let retention = decoded(RetentionAnswer.self, from: reply) else { return .unknown }
      return .available(retentionDays: retention.retentionDays)
    case 403:
      return .notAllowed
    default:
      return .unknown
    }
  }

  static func outcome(from reply: SongTrashReply) -> SongTrashOutcome {
    switch reply.status {
    case 200:
      return decoded(StatusAnswer.self, from: reply)?.status == "ok" ? .removed : .unknownResult
    case 401:
      return .loginRefused
    case 403:
      return .notAllowed
    case 404:
      return .songUnknown
    default:
      return .unknownResult
    }
  }

  private static func isSafeForCredentials(_ url: URL) -> Bool {
    guard let host = url.host, !host.isEmpty else { return false }
    switch url.scheme?.lowercased() {
    case "https":
      return true
    #if DEBUG
      // for the test bed
      case "http":
        return ["127.0.0.1", "::1", "localhost"].contains(host.lowercased())
    #endif
    default:
      return false
    }
  }

  private static func encoded(_ text: String) -> String {
    text.addingPercentEncoding(withAllowedCharacters: unreservedCharacters) ?? ""
  }

  private static func decoded<T: Decodable>(_ type: T.Type, from reply: SongTrashReply) -> T? {
    try? JSONDecoder().decode(type, from: reply.body)
  }
}

// MARK: - SongTrashClient

/// Sends a request of `SongTrashRequest`. It writes nothing to a log.
final class SongTrashClient: Sendable {
  private let makeConfiguration: @Sendable () -> URLSessionConfiguration

  init(
    makeConfiguration: @escaping @Sendable () -> URLSessionConfiguration = { .ephemeral }
  ) {
    self.makeConfiguration = makeConfiguration
  }

  func send(_ request: URLRequest, clientCertificate: URLCredential?) async -> SongTrashReply {
    let session = URLSession(
      configuration: makeConfiguration(),
      delegate: SongTrashSessionDelegate(clientCertificate: clientCertificate),
      delegateQueue: nil
    )
    defer { session.finishTasksAndInvalidate() }
    do {
      let (body, response) = try await session.data(for: request)
      return SongTrashReply(status: (response as? HTTPURLResponse)?.statusCode, body: body)
    } catch {
      return SongTrashReply(status: nil, body: Data())
    }
  }
}

// MARK: - SongTrashSessionDelegate

private final class SongTrashSessionDelegate: NSObject, URLSessionTaskDelegate {
  private let clientCertificate: URLCredential?

  init(clientCertificate: URLCredential?) {
    self.clientCertificate = clientCertificate
    super.init()
  }

  func urlSession(
    _ session: URLSession,
    didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?)
      -> ()
  ) {
    if let clientCertificate,
       challenge.protectionSpace
       .authenticationMethod == NSURLAuthenticationMethodClientCertificate {
      completionHandler(.useCredential, clientCertificate)
    } else {
      completionHandler(.performDefaultHandling, nil)
    }
  }

  /// A redirect would carry the credentials in the body to another address.
  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> ()
  ) {
    completionHandler(nil)
  }
}
