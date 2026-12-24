//
//  SubsonicAnswerTest.swift
//  AmperfyKitTests
//
//  Created on 24.12.26.
//  Copyright (c) 2026 Maximilian Bauer. All rights reserved.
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
}
