//
//  SongTrashClientTest.swift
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

@testable import AmperfyKit
import XCTest

final class SongTrashClientTest: XCTestCase {
  private let salt = "abcdef0123456789"

  override func setUp() {
    StubURLProtocol.reset()
  }

  override func tearDown() {
    StubURLProtocol.reset()
  }

  private func credentials(
    serverUrl: String = "https://music.example/music",
    backendApi: BackenApiType = .subsonic
  )
    -> LoginCredentials {
    LoginCredentials(
      serverUrl: serverUrl,
      username: "ana",
      password: "se+cr&et=ä%",
      backendApi: backendApi
    )
  }

  private func makeRequest(
    path: String = "trash",
    credentials: LoginCredentials
  )
    -> URLRequest? {
    SongTrashRequest.make(
      path: path,
      fields: [(name: "id", value: "song-1")],
      credentials: credentials,
      salt: salt
    )
  }

  private func body(of request: URLRequest?) throws -> String {
    let data = try XCTUnwrap(request?.httpBody)
    return try XCTUnwrap(String(data: data, encoding: .utf8))
  }

  private func reply(_ status: Int?, _ body: String = "") -> SongTrashReply {
    SongTrashReply(status: status, body: Data(body.utf8))
  }

  private func makeClient() -> SongTrashClient {
    SongTrashClient(makeConfiguration: { StubURLProtocol.configuration() })
  }

  func testRequestIsAPostWithEverythingInTheBody() throws {
    let request = try XCTUnwrap(makeRequest(credentials: credentials()))
    XCTAssertEqual(request.httpMethod, "POST")
    XCTAssertEqual(request.url?.absoluteString, "https://music.example/music/musik/v1/trash")
    XCTAssertNil(request.url?.query)
    XCTAssertEqual(
      request.value(forHTTPHeaderField: "Content-Type"),
      "application/x-www-form-urlencoded"
    )
    let body = try body(of: request)
    let token = StringHasher.md5Hex(dataString: "se+cr&et=ä%abcdef0123456789")
    XCTAssertEqual(body, "u=ana&t=\(token)&s=abcdef0123456789&id=song-1")
    XCTAssertFalse(body.contains("se%2Bcr"))
    XCTAssertFalse(body.contains("se+cr"))
  }

  func testLegacyAccountSendsThePasswordEncoded() throws {
    let request = makeRequest(credentials: credentials(backendApi: .subsonic_legacy))
    XCTAssertEqual(try body(of: request), "u=ana&p=se%2Bcr%26et%3D%C3%A4%25&id=song-1")
  }

  func testAddressWithPathAndTrailingSlash() {
    let withPath = makeRequest(
      path: "capabilities",
      credentials: credentials(serverUrl: "https://music.example/music/")
    )
    XCTAssertEqual(
      withPath?.url?.absoluteString,
      "https://music.example/music/musik/v1/capabilities"
    )
    let atRoot = makeRequest(
      path: "capabilities",
      credentials: credentials(serverUrl: "https://music.example")
    )
    XCTAssertEqual(atRoot?.url?.absoluteString, "https://music.example/musik/v1/capabilities")
  }

  func testPlainHttpMakesNoRequest() {
    XCTAssertNil(makeRequest(credentials: credentials(serverUrl: "http://music.example/music")))
  }

  func testAddressWithAQueryOrAFragmentMakesNoRequest() {
    for address in ["https://music.example/music#x", "https://music.example/music?x=1"] {
      XCTAssertNil(makeRequest(credentials: credentials(serverUrl: address)), address)
    }
  }

  func testLoopbackHttpIsAcceptedInADebugBuild() {
    for address in [
      "http://127.0.0.1:8533/music",
      "http://localhost:8533/music",
      "http://[::1]:8533/music",
    ] {
      XCTAssertNotNil(makeRequest(credentials: credentials(serverUrl: address)), address)
    }
  }

  func testOtherKindsOfAccountMakeNoRequest() {
    XCTAssertNil(makeRequest(credentials: credentials(backendApi: .ampache)))
    XCTAssertNil(makeRequest(credentials: credentials(backendApi: .notDetected)))
  }

  func testExtraHeadersAreSent() {
    var withHeaders = credentials()
    withHeaders.httpHeaders = ["X-Test": "1"]
    let request = makeRequest(credentials: withHeaders)
    XCTAssertEqual(request?.value(forHTTPHeaderField: "X-Test"), "1")
  }

  func testCapabilityMapping() {
    let expected: [(SongTrashReply, SongTrashCapability)] = [
      (reply(200, #"{"trash": true, "retentionDays": 30}"#), .available(retentionDays: 30)),
      (reply(200, #"{"trash": false}"#), .noTrash),
      (reply(200, #"{"trash": true}"#), .unknown),
      (reply(200, "<html></html>"), .unknown),
      (reply(403), .notAllowed),
      (reply(401), .unknown),
      (reply(404), .unknown),
      (reply(500), .unknown),
      (reply(502), .unknown),
      (reply(nil), .unknown),
    ]
    for (given, capability) in expected {
      XCTAssertEqual(SongTrashRequest.capability(from: given), capability, "\(given)")
    }
  }

  func testOutcomeMapping() {
    let expected: [(SongTrashReply, SongTrashOutcome)] = [
      (reply(200, #"{"status":"ok","id":"song-1"}"#), .removed),
      (reply(200, #"{"status":"failed"}"#), .unknownResult),
      (reply(200, "<html></html>"), .unknownResult),
      (reply(401), .loginRefused),
      (reply(403), .notAllowed),
      (reply(404), .songUnknown),
      (reply(413), .unknownResult),
      (reply(500), .unknownResult),
      (reply(502), .unknownResult),
      (reply(504), .unknownResult),
      (reply(nil), .unknownResult),
    ]
    for (given, outcome) in expected {
      XCTAssertEqual(SongTrashRequest.outcome(from: given), outcome, "\(given)")
    }
  }

  func testSendGivesStatusAndBody() async throws {
    StubURLProtocol.respond { _ in .success(.init(status: 403, body: Data("no".utf8))) }
    let request = try XCTUnwrap(makeRequest(credentials: credentials()))
    let answer = await makeClient().send(request, clientCertificate: nil)
    XCTAssertEqual(answer, SongTrashReply(status: 403, body: Data("no".utf8)))
    XCTAssertEqual(StubURLProtocol.requests.count, 1)
  }

  func testSendGivesNoStatusWhenTheConnectionFails() async throws {
    StubURLProtocol.respond { _ in .failure(URLError(.notConnectedToInternet)) }
    let request = try XCTUnwrap(makeRequest(credentials: credentials()))
    let answer = await makeClient().send(request, clientCertificate: nil)
    XCTAssertNil(answer.status)
  }

  func testRedirectIsNotFollowed() async throws {
    StubURLProtocol.respond { _ in
      .success(.init(status: 302, headers: ["Location": "https://elsewhere.example/"]))
    }
    let request = try XCTUnwrap(makeRequest(credentials: credentials()))
    let answer = await makeClient().send(request, clientCertificate: nil)
    XCTAssertEqual(answer.status, 302)
    XCTAssertEqual(StubURLProtocol.requests.count, 1)
  }
}
