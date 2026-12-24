//
//  SubsonicAnswer.swift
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

// MARK: - SubsonicAnswer

/// What a server's answer says, judged by its body alone: a proxy or a sign-in page can answer
/// with any HTTP status, but not with a complete `subsonic-response` document.
enum SubsonicAnswer: Equatable, Sendable {
  case ok
  case error(code: Int, message: String)
  case notSubsonic // not XML, or another root element than subsonic-response

  static func classify(_ data: Data) -> SubsonicAnswer {
    let elements = XmlStartElements()
    guard elements.parse(data), let root = elements.found.first,
          root.name == "subsonic-response"
    else { return .notSubsonic }

    let error = elements.found.first { $0.name == "error" }
    if error == nil, root.attributes["status"] == "ok" { return .ok }
    return .error(
      code: error?.attributes["code"].flatMap { Int($0) } ?? 0,
      message: error?.attributes["message"] ?? ""
    )
  }
}

// MARK: - PlaylistRemoteError

enum PlaylistRemoteError: LocalizedError, Equatable {
  case refused(code: Int, message: String) // 50, 70
  case answeredError(code: Int, message: String) // any other Subsonic error
  case noAnswer // no connection, time-out, or an answer that is not Subsonic's

  /// the server's message, empty if there is none
  var message: String {
    switch self {
    case let .answeredError(_, message), let .refused(_, message): message
    case .noAnswer: ""
    }
  }

  var errorDescription: String? {
    switch self {
    case .refused:
      message.isEmpty ? "The server refused this." : "The server refused this: \(message)"
    case .answeredError:
      message.isEmpty
        ? "The server answered with an error."
        : "The server answered with an error: \(message)"
    case .noAnswer:
      "The server did not answer."
    }
  }

  static func from(_ answer: SubsonicAnswer) -> PlaylistRemoteError? {
    switch answer {
    case .ok:
      return nil
    case let .error(code, message):
      switch SubsonicServerApi.SubsonicError(rawValue: code) {
      case .requestedDataNotFound, .userIsNotAuthorized:
        return .refused(code: code, message: message)
      default:
        return .answeredError(code: code, message: message)
      }
    case .notSubsonic:
      return .noAnswer
    }
  }
}

// MARK: - SubsonicPlaylistAnswer

/// Reads playlist answers without touching the local library.
enum SubsonicPlaylistAnswer {
  static func songIds(in data: Data) -> [String] {
    elements(named: "entry", in: data).compactMap { $0["id"] }
  }

  static func playlists(in data: Data) -> [RemotePlaylistInfo] {
    elements(named: "playlist", in: data).compactMap { attributes in
      guard let id = attributes["id"] else { return nil }
      return RemotePlaylistInfo(
        id: id,
        name: attributes["name"] ?? "",
        songCount: attributes["songCount"].flatMap { Int($0) } ?? 0,
        owner: attributes["owner"]
      )
    }
  }

  static func createdPlaylistId(in data: Data) -> String? {
    elements(named: "playlist", in: data).compactMap { $0["id"] }.first { !$0.isEmpty }
  }

  private static func elements(named name: String, in data: Data) -> [[String: String]] {
    let elements = XmlStartElements()
    guard elements.parse(data) else { return [] }
    return elements.found.filter { $0.name == name }.map { $0.attributes }
  }
}

// MARK: - XmlStartElements

/// Collects the elements of a document in document order; the first one is the root.
private final class XmlStartElements: NSObject, XMLParserDelegate {
  private(set) var found = [(name: String, attributes: [String: String])]()

  /// Returns false if the data is not a complete, well-formed document.
  func parse(_ data: Data) -> Bool {
    let parser = XMLParser(data: data)
    parser.delegate = self
    return parser.parse()
  }

  func parser(
    _ parser: XMLParser,
    didStartElement elementName: String,
    namespaceURI: String?,
    qualifiedName qName: String?,
    attributes attributeDict: [String: String]
  ) {
    found.append((name: elementName, attributes: attributeDict))
  }
}
