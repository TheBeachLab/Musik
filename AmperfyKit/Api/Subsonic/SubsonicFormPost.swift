//
//  SubsonicFormPost.swift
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

// MARK: - SubsonicFormPost

/// The OpenSubsonic extension `formPost`: a call's parameters travel in the body of a POST.
/// iOS sends a GET again by itself if the connection drops, even if the server has already
/// carried it out. It does not do that with a POST.
enum SubsonicFormPost {
  /// The POST for the call that `url` makes as a GET.
  static func request(for url: URL, headers: [String: String]) throws -> URLRequest {
    guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { throw BackendError.invalidUrl }
    // Not the query as it stands: a "+" is a plus sign there, but a space in a form.
    let body = (components.queryItems ?? [])
      .map { "\(encoded($0.name))=\(encoded($0.value ?? ""))" }
      .joined(separator: "&")
    components.percentEncodedQuery = nil
    guard let address = components.url else { throw BackendError.invalidUrl }

    var request = URLRequest(url: address)
    request.httpMethod = "POST"
    for (field, value) in headers {
      request.setValue(value, forHTTPHeaderField: field)
    }
    request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(body.utf8)
    return request
  }

  /// What to send when `response` redirects `formPost` and iOS proposes `proposal`; nil to stop.
  /// After a 301, 302 or 303 the proposal is a GET without the parameters. The login goes along,
  /// so the parameters follow a 301 or 302 only on the same host and not from https to http.
  static func redirected(
    _ formPost: URLRequest,
    by response: HTTPURLResponse,
    proposal: URLRequest
  )
    -> URLRequest? {
    guard redirectsThatDropTheForm.contains(response.statusCode) else { return proposal }
    guard response.statusCode != 303,
          let old = response.url, let new = proposal.url,
          let host = new.host?.lowercased(), host == old.host?.lowercased(),
          new.scheme?.lowercased() == "https" || old.scheme?.lowercased() == "http"
    else { return nil }
    var request = formPost
    request.url = new
    return request
  }

  static let redirectsThatDropTheForm: Set<Int> = [301, 302, 303]

  private static func encoded(_ text: String) -> String {
    let unreserved = CharacterSet(
      charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )
    return text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
  }
}

// MARK: - SubsonicFormPostSupport

/// Whether the server takes form POSTs. Only a Subsonic answer of the server is remembered.
final class SubsonicFormPostSupport: Sendable {
  private let answer = Atomic<Bool?>(wrappedValue: nil)

  /// `extensions` asks the server for its extensions and returns the data of the answer.
  /// Throws `PlaylistRemoteError.noAnswer` if nothing came back.
  func isSupported(
    performanceMonitor: ThreadPerformanceMonitor,
    extensions: () async throws -> Data
  ) async throws
    -> Bool {
    if let known = answer.wrappedValue { return known }
    let isSupported: Bool
    do {
      let data = try await extensions()
      switch SubsonicAnswer.classify(data) {
      case .ok:
        let delegate = SsOpenSubsonicExtensionsParserDelegate(
          performanceMonitor: performanceMonitor
        )
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        isSupported = delegate.openSubsonicExtensionsResponse.supportedExtensions
          .contains(OpenSubsonicExtension.formPost.rawValue)
      case .error:
        isSupported = false // the server does not know the question
      case .notSubsonic:
        return false // see below
      }
    } catch let error as ResponseError where error.asSubsonicError == .requestedDataNotFound {
      // HTTP 404. As with any page that is no Subsonic answer, it can come from something in
      // between: this one call goes out as a GET, the next one asks again.
      return false
    } catch {
      throw PlaylistRemoteError.noAnswer
    }
    answer.wrappedValue = isSupported
    return isSupported
  }
}
