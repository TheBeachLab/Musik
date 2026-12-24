//
//  SubsonicFormPostTest.swift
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

// MARK: - StubServer

/// Answers the requests of a URLSession in the test's process, no network is involved.
private final class StubServer: URLProtocol {
  enum Answer {
    case page(status: Int, body: String)
    /// ok at the new address, every other address redirects there
    case redirect(status: Int, to: String)
    case connectionLost
  }

  struct Request: Equatable {
    let action: String
    let address: String
    let method: String
    let query: String?
    let contentType: String?
    let body: String
  }

  static let answers = Atomic<[String: Answer]>(wrappedValue: [:])
  static let requests = Atomic<[Request]>(wrappedValue: [])

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}

  override func startLoading() {
    let url = request.url!
    let action = url.deletingPathExtension().lastPathComponent
    Self.requests.wrappedValue.append(Request(
      action: action,
      address: url.absoluteString.components(separatedBy: "?")[0],
      method: request.httpMethod ?? "",
      query: url.query,
      contentType: request.value(forHTTPHeaderField: "Content-Type"),
      body: String(decoding: Self.body(of: request), as: UTF8.self)
    ))
    switch Self.answers.wrappedValue[action] {
    case let .page(status, body):
      deliver(status, body)
    case let .redirect(_, target) where url.absoluteString.hasPrefix(target):
      deliver(200, "<subsonic-response status=\"ok\" version=\"1.16.1\"/>")
    case let .redirect(status, target):
      // The request that iOS proposes: after a 307 or 308 the same one, else a GET without a body.
      var proposed = URLRequest(url: URL(string: target)!)
      if [307, 308].contains(status) {
        proposed = request
        proposed.url = URL(string: target)
      }
      client?.urlProtocol(self, wasRedirectedTo: proposed, redirectResponse: response(status))
      // Counts only if the redirect is not followed.
      deliver(status, "<html><body>Moved</body></html>")
    case .connectionLost, nil:
      client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
    }
  }

  private func response(_ status: Int) -> HTTPURLResponse {
    HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
  }

  private func deliver(_ status: Int, _ body: String) {
    let response = response(status)
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }

  private static func body(of request: URLRequest) -> Data {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 1024)
    while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
      data.append(contentsOf: buffer[..<count])
    }
    return data
  }
}

// MARK: - SubsonicFormPostTest

@MainActor
final class SubsonicFormPostTest: XCTestCase {
  private let question = "getOpenSubsonicExtensions"

  private var api: SubsonicServerApi!
  private var syncer: SubsonicLibrarySyncer!

