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
    /// The answer is kept back until the gate is opened; other requests go on meanwhile.
    var gate: Gate?
  }

  final class Gate: Sendable {
    private struct State {
      var isOpen = false
      var waiting: [@Sendable () -> ()] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func open() {
      let waiting = state.withLock { state in
        state.isOpen = true
        defer { state.waiting = [] }
        return state.waiting
      }
      waiting.forEach { $0() }
    }

    fileprivate func whenOpen(_ action: @escaping @Sendable () -> ()) {
      let isOpen = state.withLock { state in
        if !state.isOpen { state.waiting.append(action) }
        return state.isOpen
      }
      if isOpen { action() }
    }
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
      guard let gate = answer.gate else {
        deliver(answer, to: url)
        return
      }
      // the client has to be called on the thread the loading started on
      nonisolated(unsafe) let loading = self
      nonisolated(unsafe) let runLoop = CFRunLoopGetCurrent()
      gate.whenOpen {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) {
          loading.deliver(answer, to: url)
        }
        CFRunLoopWakeUp(runLoop)
      }
    }
  }

  private func deliver(_ answer: Answer, to url: URL) {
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

  override func stopLoading() {}
}
