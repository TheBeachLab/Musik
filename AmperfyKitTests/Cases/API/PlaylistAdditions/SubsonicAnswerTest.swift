//
//  SubsonicAnswerTest.swift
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

final class SubsonicAnswerTest: XCTestCase {
  private func failedAnswer(code: Int, message: String) -> Data {
    Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <subsonic-response xmlns="http://subsonic.org/restapi" status="failed" version="1.16.1">
      <error code="\(code)" message="\(message)"/>
    </subsonic-response>
    """.utf8)
  }

  private func okAnswer(_ content: String) -> Data {
    Data("""
    <?xml version="1.0" encoding="UTF-8"?>
    <subsonic-response xmlns="http://subsonic.org/restapi" status="ok" version="1.16.1">
      \(content)
    </subsonic-response>
    """.utf8)
  }

  func testErrorsHaveReadableTexts() {
    let texts: [(Error, String)] = [
      (PlaylistRemoteError.refused(code: 70, message: "gone"), "The server refused this: gone"),
      (PlaylistRemoteError.refused(code: 70, message: ""), "The server refused this."),
      (
        PlaylistRemoteError.answeredError(code: 0, message: "busy"),
        "The server answered with an error: busy"
      ),
      (
        PlaylistRemoteError.answeredError(code: 0, message: ""),
        "The server answered with an error."
      ),
      (PlaylistRemoteError.noAnswer, "The server did not answer."),
      (
        PlaylistAdditionsError.additionsWaiting,
        "Songs added to this playlist have not reached the server yet, so this change was not sent to it."
      ),
    ]
    for (error, text) in texts {
      XCTAssertEqual(error.localizedDescription, text)
    }
  }

  func testOk() {
    let data = Data(#"<subsonic-response status="ok" version="1.16.1"/>"#.utf8)
    XCTAssertEqual(SubsonicAnswer.classify(data), .ok)
  }

  func testErrorCodes() {
    for code in [40, 50, 70, 43] {
      XCTAssertEqual(
        SubsonicAnswer.classify(failedAnswer(code: code, message: "Wrong username or password")),
        .error(code: code, message: "Wrong username or password")
      )
    }
    XCTAssertEqual(
      SubsonicAnswer.classify(getTestFileData(name: "error_example_1")),
      .error(code: 40, message: "Wrong username or password")
    )
  }

  func testFailedWithoutErrorElement() {
    let data = Data(#"<subsonic-response status="failed" version="1.16.1"/>"#.utf8)
    XCTAssertEqual(SubsonicAnswer.classify(data), .error(code: 0, message: ""))
  }

  func testPagesAreNotSubsonic() {
    let xhtml = """
    <?xml version="1.0" encoding="UTF-8"?>
    <html xmlns="http://www.w3.org/1999/xhtml">
      <head><title>Sign in</title></head>
      <body><p>Please sign in</p></body>
    </html>
    """
    let pages = [
      "<html><body>502 Bad Gateway</body></html>",
      xhtml,
      #"{"status":"ok"}"#,
      "",
    ]
    for page in pages {
      XCTAssertEqual(SubsonicAnswer.classify(Data(page.utf8)), .notSubsonic, page)
    }
  }

  func testCutOffAnswerIsNotSubsonic() {
    let data = Data(#"<subsonic-response status="ok" version="1.16.1"><playlist id="p1">"#.utf8)
    XCTAssertEqual(SubsonicAnswer.classify(data), .notSubsonic)
  }

  func testFromAnswer() {
    XCTAssertNil(PlaylistRemoteError.from(.ok))
    for code in [50, 70] {
      XCTAssertEqual(
        PlaylistRemoteError.from(.error(code: code, message: "m")),
        .refused(code: code, message: "m")
      )
    }
    for code in [0, 10, 40, 43] {
      XCTAssertEqual(
        PlaylistRemoteError.from(.error(code: code, message: "m")),
        .answeredError(code: code, message: "m")
      )
    }
    XCTAssertEqual(PlaylistRemoteError.from(.notSubsonic), .noAnswer)
  }

  func testSongIds() {
    let data = okAnswer("""
    <playlist id="p1" name="Mix" songCount="3">
      <entry id="s1" title="One"/><entry id="s2" title="Two"/><entry id="s1" title="One"/>
    </playlist>
    """)
    XCTAssertEqual(SubsonicPlaylistAnswer.songIds(in: data), ["s1", "s2", "s1"])
    XCTAssertEqual(
      SubsonicPlaylistAnswer
        .songIds(in: okAnswer(#"<playlist id="p1" name="Mix" songCount="0"/>"#)),
      []
    )
  }

  func testPlaylists() {
    let data = okAnswer("""
    <playlists>
      <playlist id="p1" name="Mix" songCount="6" owner="ana"/>
      <playlist id="p2" name="Rock &amp; Roll" songCount="5"/>
    </playlists>
    """)
    XCTAssertEqual(SubsonicPlaylistAnswer.playlists(in: data), [
      RemotePlaylistInfo(id: "p1", name: "Mix", songCount: 6, owner: "ana"),
      RemotePlaylistInfo(id: "p2", name: "Rock & Roll", songCount: 5, owner: nil),
    ])
  }

  func testCreatedPlaylistId() {
    XCTAssertEqual(
      SubsonicPlaylistAnswer
        .createdPlaylistId(in: okAnswer(#"<playlist id="p9" name="New" songCount="0"/>"#)),
      "p9"
    )
    XCTAssertNil(SubsonicPlaylistAnswer.createdPlaylistId(in: okAnswer("")))
  }

  // MARK: The answer to a request of the waiting additions

  private let page = Data("<html><body><h1>502 Bad Gateway</h1></body></html>".utf8)

  @MainActor
  private func outcome(returned data: Data) async -> Result<Data, PlaylistRemoteError> {
    await outcome { APIDataResponse(data: data, url: nil) }
  }

  @MainActor
  private func outcome(thrown error: Error) async -> Result<Data, PlaylistRemoteError> {
    await outcome { throw error }
  }

  @MainActor
  private func outcome(of request: () async throws -> APIDataResponse) async
    -> Result<Data, PlaylistRemoteError> {
    do {
      return try await .success(SubsonicLibrarySyncer.okAnswer(to: request))
    } catch let error as PlaylistRemoteError {
      return .failure(error)
    } catch {
      XCTFail("another error: \(error)")
      return .failure(.noAnswer)
    }
  }

  /// as the request layer throws an HTTP 404
  private func notFound(data: Data?) -> ResponseError {
    ResponseError(type: .api, statusCode: 70, message: "404: Not Found", data: data)
  }

  @MainActor
  func testReturnedAnswers() async {
    let ok = okAnswer("<playlist id=\"p1\"/>")
    let cases: [(Data, Result<Data, PlaylistRemoteError>)] = [
      (ok, .success(ok)),
      (failedAnswer(code: 70, message: "gone"), .failure(.refused(code: 70, message: "gone"))),
      (failedAnswer(code: 50, message: "no"), .failure(.refused(code: 50, message: "no"))),
      (failedAnswer(code: 40, message: "who"), .failure(.answeredError(code: 40, message: "who"))),
      (failedAnswer(code: 0, message: "busy"), .failure(.answeredError(code: 0, message: "busy"))),
      (page, .failure(.noAnswer)),
    ]
    for (data, expected) in cases {
      let outcome = await outcome(returned: data)
      XCTAssertEqual(outcome, expected)
    }
  }

  @MainActor
  func testThrownErrors() async {
    let cases: [(Error, PlaylistRemoteError)] = [
      (
        notFound(data: failedAnswer(code: 70, message: "gone")),
        .refused(code: 70, message: "gone")
      ),
      (notFound(data: page), .noAnswer),
      (notFound(data: nil), .noAnswer),
      (notFound(data: okAnswer("")), .noAnswer),
      (URLError(.networkConnectionLost), .noAnswer),
    ]
    for (error, expected) in cases {
      let outcome = await outcome(thrown: error)
      XCTAssertEqual(outcome, .failure(expected))
    }
  }
}