  override func setUp() async throws {
    let cdHelper = CoreDataHelper()
    let library = cdHelper.createSeededStorage()
    let storage = PersistentStorage(
      coreDataManager: MOCK_CoreDataManager(persistentContainer: cdHelper.persistentContainer)
    )
    let eventLogger = EventLogger(storage: storage)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubServer.self]
    api = SubsonicServerApi(
      performanceMonitor: MOCK_PerformanceMonitor(),
      eventLogger: eventLogger,
      settings: storage.settings,
      sessionConfiguration: configuration
    )
    signIn(at: "https://music.example/music")
    syncer = SubsonicLibrarySyncer(
      subsonicServerApi: api,
      account: library.getAccount(info: TestAccountInfo.create2()),
      networkMonitor: MOCK_SwitchableNetworkMonitor(),
      performanceMonitor: MOCK_PerformanceMonitor(),
      storage: storage,
      eventLogger: eventLogger
    )
    StubServer.requests.wrappedValue = []
    StubServer.answers.wrappedValue = [
      "ping": ok(),
      "updatePlaylist": ok(),
      "createPlaylist": ok("<playlist id=\"p9\" name=\"New\" songCount=\"0\"/>"),
    ]
  }

  private func signIn(at address: String) {
    api.provideCredentials(credentials: LoginCredentials(
      serverUrl: address,
      username: "ana",
      password: "secret",
      backendApi: .subsonic
    ))
  }

  private func answer(_ status: String, _ content: String) -> StubServer.Answer {
    .page(status: 200, body: """
    <?xml version="1.0" encoding="UTF-8"?>
    <subsonic-response xmlns="http://subsonic.org/restapi" status="\(status)" version="1.16.1">
      \(content)
    </subsonic-response>
    """)
  }

  private func ok(_ content: String = "") -> StubServer.Answer { answer("ok", content) }

  private func extensions(_ names: String...) -> StubServer.Answer {
    ok(names.map {
      "<openSubsonicExtensions name=\"\($0)\"><versions>1</versions></openSubsonicExtensions>"
    }.joined())
  }

  private func serverAnswers(_ action: String, _ answer: StubServer.Answer) {
    StubServer.answers.wrappedValue[action] = answer
  }

  private func requests(_ action: String) -> [StubServer.Request] {
    StubServer.requests.wrappedValue.filter { $0.action == action }
  }

  private func update() async throws {
    _ = try await api.requestPlaylistUpdate(
      id: "p1", name: "First", songIndicesToRemove: [0, 1], songIdsToAdd: ["a", "b", "a"]
    )
  }

  private func assertNoAnswer(
    line: UInt = #line,
    _ call: () async throws -> ()
  ) async {
    do {
      try await call()
      XCTFail("nothing was thrown", line: line)
    } catch {
      XCTAssertEqual(error as? PlaylistRemoteError, .noAnswer, line: line)
      XCTAssertEqual(error.localizedDescription, "The server did not answer.", line: line)
    }
  }

  /// As a server reads a form: "+" is a space, then the percent escapes.
  private func decodedForm(_ body: String) -> [String] {
    body.split(separator: "&", omittingEmptySubsequences: false).map { pair in
      pair.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? "undecodable"
    }
  }

  // MARK: The request

  func testRequestHasEveryParameterInItsBody() throws {
    var components = URLComponents(string: "https://music.example/music/rest/updatePlaylist.view")!
    for (name, value) in [
      ("u", "ana"), ("playlistId", "p1"), ("songIndexToRemove", "0"), ("songIndexToRemove", "1"),
      ("songIdToAdd", "a"), ("songIdToAdd", "b"), ("songIdToAdd", "a"),
    ] {
      components.addQueryItem(name: name, value: value)
    }

    let request = try SubsonicFormPost.request(
      for: XCTUnwrap(components.url),
      headers: ["X-Extra": "1", "Content-Type": "text/plain"]
    )

    XCTAssertEqual(request.httpMethod, "POST")
    XCTAssertEqual(
      request.url?.absoluteString,
      "https://music.example/music/rest/updatePlaylist.view"
    )
    XCTAssertEqual(
      String(decoding: request.httpBody ?? Data(), as: UTF8.self),
      "u=ana&playlistId=p1&songIndexToRemove=0&songIndexToRemove=1"
        + "&songIdToAdd=a&songIdToAdd=b&songIdToAdd=a"
    )
    XCTAssertEqual(
      request.value(forHTTPHeaderField: "Content-Type"),
      "application/x-www-form-urlencoded"
    )
    XCTAssertEqual(request.value(forHTTPHeaderField: "X-Extra"), "1")
  }

  func testSpecialCharactersSurviveTheForm() throws {
    let name = "R+B & soul = 100 % ma\u{F1}ana \u{1F3B5}?#/;"
    var components = URLComponents(string: "https://music.example/rest/createPlaylist.view")!
    components.addQueryItem(name: "name", value: name)
    components.addQueryItem(name: "c", value: "x")

    let request = try SubsonicFormPost.request(for: XCTUnwrap(components.url), headers: [:])

    let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
    XCTAssertEqual(decodedForm(body), ["name=\(name)", "c=x"])
    XCTAssertTrue(body.contains("R%2BB"), body)
  }

  // MARK: POST, GET or nothing

  func testPostIfTheServerListsFormPost() async throws {
    serverAnswers(question, extensions("transcodeOffset", "formPost"))

    try await update()
    _ = try await api.requestPlaylistCreate(name: "R+B")

    let sent = requests("updatePlaylist") + requests("createPlaylist")
    XCTAssertEqual(sent.map(\.method), ["POST", "POST"])
    XCTAssertEqual(sent.map(\.query), [nil, nil])
    let update = decodedForm(try XCTUnwrap(sent.first).body)
    XCTAssertEqual(update.first, "u=ana")
    XCTAssertEqual(update.suffix(7), [
      "playlistId=p1", "name=First", "songIndexToRemove=0", "songIndexToRemove=1",
      "songIdToAdd=a", "songIdToAdd=b", "songIdToAdd=a",
    ])
    XCTAssertEqual(decodedForm(try XCTUnwrap(sent.last).body).last, "name=R+B")
    XCTAssertEqual(requests(question).count, 1)
  }

  func testGetIfTheServerAnswersWithoutFormPost() async throws {
    let answers: [(String, StubServer.Answer)] = [
      ("other extensions", extensions("transcodeOffset")),
      ("no extensions", ok()),
      ("error", answer("failed", "<error code=\"0\" message=\"unknown method\"/>")),
    ]
    for (name, answer) in answers {
      try await setUp()
      serverAnswers(question, answer)

      try await update()
      try await update()

      let sent = requests("updatePlaylist")
      XCTAssertEqual(sent.map(\.method), ["GET", "GET"], name)
      XCTAssertEqual(sent.map(\.body), ["", ""], name)
      XCTAssertEqual(
        sent.first?.query?.hasSuffix(
          "&playlistId=p1&name=First&songIndexToRemove=0&songIndexToRemove=1"
            + "&songIdToAdd=a&songIdToAdd=b&songIdToAdd=a"
        ), true, name
      )
      XCTAssertEqual(requests(question).count, 1, name)
    }
  }

  func testNothingIsSentOrRememberedWithoutAnAnswer() async throws {
    serverAnswers(question, .connectionLost)

    await assertNoAnswer { try await update() }
    await assertNoAnswer { _ = try await api.requestPlaylistCreate(name: "New") }
    XCTAssertEqual(requests("updatePlaylist") + requests("createPlaylist"), [])

    serverAnswers(question, extensions("formPost"))
    try await update()
    XCTAssertEqual(requests("updatePlaylist").map(\.method), ["POST"])
  }

  func testAPageThatIsNoSubsonicAnswerGivesOneGetAndIsNotRemembered() async throws {
    let pages: [StubServer.Answer] = [
      .page(status: 502, body: "<html><body><h1>502 Bad Gateway</h1></body></html>"),
      .page(status: 200, body: "hello"),
      .page(status: 404, body: "404 page not found"),
    ]
    for page in pages {
      try await setUp()
      serverAnswers(question, page)
      try await update()
      XCTAssertEqual(requests("updatePlaylist").map(\.method), ["GET"])

      serverAnswers(question, extensions("formPost"))
      try await update()
      XCTAssertEqual(requests("updatePlaylist").map(\.method), ["GET", "POST"])
    }
  }

  /// A gateway without its server can answer 404 to everything.
  func testMissingPingIsNoAnswerAboutTheExtensions() async throws {
    serverAnswers("ping", .page(status: 404, body: "404 page not found"))
    serverAnswers(question, .page(status: 404, body: "404 page not found"))
    do {
      try await update()
      XCTFail("nothing was thrown")
    } catch {}
    XCTAssertEqual(requests("updatePlaylist"), [])

    serverAnswers("ping", ok())
    serverAnswers(question, extensions("formPost"))
    try await update()
    XCTAssertEqual(requests("updatePlaylist").map(\.method), ["POST"])
  }

  /// The check for lyrics and transcoding remembers "no extensions" after a gateway's page.
  func testTheOtherExtensionsCheckDoesNotDecide() async throws {
    serverAnswers(question, .connectionLost)
    let isSupported = await api.isOpenSubsonicExtensionSupported(extension: .songLyrics)
    XCTAssertFalse(isSupported)

    serverAnswers(question, extensions("formPost"))
    try await update()
    XCTAssertEqual(requests("updatePlaylist").map(\.method), ["POST"])
  }

  // MARK: Redirects

  private func redirectUpdates(
    _ status: Int,
    from address: String,
    to target: String
  ) async throws {
    try await setUp()
    signIn(at: address)
    serverAnswers(question, extensions("formPost"))
    serverAnswers("updatePlaylist", .redirect(status: status, to: target))
  }

  func testARedirectOnTheSameHostKeepsTheWholePost() async throws {
    let redirects = [
      (301, "https://music.example/music", "https://music.example/new/rest/updatePlaylist.view"),
      (302, "https://music.example/music", "https://music.example/new/rest/updatePlaylist.view"),
      (301, "http://music.example/music", "https://Music.example/music/rest/updatePlaylist.view"),
      (302, "http://music.example/music", "https://music.example/music/rest/updatePlaylist.view"),
      (307, "http://music.example/music", "https://music.example/music/rest/updatePlaylist.view"),
      (308, "http://music.example/music", "https://music.example/music/rest/updatePlaylist.view"),
    ]
    for (status, address, target) in redirects {
      try await redirectUpdates(status, from: address, to: target)

      try await syncer.addRemoteSongs(playlistId: "p1", name: "First", songIds: ["a", "b", "a"])

      let sent = requests("updatePlaylist")
      XCTAssertEqual(sent.map(\.method), ["POST", "POST"], "\(status) \(address)")
      XCTAssertEqual(sent.last?.address, target)
      XCTAssertEqual(sent.last?.body, sent.first?.body)
      XCTAssertEqual(sent.last?.contentType, "application/x-www-form-urlencoded")
      XCTAssertEqual(
        sent.last?.body.hasSuffix("songIdToAdd=a&songIdToAdd=b&songIdToAdd=a"), true
      )
    }
  }

  func testOtherRedirectsAreNoAnswer() async throws {
    let redirects = [
      (301, "https://music.example/music", "https://other.example/rest/updatePlaylist.view"),
      (302, "http://music.example/music", "http://other.example/rest/updatePlaylist.view"),
      (301, "https://music.example/music", "http://music.example/music/rest/updatePlaylist.view"),
      (302, "https://music.example/music", "http://music.example/music/rest/updatePlaylist.view"),
      (303, "https://music.example/music", "https://music.example/new/rest/updatePlaylist.view"),
    ]
    for (status, address, target) in redirects {
      try await redirectUpdates(status, from: address, to: target)

      await assertNoAnswer {
        try await syncer.addRemoteSongs(playlistId: "p1", name: "First", songIds: ["a"])
      }
      await assertNoAnswer { try await update() }

      XCTAssertEqual(requests("updatePlaylist").count, 2, "\(status) \(target)")
      XCTAssertFalse(requests("updatePlaylist").map(\.address).contains(target), target)
    }
  }

  // MARK: Everything else

  func testOtherCallsStayAsTheyAre() async throws {
    serverAnswers(question, extensions("formPost"))
    serverAnswers("deletePlaylist", ok())
    _ = try await api.requestPlaylistDelete(id: "p1")
    XCTAssertEqual(requests("deletePlaylist").map(\.method), ["GET"])
    XCTAssertEqual(requests(question), [])
  }

  // MARK: The remote of the waiting additions

  func testRemoteReportsNoAnswer() async throws {
    serverAnswers(question, .connectionLost)

    await assertNoAnswer {
      try await syncer.addRemoteSongs(playlistId: "p1", name: "First", songIds: ["a"])
    }
    await assertNoAnswer {
      try await syncer.removeRemoteSongs(playlistId: "p1", name: "First", indices: [0])
    }
    await assertNoAnswer { _ = try await syncer.createRemotePlaylist(name: "New") }
    XCTAssertEqual(requests("updatePlaylist") + requests("createPlaylist"), [])

    serverAnswers(question, extensions("formPost"))
    try await syncer.addRemoteSongs(playlistId: "p1", name: "First", songIds: ["a"])
    let createdId = try await syncer.createRemotePlaylist(name: "New")
    XCTAssertEqual(createdId, "p9")
    XCTAssertEqual(requests("updatePlaylist").count, 1)
    XCTAssertEqual(requests("createPlaylist").count, 1)
  }
}
