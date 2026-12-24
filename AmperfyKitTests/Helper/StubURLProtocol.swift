//
//  StubURLProtocol.swift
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

import Foundation
import os

/// Answers every request of a session made with `configuration()` through the handler given to
/// `respond(_:)` and keeps the requests it saw. Nothing reaches the network.
final class StubURLProtocol: URLProtocol {
  struct Answer {
    var status: Int
    var headers: [String: String] = [:]
    var body = Data()
  }

  private struct State {
    var handler: (@Sendable (URLRequest) -> Result<Answer, Error>)?
    var requests: [URLRequest] = []
  }

  private static let state = OSAllocatedUnfairLock(initialState: State())

  static func respond(_ handler: @escaping @Sendable (URLRequest) -> Result<Answer, Error>) {
    state.withLock { $0.handler = handler }
  }

  static var requests: [URLRequest] { state.withLock { $0.requests } }

  static func configuration() -> URLSessionConfiguration {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubURLProtocol.self]
    return configuration
  }

  static func reset() {
    state.withLock { $0 = State() }
  }

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    let request = request
    let handler = Self.state.withLock { state in
      state.requests.append(request)
      return state.handler
    }
    guard let handler, let url = request.url else {
      client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
      return
    }
    switch handler(request) {
    case let .failure(error):
      client?.urlProtocol(self, didFailWithError: error)
    case let .success(answer):
      guard let response = HTTPURLResponse(
        url: url,
        statusCode: answer.status,
        httpVersion: "HTTP/1.1",
        headerFields: answer.headers
      ) else {
        client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
        return
      }
      // A redirect has to be announced, or the session would never consider following it.
      if (300 ..< 400).contains(answer.status),
         let location = answer.headers["Location"],
         let target = URL(string: location) {
        client?.urlProtocol(
          self,
          wasRedirectedTo: URLRequest(url: target),
          redirectResponse: response
        )
      }
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: answer.body)
      client?.urlProtocolDidFinishLoading(self)
    }
  }

  override func stopLoading() {}
}
